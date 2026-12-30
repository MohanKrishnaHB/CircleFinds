"""
Push notifications — the agreed rules (doc: "CircleFinds Push Notification
Rules"), applied on top of the in-app Notification rows.

Every Notification is written at the moment its action happens and always
shows in the in-app list. A row whose type has a tier also becomes a push:
`schedule()` stamps it with a group and a `push_after` time, and
`deliver_due()` later sends each due (recipient, group) as one push. That one
queue covers every rule:

- Tier 1 (ask answered, follow request, request accepted): due right away.
- Tier 2 likes: the first like on a review is due right away; later likes
  within `like_merge_hours` of that push are due at the end of the window,
  merged. Capped per day.
- Tier 2 new followers and Tier 3 friends' asks: due at the user's evening
  hour, merged into one batch / one digest.
- Tier 3 exception: a friend asks about a product the user has reviewed —
  due right away, limited to one a day and one per friend per week; over
  the limit it falls back into the digest.
- Quiet hours push `push_after` to the morning, for every tier.
- At delivery: admin pauses, the user's switches, rows already read in the
  app, blocks and the Tier 2+3 daily cap all turn a push into 'skipped'.

`review_added` has no tier: a friend reviewing something nobody asked for is
in-app only.
"""
import logging
import threading
import time
from datetime import timedelta

from django.db import close_old_connections, transaction
from django.utils import timezone

from .models import AppConfig, DeviceToken, JobLease, Notification, NotificationSettings, PushLog, Review

logger = logging.getLogger(__name__)

TIER_BY_TYPE = {
    'ask_answered': 1,
    'follow_request': 1,
    'follow_accepted': 1,
    'review_liked': 2,
    'new_follower': 2,
    'ask_posted': 3,
}

SETTING_BY_TIER = {
    1: 'answers_and_requests',
    2: 'likes_and_followers',
    3: 'friends_asks',
}

DIGEST_GROUP = 'digest'
FOLLOWERS_GROUP = 'followers'
# A sent "Ravi reviewed X" is rewritten as "Ravi and Anu reviewed X" when
# another answer to the same ask arrives within this window.
ANSWER_MERGE_WINDOW = timedelta(hours=24)


# ------------------------------------------------------------------
# Local-time helpers. Times stay aware UTC datetimes; adding the user's
# offset just makes .hour read as their local hour.
# ------------------------------------------------------------------

def _offset(prefs):
    return timedelta(minutes=(prefs.utc_offset_minutes or 0) if prefs else 0)


def _in_quiet_hours(hour, config):
    start, end = config.quiet_hours_start, config.quiet_hours_end
    if start == end:
        return False
    if start < end:
        return start <= hour < end
    return hour >= start or hour < end


def _after_quiet_hours(when, offset, config):
    """`when`, or the end of quiet hours if it falls inside them."""
    local = when + offset
    if not _in_quiet_hours(local.hour, config):
        return when
    end = local.replace(hour=config.quiet_hours_end, minute=0, second=0, microsecond=0)
    if end <= local:
        end += timedelta(days=1)
    return end - offset


def _next_evening(when, offset, config):
    local = when + offset
    target = local.replace(hour=config.evening_push_hour, minute=0, second=0, microsecond=0)
    if target <= local:
        target += timedelta(days=1)
    return target - offset


def _local_day_start(now, offset):
    local = now + offset
    return local.replace(hour=0, minute=0, second=0, microsecond=0) - offset


def _settings_by_user(user_ids):
    return {s.user_id: s for s in NotificationSettings.objects.filter(user_id__in=user_ids)}


# ------------------------------------------------------------------
# Scheduling — called on unsaved rows right before they're created.
# ------------------------------------------------------------------

def _initial_group_and_time(n, prefs, config, now):
    offset = _offset(prefs)
    if n.type == 'ask_answered':
        product_id = n.review.product_id if n.review_id else None
        return f'ask:{product_id or n.seek_request_id}', now
    if n.type in ('follow_request', 'follow_accepted'):
        return f'{n.type}:{n.actor_id}', now
    if n.type == 'review_liked':
        group = f'likes:{n.review_id}'
        last = (PushLog.objects
            .filter(user_id=n.recipient_id, kind='likes', group=group,
                    sent_at__gte=now - timedelta(hours=config.like_merge_hours))
            .order_by('-sent_at').first())
        return group, (last.sent_at + timedelta(hours=config.like_merge_hours)) if last else now
    if n.type == 'new_follower':
        return FOLLOWERS_GROUP, _next_evening(now, offset, config)
    if n.type == 'ask_posted':
        seek = n.seek_request
        if seek and seek.matched_product_id and Review.objects.filter(
            user_id=n.recipient_id, product_id=seek.matched_product_id, rating__isnull=False,
        ).exists():
            return f'can_help:{seek.id}', now
        return DIGEST_GROUP, _next_evening(now, offset, config)
    return None, None


def schedule(rows, now=None):
    """Stamps push fields on unsaved Notification rows. A paused tier or a
    switched-off setting skips the push up front, so nothing builds up to
    flood out when it's turned back on."""
    now = now or timezone.now()
    config = AppConfig.load()
    prefs_by_user = _settings_by_user({n.recipient_id for n in rows})
    for n in rows:
        tier = TIER_BY_TYPE.get(n.type)
        if tier is None:
            continue
        prefs = prefs_by_user.get(n.recipient_id)
        reason = _blocked_reason(tier, prefs, config)
        if reason:
            n.push_state, n.push_skip_reason = 'skipped', reason
            continue
        group, after = _initial_group_and_time(n, prefs, config, now)
        n.push_state = 'pending'
        n.push_group = group
        n.push_after = _after_quiet_hours(after, _offset(prefs), config)
    return rows


def _blocked_reason(tier, prefs, config):
    if not config.push_enabled or not getattr(config, f'push_tier{tier}_enabled'):
        return 'paused'
    if prefs is not None and not getattr(prefs, SETTING_BY_TIER[tier]):
        return 'user_off'
    return ''


def create_notifications(rows):
    """bulk_create + schedule, then send whatever is due right now once the
    surrounding transaction commits."""
    if not rows:
        return []
    now = timezone.now()
    schedule(rows, now)
    created = Notification.objects.bulk_create(rows)
    due_users = {n.recipient_id for n in rows if n.push_state == 'pending' and n.push_after <= now}
    if due_users:
        transaction.on_commit(lambda: _deliver_in_background(due_users))
    return created


def _deliver_in_background(user_ids):
    def run():
        try:
            deliver_due(user_ids=user_ids)
        except Exception:
            logger.exception('Immediate push delivery failed')
        finally:
            close_old_connections()
    threading.Thread(target=run, daemon=True).start()


# ------------------------------------------------------------------
# Delivery
# ------------------------------------------------------------------

def deliver_due(now=None, user_ids=None):
    """Sends every due (recipient, group) as one push. Returns how many
    pushes went out. Each row is claimed with a conditional update, so two
    workers running this at once never send the same row twice."""
    now = now or timezone.now()
    due = Notification.objects.filter(push_state='pending', push_after__lte=now)
    if user_ids is not None:
        due = due.filter(recipient_id__in=user_ids)

    by_group = {}
    for row_id, recipient_id, group in due.values_list('id', 'recipient_id', 'push_group'):
        by_group.setdefault((recipient_id, group), []).append(row_id)

    config = AppConfig.load()
    sent = 0
    for (recipient_id, group), ids in by_group.items():
        claimed = [
            row_id for row_id in ids
            if Notification.objects.filter(id=row_id, push_state='pending').update(push_state='sending')
        ]
        if not claimed:
            continue
        rows = list(
            Notification.objects.filter(id__in=claimed)
            .select_related('recipient', 'actor', 'review__product', 'seek_request__matched_product')
            .order_by('created_at')
        )
        try:
            sent += _deliver_group(rows[0].recipient, group, rows, config, now)
        except Exception:
            logger.exception('Push delivery failed for user %s group %s', recipient_id, group)
            _mark(rows, 'skipped', 'error')
    return sent


def _mark(rows, state, reason='', pushed_at=None):
    Notification.objects.filter(id__in=[r.id for r in rows]).update(
        push_state=state, push_skip_reason=reason, pushed_at=pushed_at,
    )


def _reschedule(rows, when, group=None):
    fields = {'push_state': 'pending', 'push_after': when}
    if group is not None:
        fields['push_group'] = group
    Notification.objects.filter(id__in=[r.id for r in rows]).update(**fields)


def _display_name(user):
    full = f"{user.first_name or ''} {user.last_name or ''}".strip()
    return full.split(' ')[0] if full else user.user_name


def _names(users):
    names = [_display_name(u) for u in users]
    if len(names) == 1:
        return names[0]
    if len(names) == 2:
        return f'{names[0]} and {names[1]}'
    return f'{names[0]} and {len(names) - 1} others'


def _photo_url(field):
    return field.url if field and hasattr(field, 'url') else ''


def _product_data(product):
    if product is None:
        return {}
    return {
        'product_id': product.id,
        'product_title': product.product_title,
        'product_photo': _photo_url(product.product_photo),
    }


def _short_title(title, limit=60):
    title = (title or '').strip()
    return title if len(title) <= limit else title[:limit - 1].rstrip() + '…'


def _distinct_actors(rows):
    seen, actors = set(), []
    for r in rows:
        if r.actor_id not in seen:
            seen.add(r.actor_id)
            actors.append(r.actor)
    return actors


def _deliver_group(recipient, group, rows, config, now):
    from .healper import can_user_view_review, get_blocked_user_ids

    tier = TIER_BY_TYPE[rows[0].type]
    prefs = NotificationSettings.for_user(recipient)
    offset = _offset(prefs)

    reason = _blocked_reason(tier, prefs, config)
    if reason:
        _mark(rows, 'skipped', reason)
        return 0

    # Quiet hours may have moved (new offset, admin change) since scheduling.
    later = _after_quiet_hours(now, offset, config)
    if later > now:
        _reschedule(rows, later)
        return 0

    blocked = get_blocked_user_ids(recipient)
    live, dropped = [], []
    for r in rows:
        if r.read_at is not None or r.actor_id in blocked:
            dropped.append(r)
        elif r.review_id and not can_user_view_review(recipient, r.review):
            dropped.append(r)
        else:
            live.append(r)
    if dropped:
        _mark(dropped, 'skipped', 'seen_or_hidden')
    if not live:
        return 0

    day_start = _local_day_start(now, offset)
    if tier in (2, 3):
        sent_today = PushLog.objects.filter(user=recipient, tier__in=[2, 3], sent_at__gte=day_start).count()
        if sent_today >= config.push_daily_cap_tier23:
            _mark(live, 'skipped', 'daily_cap')
            return 0

    kind = group.split(':', 1)[0]
    if kind == 'can_help':
        too_many_today = PushLog.objects.filter(user=recipient, kind='can_help', sent_at__gte=day_start).exists()
        friend_recent = PushLog.objects.filter(
            user=recipient, kind='can_help', about_user=live[0].actor,
            sent_at__gte=now - timedelta(days=config.can_help_per_friend_days),
        ).exists()
        if too_many_today or friend_recent:
            _reschedule(live, _after_quiet_hours(_next_evening(now, offset, config), offset, config), DIGEST_GROUP)
            return 0

    if kind == DIGEST_GROUP and prefs.digest_skip_streak >= config.digest_skips_before_weekly and prefs.last_digest_at:
        weekly_due = prefs.last_digest_at + timedelta(days=7)
        if now < weekly_due:
            _reschedule(live, _after_quiet_hours(_next_evening(weekly_due, offset, config), offset, config))
            return 0

    if kind == 'likes':
        likes_today = PushLog.objects.filter(user=recipient, kind='likes', sent_at__gte=day_start).count()
        if likes_today >= config.like_pushes_per_day:
            _mark(live, 'skipped', 'like_cap')
            return 0

    message = _compose(kind, recipient, live, now)
    delivered = _send(recipient, tier=tier, group=group, about_user=live[0].actor if kind == 'can_help' else None, **message)
    if not delivered:
        _mark(live, 'skipped', 'no_device')
        return 0

    _mark(live[:1], 'sent', pushed_at=now)
    if len(live) > 1:
        _mark(live[1:], 'merged', pushed_at=now)
    if kind == DIGEST_GROUP:
        prefs.digest_skip_streak += 1
        prefs.last_digest_at = now
        prefs.save(update_fields=['digest_skip_streak', 'last_digest_at'])
    return 1


def _compose(kind, recipient, rows, now):
    """{'kind', 'title', 'body', 'data'} for one push. The title says what
    happened (it replaces the app name in the OS banner); the body names the
    product or what to do. `data` tells the app which screen to open."""
    first = rows[0]
    actors = _distinct_actors(rows)

    if kind == 'ask':
        product = first.review.product
        # Answers already pushed for this ask today: rewrite as one line.
        earlier = (Notification.objects
            .filter(recipient=recipient, type='ask_answered', push_group=first.push_group,
                    read_at__isnull=True, created_at__gte=now - ANSWER_MERGE_WINDOW)
            .exclude(id__in=[r.id for r in rows])
            .select_related('actor').order_by('created_at'))
        all_actors = _distinct_actors(list(earlier) + rows)
        product_title = _short_title(product.product_title, 80)
        if len(all_actors) == 1:
            title = f'{_display_name(all_actors[0])} reviewed your ask'
            body = product_title
        else:
            title = f'{len(all_actors)} people reviewed your ask'
            body = f'{_names(all_actors)} reviewed {product_title}'
        return {
            'kind': 'ask_answered',
            'title': title,
            'body': body,
            'data': {'screen': 'product', **_product_data(product)},
        }

    if kind == 'follow_request':
        return {
            'kind': 'follow_request',
            'title': 'New follow request',
            'body': f'{_display_name(first.actor)} wants to follow you. Tap to accept or decline.',
            'data': {'screen': 'follow_requests'},
        }

    if kind == 'follow_accepted':
        name = _display_name(first.actor)
        return {
            'kind': 'follow_accepted',
            'title': f'{name} accepted your request',
            'body': f"You can now see {name}'s reviews and asks.",
            'data': {'screen': 'profile', 'user_id': first.actor_id},
        }

    if kind == 'likes':
        product = first.review.product
        return {
            'kind': 'likes',
            'title': f'{_names(actors)} liked your review',
            'body': f'Your review of {_short_title(product.product_title, 80)}',
            'data': {'screen': 'product', **_product_data(product)},
        }

    if kind == FOLLOWERS_GROUP:
        if len(actors) == 1:
            return {
                'kind': 'followers',
                'title': f'{_display_name(actors[0])} followed you',
                'body': 'Tap to see their profile and reviews.',
                'data': {'screen': 'profile', 'user_id': actors[0].id},
            }
        return {
            'kind': 'followers',
            'title': f'{len(actors)} new followers',
            'body': f'{_names(actors)} started following you.',
            'data': {'screen': 'followers', 'user_id': recipient.id},
        }

    if kind == 'can_help':
        seek = first.seek_request
        return {
            'kind': 'can_help',
            'title': f'{_display_name(first.actor)} needs your review',
            'body': f"They're asking about {_short_title(seek.matched_product.product_title)}. "
                    f"You've reviewed it, so tap to help.",
            'data': {'screen': 'product', **_product_data(seek.matched_product)},
        }

    # Friends' asks digest.
    labels = []
    for r in rows:
        seek = r.seek_request
        label = _short_title(seek.matched_product.product_title if seek.matched_product_id else seek.query_text, 40)
        if label and label not in labels:
            labels.append(label)
    shown = labels[:3]
    if len(labels) > 3:
        items = ', '.join(shown) + f' and {len(labels) - 3} more'
    elif len(shown) > 1:
        items = ', '.join(shown[:-1]) + f' and {shown[-1]}'
    else:
        items = shown[0] if shown else 'a few products'
    who = _display_name(actors[0]) + ' is' if len(actors) == 1 else f'{len(actors)} friends are'
    return {
        'kind': 'digest',
        'title': f'{who} asking for reviews',
        'body': items,
        'data': {'screen': 'asks'},
    }


# ------------------------------------------------------------------
# FCM
# ------------------------------------------------------------------

def _send(user, kind, tier, body, data, group='', about_user=None, title=None, errors=None):
    """Sends one push to every device of `user`. Returns the PushLog when at
    least one device took it, else None. Dead tokens are removed; why each
    device refused goes into `errors`, if given."""
    tokens = list(DeviceToken.objects.filter(user=user))
    if not tokens:
        return None
    log = PushLog.objects.create(
        user=user, kind=kind, tier=tier, group=group, about_user=about_user,
        title=title or '', body=body,
    )
    payload = {k: str(v) for k, v in {**data, 'kind': kind, 'log_id': log.id}.items() if v is not None}
    delivered = send_to_devices(tokens, title, body, payload, collapse_key=group or kind, errors=errors)
    if not delivered:
        log.delete()
        return None
    log.devices = delivered
    log.save(update_fields=['devices'])
    return log


def send_to_devices(tokens, title, body, data, collapse_key, errors=None):
    """FCM send — kept separate so tests can replace it. Returns how many
    devices accepted the message."""
    from firebase_admin import messaging
    from .firebase_client import init_firebase

    init_firebase()
    tag = collapse_key[:64]
    messages = [
        messaging.Message(
            token=t.token,
            notification=messaging.Notification(title=title, body=body),
            data=data,
            android=messaging.AndroidConfig(
                priority='high',
                notification=messaging.AndroidNotification(tag=tag),
            ),
            apns=messaging.APNSConfig(
                headers={'apns-collapse-id': tag},
                payload=messaging.APNSPayload(aps=messaging.Aps(thread_id=tag, sound='default')),
            ),
        )
        for t in tokens
    ]
    response = messaging.send_each(messages)
    dead = []
    for t, result in zip(tokens, response.responses):
        if result.success:
            continue
        reason = f'{type(result.exception).__name__}: {result.exception}'
        logger.warning('Push to device %s (%s) failed: %s', t.id, t.platform, reason)
        if errors is not None:
            errors.append(reason)
        if isinstance(
            result.exception, (messaging.UnregisteredError, messaging.SenderIdMismatchError),
        ):
            dead.append(t.id)
    if dead:
        DeviceToken.objects.filter(id__in=dead).delete()
    return response.success_count


def send_test_push(user, body):
    """Admin console's "send a test push" — ignores every rule above.
    Returns (PushLog, None) when sent, else (None, why not)."""
    if not DeviceToken.objects.filter(user=user).exists():
        return None, 'no device registered for pushes'
    errors = []
    log = _send(user, kind='test', tier=0, body=body, data={'screen': 'notifications'}, errors=errors)
    if log:
        return log, None
    return None, 'Firebase refused it — ' + ('; '.join(dict.fromkeys(errors)) or 'no reason given')


def mark_push_opened(user, log_id):
    """The app reports a tapped push. Opening a digest puts it back on the
    daily schedule."""
    log = PushLog.objects.filter(id=log_id, user=user).first()
    if log is None:
        return False
    if log.opened_at is None:
        log.opened_at = timezone.now()
        log.save(update_fields=['opened_at'])
    if log.kind == 'digest':
        NotificationSettings.objects.filter(user=user).update(digest_skip_streak=0)
    return True


# ------------------------------------------------------------------
# Periodic runner
# ------------------------------------------------------------------

def _take_lease(name, seconds):
    now = timezone.now()
    try:
        JobLease.objects.get_or_create(name=name, defaults={'locked_until': now - timedelta(seconds=1)})
    except Exception:
        pass  # another worker created it first
    return JobLease.objects.filter(name=name, locked_until__lte=now).update(
        locked_until=now + timedelta(seconds=seconds), last_run_at=now,
    ) == 1


def run_push_jobs():
    """One scheduler tick: delivers everything due. Safe to call from every
    worker — only the one holding the lease runs. Returns pushes sent, or
    None if another worker holds the lease."""
    if not _take_lease('push-jobs', seconds=90):
        return None
    return deliver_due()


_ticker_started = False


def start_background_ticker(interval_seconds=120):
    """Runs run_push_jobs() every `interval_seconds` in a daemon thread of
    this web process (started from wsgi.py). Needs the App Service to stay
    awake — "Always On" in Azure."""
    global _ticker_started
    if _ticker_started:
        return
    _ticker_started = True

    def loop():
        while True:
            time.sleep(interval_seconds)
            try:
                run_push_jobs()
            except Exception:
                logger.exception('Push scheduler tick failed')
            finally:
                close_old_connections()

    threading.Thread(target=loop, name='push-ticker', daemon=True).start()
