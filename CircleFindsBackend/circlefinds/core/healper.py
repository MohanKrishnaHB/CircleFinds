from django.db.models import Avg, CharField, Count, F, Max, Q, Value
from django.db.models.functions import Lower, Replace
from django.utils import timezone
from datetime import timedelta
from collections import Counter

from .integrations import amazon_autocomplete_keywords, openai_summarize_community_reviews, openai_web_review_summary
from .push import create_notifications
from .models import AppConfig, Block, ContactHash, Follow, Like, Notification, Product, ProductAiSummary, Review, SearchKeyword, SeekRequest, User  # Import here to avoid circular imports
import hashlib
import os
import uuid
from urllib.parse import urlparse

import requests
from django.core.files.base import ContentFile


def _normalize_for_search(text):
    """Lowercases and strips whitespace so "Air Fryer", "air fryer", and
    "airfryer" all compare equal — users don't reliably remember/type
    multi-word spacing exactly."""
    return (text or '').strip().lower().replace(' ', '')


def refresh_product_rating(product_id):
    """Recomputes Product.average_rating/review_count from its reviews.
    Uses .update() so it neither bumps last_updated_at nor fails if the
    product is mid-delete. "I use this" marks (no rating) aren't reviews,
    so they count toward neither."""
    stats = Review.objects.filter(product_id=product_id).aggregate(
        average=Avg('rating'), count=Count('rating'),
    )
    Product.objects.filter(id=product_id).update(
        average_rating=stats['average'], review_count=stats['count'],
    )


def hash_value(input_string: str) -> str:
    encoded = input_string.encode('utf-8')
    digest = hashlib.md5(encoded).hexdigest()
    return digest


def find_or_create_product(normalized):
    """
    Look up a shared Product by (source, external_id) when we have an ASIN,
    otherwise by exact product_link. Creates (and downloads the image for)
    one if it doesn't exist yet — flagged `was_created` on the returned
    instance, so callers can tell a brand-new product from an existing one.
    """
    source = normalized.get('source') or 'other'
    external_id = (normalized.get('external_id') or '').strip()
    product_link = (normalized.get('link') or '').strip()

    product = None
    if external_id:
        product = Product.objects.filter(source=source, external_id=external_id).first()
    elif product_link:
        product = Product.objects.filter(product_link=product_link).first()

    if product:
        return product

    product_photo = None
    image_url = (normalized.get('image') or '').strip()
    if image_url:
        try:
            resp = requests.get(image_url, timeout=20)
            resp.raise_for_status()
            # Path only — Flipkart image URLs end in "?q=90".
            ext = os.path.splitext(urlparse(image_url).path)[1] or '.jpg'
            filename = f"{uuid.uuid4().hex}{ext}"
            product_photo = ContentFile(resp.content, name=filename)
        except requests.RequestException:
            product_photo = None

    product = Product.objects.create(
        source=source,
        external_id=external_id,
        product_title=(normalized.get('title') or '').strip(),
        product_description=(normalized.get('description') or '').strip(),
        category=(normalized.get('category') or '').strip(),
        product_link=product_link,
        product_photo=product_photo,
    )
    product.was_created = True
    return product


def get_following_ids(user, status='accepted'):
    return list(
        Follow.objects.filter(follower=user, status=status).values_list('followee_id', flat=True)
    )


def get_follower_ids(user, status='accepted'):
    return list(
        Follow.objects.filter(followee=user, status=status).values_list('follower_id', flat=True)
    )


def get_follow_status(follower, followee):
    """Returns 'accepted', 'pending', or None if no relationship exists."""
    link = Follow.objects.filter(follower=follower, followee=followee).first()
    return link.status if link else None


def get_blocked_user_ids(user):
    """IDs of anyone `user` has blocked, plus anyone who has blocked `user` —
    a block hides content in both directions."""
    return set(Block.objects.filter(blocker=user).values_list('blocked_id', flat=True)) | set(
        Block.objects.filter(blocked=user).values_list('blocker_id', flat=True)
    )


def can_user_view_profile_content(viewer, owner):
    """
    Whether viewer can see owner's products/profile detail.

    Public accounts are visible to everyone; private accounts only to accepted
    followers (and the owner themself). A block in either direction hides the
    profile entirely, regardless of privacy setting.
    """
    if viewer.id == owner.id:
        return True
    if Block.objects.filter(Q(blocker=viewer, blocked=owner) | Q(blocker=owner, blocked=viewer)).exists():
        return False
    if not owner.is_private:
        return True
    return Follow.objects.filter(follower=viewer, followee=owner, status='accepted').exists()


def can_see_use_marks(viewer, owner):
    """Whether viewer sees owner's bare "I use this" marks (no rating):
    only owner themself and their accepted followers — even on a public
    account, whose real reviews everyone sees."""
    if viewer.id == owner.id:
        return True
    return Follow.objects.filter(follower=viewer, followee=owner, status='accepted').exists()


def can_user_view_review(viewer, review):
    if review.rating is None and not can_see_use_marks(viewer, review.user):
        return False
    return can_user_view_profile_content(viewer, review.user)


def get_feed_queryset(viewer):
    """Feed = reviews from accounts I follow (accepted) + my own reviews.
    A bare "I use this" mark (no rating) isn't a review, so it never lists
    a product here."""
    owner_ids = get_following_ids(viewer) + [viewer.id]
    return (
        Review.objects.filter(user_id__in=owner_ids, rating__isnull=False)
        .exclude(user_id__in=get_blocked_user_ids(viewer))
        .select_related('user', 'product')
        .distinct()
    )


def get_searchable_reviews_queryset(viewer):
    """
    Search surfaces: public accounts' reviews, accounts I follow (even if
    private), and my own reviews.
    """
    following_ids = get_following_ids(viewer)
    return (
        Review.objects.filter(
            Q(user__is_private=False) | Q(user_id__in=following_ids) | Q(user_id=viewer.id)
        )
        .exclude(user_id__in=get_blocked_user_ids(viewer))
        .select_related('user', 'product')
        .distinct()
    )


def get_product_reviews_grouped(viewer, product):
    """
    Splits a product's reviews (excluding the viewer's own) into the groups
    below. A bare "I use this" mark (no rating) only counts from someone the
    viewer follows — anyone else's is left out entirely.
    - following: reviewers the viewer directly follows.
    - second_degree: reviewers not followed directly, but followed by
      someone the viewer follows — paired with that connecting follow.
    - public: everyone else visible (public accounts only).
    - private_others: private accounts the viewer has no path to — their
      review content stays hidden, but they're returned (not dropped) so
      the caller can offer a "follow them to see it" affordance.

    Returns (your_review, following_reviews, second_degree_pairs, public_reviews, private_others).
    """
    following_ids = set(get_following_ids(viewer))

    your_review = (
        Review.objects.filter(product=product, user=viewer).select_related('user').first()
    )
    reviews = (
        Review.objects.filter(product=product)
        .exclude(user=viewer)
        .exclude(user_id__in=get_blocked_user_ids(viewer))
        .select_related('user')
        .order_by('-created_at')
    )

    following_reviews = []
    other_visible = []
    private_others = []
    for review in reviews:
        if review.user_id in following_ids:
            following_reviews.append(review)
        elif review.rating is None:
            # Just an "I use this" mark, no review — only worth showing
            # from someone the viewer follows.
            continue
        elif not review.user.is_private:
            other_visible.append(review)
        else:
            private_others.append(review.user)

    other_ids = [review.user_id for review in other_visible]
    via_by_followee_id = {}
    if following_ids and other_ids:
        mutual_links = (
            Follow.objects.filter(
                follower_id__in=following_ids,
                followee_id__in=other_ids,
                status='accepted',
            )
            .select_related('follower')
            .order_by('follower__user_name')
        )
        for link in mutual_links:
            via_by_followee_id.setdefault(link.followee_id, link.follower)

    second_degree = []
    public_reviews = []
    for review in other_visible:
        via = via_by_followee_id.get(review.user_id)
        if via:
            second_degree.append((review, via))
        else:
            public_reviews.append(review)

    return your_review, following_reviews, second_degree, public_reviews, private_others


def _open_product_asks(viewer, product):
    return (SeekRequest.objects
        .filter(matched_product=product, status='open', asked_publicly=True)
        .exclude(user_id__in=get_blocked_user_ids(viewer)))


def get_product_seekers(viewer, product, limit=20):
    """The people the viewer follows who have asked (via 'Ask Review' on
    this product's detail page) to be reviewed on this exact product, most
    recent first — and the viewer themself last, if they've asked too.
    Anyone else asking is only counted (get_product_community_seeker_count),
    never named. Excludes blocked users. Every matching seek is already
    asked_publicly (set unconditionally by create_seek_view /
    toggle_product_ask), so identity is never hidden here the way it is for
    plain-text seeks."""
    following_ids = set(get_following_ids(viewer))
    seeks = (_open_product_asks(viewer, product)
        .filter(user_id__in=following_ids | {viewer.id})
        .select_related('user')
        .order_by('-last_seen_at'))

    friends, viewer_asked, seen_user_ids = [], False, set()
    for seek in seeks:
        if seek.user_id in seen_user_ids:
            continue
        seen_user_ids.add(seek.user_id)
        if seek.user_id == viewer.id:
            viewer_asked = True
        else:
            friends.append(seek.user)
    return friends[:limit] + ([viewer] if viewer_asked else [])


def get_product_community_seeker_count(viewer, product):
    """How many people the viewer doesn't follow have asked for a review
    of this product — shown only as a number."""
    return (_open_product_asks(viewer, product)
        .exclude(user_id__in=set(get_following_ids(viewer)) | {viewer.id})
        .values('user_id').distinct().count())


def get_seekers_by_product(viewer, product_ids):
    """Batched version of get_product_seekers's circle-filtering, for
    annotating a whole page of products at once (e.g. the Add-Review
    browse list) without a per-product query. Returns
    {product_id: [User, ...]}, excluding the viewer themselves — this is
    for showing 'X (and N others) is looking for a review' on someone
    else's behalf, not the viewer's own asks."""
    if not product_ids:
        return {}

    circle_ids = set(get_following_ids(viewer)) | set(get_follower_ids(viewer))
    seeks = (SeekRequest.objects
        .filter(
            matched_product_id__in=product_ids, status='open', asked_publicly=True,
            user_id__in=circle_ids,
        )
        .exclude(user_id__in=get_blocked_user_ids(viewer))
        .select_related('user')
        .order_by('-last_seen_at'))

    by_product = {}
    for seek in seeks:
        bucket = by_product.setdefault(seek.matched_product_id, [])
        if seek.user_id not in {u.id for u in bucket}:
            bucket.append(seek.user)
    return by_product


def get_sought_after_product_ids(viewer, exclude_product_ids=None):
    """Distinct product ids someone in the viewer's circle is currently
    asking for a review on, most-recently-asked first — used to float
    'people are looking for this' products to the top of the Add-Review
    browse list ahead of everything else. Same circle-filtering rule as
    get_product_seekers/get_seekers_by_product."""
    circle_ids = set(get_following_ids(viewer)) | set(get_follower_ids(viewer))
    seeks = (SeekRequest.objects
        .filter(matched_product__isnull=False, status='open', asked_publicly=True, user_id__in=circle_ids)
        .exclude(user_id__in=get_blocked_user_ids(viewer))
        .exclude(matched_product_id__in=exclude_product_ids or [])
        .order_by('-last_seen_at')
        .values_list('matched_product_id', flat=True))

    ordered_ids = []
    seen = set()
    for product_id in seeks:
        if product_id not in seen:
            seen.add(product_id)
            ordered_ids.append(product_id)
    return ordered_ids


# Sanity bound on how many hashes a single sync call accepts — comfortably
# above any real contact book, just a guard against a malformed/abusive payload.
MAX_CONTACT_HASHES = 2000


def sync_contact_hashes(owner, hashes):
    """Replace-all: the client sends its full current hash set each sync, so
    we drop whatever was there before and store exactly this snapshot."""
    deduped = list({h for h in hashes if h})[:MAX_CONTACT_HASHES]
    ContactHash.objects.filter(owner=owner).delete()
    ContactHash.objects.bulk_create(
        [ContactHash(owner=owner, phone_number_hash=h) for h in deduped],
        ignore_conflicts=True,
    )
    return len(deduped)


def get_contact_matched_user_ids(viewer):
    """IDs of other users whose phone_number_hash appears in the viewer's
    synced contact hashes — the raw phone numbers behind those hashes were
    never sent to or stored by the backend, only the hashes themselves."""
    hashes = ContactHash.objects.filter(owner=viewer).values_list('phone_number_hash', flat=True)
    return set(
        User.objects.filter(phone_number_hash__in=hashes).exclude(id=viewer.id).values_list('id', flat=True)
    )


def get_contact_matched_users(viewer, limit=20):
    """Contacts-only suggestions (no popularity fallback) — used right after
    a sync, where "people from your contacts" specifically is the point."""
    following_ids = get_following_ids(viewer)
    requested_ids = Follow.objects.filter(follower=viewer).values_list('followee_id', flat=True)
    exclude_ids = set(following_ids) | set(requested_ids) | get_blocked_user_ids(viewer)
    exclude_ids.add(viewer.id)

    matched_ids = get_contact_matched_user_ids(viewer) - exclude_ids
    users = list(User.objects.filter(id__in=matched_ids)[:limit])
    return users


def get_suggested_users(viewer, limit=10):
    """
    'People you may know': people from the viewer's synced contacts first (a
    saved phone number is the strongest signal), then people who reviewed a
    product the viewer is themselves seeking (a strong topical match), then
    accounts followed by accounts the viewer already follows (ranked by
    number of mutual connections), topped up with popular public accounts
    when there aren't enough candidates.
    """
    following_ids = get_following_ids(viewer)
    requested_ids = Follow.objects.filter(follower=viewer).values_list('followee_id', flat=True)
    exclude_ids = set(following_ids) | set(requested_ids) | get_blocked_user_ids(viewer)
    exclude_ids.add(viewer.id)

    ranked_ids = []
    contact_ids = get_contact_matched_user_ids(viewer) - exclude_ids
    if contact_ids:
        ranked_ids = list(contact_ids)[:limit]
        exclude_ids |= contact_ids

    if len(ranked_ids) < limit:
        seek_product_ids = list(
            SeekRequest.objects.filter(user=viewer, status='open')
            .exclude(matched_product=None)
            .values_list('matched_product_id', flat=True)
            .distinct()
        )
        if seek_product_ids:
            remaining = limit - len(ranked_ids)
            reviewers = (
                Review.objects.filter(product_id__in=seek_product_ids)
                .exclude(user_id__in=exclude_ids)
                .values('user_id')
                .annotate(latest_review_at=Max('created_at'))
                .order_by('-latest_review_at')
            )
            reviewer_ids = [row['user_id'] for row in reviewers[:remaining]]
            ranked_ids += reviewer_ids
            exclude_ids |= set(reviewer_ids)

    if len(ranked_ids) < limit and following_ids:
        mutual = (
            Follow.objects.filter(follower_id__in=following_ids, status='accepted')
            .exclude(followee_id__in=exclude_ids)
            .values('followee_id')
            .annotate(mutual_count=Count('follower_id', distinct=True))
            .order_by('-mutual_count')
        )
        remaining = limit - len(ranked_ids)
        mutual_ids = [row['followee_id'] for row in mutual[:remaining]]
        ranked_ids += mutual_ids
        exclude_ids |= set(mutual_ids)

    if len(ranked_ids) < limit:
        remaining = limit - len(ranked_ids)
        popular = (
            User.objects.filter()
            .exclude(id__in=exclude_ids | set(ranked_ids))
            .annotate(
                follower_count=Count(
                    'follower_links',
                    filter=Q(follower_links__status='accepted'),
                )
            )
            .order_by('-follower_count', '-created_at')[:remaining]
        )
        ranked_ids += [u.id for u in popular]

    users_by_id = {u.id: u for u in User.objects.filter(id__in=ranked_ids)}
    return [users_by_id[uid] for uid in ranked_ids if uid in users_by_id]


def create_or_update_follow(follower, followee):
    """
    Create a follow edge follower -> followee.

    Private followees start 'pending'; public followees are 'accepted'
    immediately. Returns (follow, created).
    """
    if follower.id == followee.id:
        raise ValueError('Cannot follow yourself')

    desired_status = 'pending' if followee.is_private else 'accepted'
    follow, created = Follow.objects.get_or_create(
        follower=follower,
        followee=followee,
        defaults={'status': desired_status},
    )

    if not created and follow.status == 'pending' and not followee.is_private:
        # Followee went from private -> public while a request was pending.
        follow.status = 'accepted'
        follow.responded_at = timezone.now()
        follow.save(update_fields=['status', 'responded_at'])

    if created:
        create_notifications([Notification(
            recipient=followee, actor=follower,
            type='follow_request' if follow.status == 'pending' else 'new_follower',
        )])

    return follow, created


def remove_follow(follower, followee):
    Follow.objects.filter(follower=follower, followee=followee).delete()
    # Undo cancels: a withdrawn request or an unfollow takes its
    # notification (and any push still waiting) with it.
    Notification.objects.filter(
        recipient=followee, actor=follower, type__in=['follow_request', 'new_follower'],
    ).delete()


def block_user(blocker, blocked):
    """Blocks `blocked` and severs any follow ties between the two, in
    either direction, so the relationship (and the content it gated)
    disappears immediately. Returns (block, created)."""
    if blocker.id == blocked.id:
        raise ValueError('Cannot block yourself')

    block, created = Block.objects.get_or_create(blocker=blocker, blocked=blocked)
    Follow.objects.filter(Q(follower=blocker, followee=blocked) | Q(follower=blocked, followee=blocker)).delete()
    return block, created


def unblock_user(blocker, blocked):
    Block.objects.filter(blocker=blocker, blocked=blocked).delete()


def toggle_like(user, review):
    """Toggles `user`'s like on `review`. Returns (liked, like_count)."""
    like = Like.objects.filter(user=user, review=review).first()
    if like:
        like.delete()
        liked = False
        Notification.objects.filter(recipient_id=review.user_id, actor=user, type='review_liked', review=review).delete()
    else:
        Like.objects.create(user=user, review=review)
        liked = True
        if review.user_id != user.id:
            create_notifications([Notification(
                recipient_id=review.user_id, actor=user, type='review_liked', review=review,
            )])
    return liked, review.likes.count()


def respond_to_follow_request(followee, follower_id, accept):
    """Accept or reject a pending follow request addressed to `followee`."""
    try:
        follow = Follow.objects.get(follower_id=follower_id, followee=followee, status='pending')
    except Follow.DoesNotExist:
        return None

    request_notifications = Notification.objects.filter(
        recipient=followee, actor_id=follower_id, type='follow_request',
    )
    if accept:
        follow.status = 'accepted'
        follow.responded_at = timezone.now()
        follow.save(update_fields=['status', 'responded_at'])
        request_notifications.filter(read_at__isnull=True).update(read_at=timezone.now())
        create_notifications([Notification(recipient_id=follower_id, actor=followee, type='follow_accepted')])
        return follow

    follow.delete()
    request_notifications.delete()
    return None


def _search_match(q):
    """(annotated Review queryset, Q) for matching `q` against product
    title/description with whitespace ignored — see _normalize_for_search."""
    normalized_q = _normalize_for_search(q)
    base = Review.objects.annotate(
        _norm_title=Replace(
            Lower('product__product_title'), Value(' '), Value(''), output_field=CharField(),
        ),
        _norm_description=Replace(
            Lower('product__product_description'), Value(' '), Value(''), output_field=CharField(),
        ),
    )
    title_match = Q(_norm_title__icontains=normalized_q) | Q(_norm_description__icontains=normalized_q)
    return base, title_match


def get_search_sections(viewer, q):
    """Returns (following_qs, community_qs). `community_qs` covers everyone
    the viewer doesn't follow and isn't blocked by — public accounts and
    private accounts alike; the view aggregates it per-product (a review
    count, not any single reviewer's identity), so including private
    accounts here doesn't leak who they are.

    Matching ignores whitespace differences between the query and the
    product's title/description (see _normalize_for_search) so "airfryer"
    still finds a product titled "Air Fryer". Bare "I use this" marks (no
    rating) aren't reviews, so they never make a product a result."""
    following_ids = get_following_ids(viewer)
    blocked_ids = get_blocked_user_ids(viewer)
    base, title_match = _search_match(q)
    base = base.filter(rating__isnull=False)

    following_qs = (base
        .filter(title_match, Q(user_id__in=following_ids) | Q(user_id=viewer.id))
        .exclude(user_id__in=blocked_ids)
        .select_related('user', 'product').distinct())

    community_qs = (base
        .filter(title_match)
        .exclude(user_id__in=following_ids).exclude(user_id=viewer.id)
        .exclude(user_id__in=blocked_ids)
        .select_related('user', 'product').distinct())

    return following_qs, community_qs


def log_or_touch_seek(user, query_text, has_local_results, matched_product=None, cooldown_days=14):
    """Dedupe within cooldown window; else create. Returns the SeekRequest."""
    normalized = query_text.strip().lower()
    cutoff = timezone.now() - timedelta(days=cooldown_days)
    existing = SeekRequest.objects.filter(
        user=user, normalized_query=normalized, status='open', created_at__gte=cutoff
    ).first()
    if existing:
        existing.last_seen_at = timezone.now()
        existing.search_count += 1
        if has_local_results:
            existing.has_local_results = True
        existing.save(update_fields=['last_seen_at', 'search_count', 'has_local_results'])
        return existing
    return SeekRequest.objects.create(
        user=user, query_text=query_text, normalized_query=normalized,
        has_local_results=has_local_results, matched_product=matched_product,
    )


def _title_terms(product_title):
    return [(product_title or '').strip().lower()]


FRIEND_REVIEWS_TO_RESOLVE_SEEK = 2


def resolve_seeks_for_review(review):
    """Called after a review is created/updated. Closes a matching open seek
    only once its seeker has FRIEND_REVIEWS_TO_RESOLVE_SEEK reviews of the
    product from accounts they follow — or has reviewed it themselves.
    Reviews from strangers never close anyone's ask, and neither do
    "I use this" marks, which carry no opinion."""
    product = review.product
    matches = Q(matched_product=product) | Q(normalized_query__in=_title_terms(product.product_title))
    open_seeks = list(SeekRequest.objects.filter(matches, status='open').only('id', 'user_id'))
    if not open_seeks:
        return

    reviewer_ids = set(
        Review.objects.filter(product=product, rating__isnull=False).values_list('user_id', flat=True)
    )
    friend_review_counts = Counter(
        Follow.objects
        .filter(
            follower_id__in={s.user_id for s in open_seeks},
            followee_id__in=reviewer_ids,
            status='accepted',
        )
        .values_list('follower_id', flat=True)
    )
    resolved_ids = [
        s.id for s in open_seeks
        if s.user_id in reviewer_ids or friend_review_counts[s.user_id] >= FRIEND_REVIEWS_TO_RESOLVE_SEEK
    ]
    if resolved_ids:
        (SeekRequest.objects
            .filter(id__in=resolved_ids)
            .update(status='resolved', resolved_at=timezone.now(), resolved_by_review=review))


def get_grouped_seeks_for_followers(viewer, limit=20, offset=0, per_user_limit=4):
    """Open, no-local-result asks from accounts I follow, with everyone who
    asked about the same thing combined into one entry — the same product,
    or for a plain text ask, the same words — so "Shalini and 2 others"
    shows once instead of three cards. Each entry is
    {'seek': the most recent ask (whose asker is named), 'other_seekers':
    how many other people asked, 'viewer_asked': whether the viewer is
    asking too}. Most recent first; `offset`/`limit` page through entries.
    per_user_limit caps how many entries one person can lead, so one
    prolific seeker can't crowd out everyone else.

    Only seeks the seeker explicitly asked about (asked_publicly) ever
    surface — merely searching for something, however often, is never
    shown to followers."""
    following_ids = get_following_ids(viewer)
    qs = (SeekRequest.objects
        .filter(user_id__in=following_ids, status='open', has_local_results=False)
        .filter(asked_publicly=True)
        .exclude(user_id__in=get_blocked_user_ids(viewer))
        .select_related('user', 'matched_product')
        .order_by('-last_seen_at'))

    groups, led_by = {}, Counter()
    for seek in qs:
        key = ('product', seek.matched_product_id) if seek.matched_product_id else ('query', seek.normalized_query)
        group = groups.get(key)
        if group is None:
            if led_by[seek.user_id] >= per_user_limit:
                continue
            led_by[seek.user_id] += 1
            groups[key] = {'seek': seek, 'seekers': {seek.user_id}}
        else:
            group['seekers'].add(seek.user_id)

    page = list(groups.values())[offset:offset + limit]
    mine = SeekRequest.objects.filter(user=viewer, status='open', asked_publicly=True)
    my_products = set(mine.exclude(matched_product=None).values_list('matched_product_id', flat=True))
    my_queries = set(mine.filter(matched_product=None).values_list('normalized_query', flat=True))
    return [
        {
            'seek': group['seek'],
            'other_seekers': len(group['seekers']) - 1,
            'viewer_asked': (
                group['seek'].matched_product_id in my_products
                if group['seek'].matched_product_id
                else group['seek'].normalized_query in my_queries
            ),
        }
        for group in page
    ]


def get_common_seek_pool(limit=30):
    """Global (not follow-scoped) pool of popular seek query texts, for
    onboarding surfaces with no follow graph yet to lean on: the 'which
    products are you looking for' pill picker, and the Add-Review picker's
    fallback when the user follows no one with a qualifying open seek.

    Groups by normalized_query, ranked by distinct-user count (how many
    different people are looking for this — not just how many times one
    person re-searched it). Picks one representative row per group,
    preferring one with matched_product set so a pill picked from here
    gives the resulting SeekRequest a real Product FK immediately (which
    is what the reviewed-matching-product ranking tier in
    get_suggested_users keys off).
    """
    grouped = (
        SeekRequest.objects
        .exclude(status='dismissed')
        .values('normalized_query')
        .annotate(seeker_count=Count('user_id', distinct=True))
        .order_by('-seeker_count')[:limit]
    )
    out = []
    for row in grouped:
        norm = row['normalized_query']
        rep = (
            SeekRequest.objects
            .filter(normalized_query=norm)
            .exclude(status='dismissed')
            .order_by(F('matched_product_id').desc(nulls_last=True), '-last_seen_at')
            .first()
        )
        if not rep:
            continue
        out.append({
            'query_text': rep.query_text,
            'matched_product_id': rep.matched_product_id,
            'seeker_count': row['seeker_count'],
        })
    return out


def get_product_suggestions(q, limit=8):
    """Autocomplete strings for the search box, sourced only from Amazon
    autocomplete — catalog titles and past searches are deliberately left
    out for now. Live keywords are saved to SearchKeyword as they come in;
    when the API gives nothing (no key, network error, quota exhausted),
    previously saved keywords are served instead."""
    live = amazon_autocomplete_keywords(q)
    if not live:
        return list(SearchKeyword.objects
            .filter(keyword__startswith=q.strip().lower())
            .order_by('keyword')
            .values_list('keyword', flat=True)[:limit])

    SearchKeyword.objects.bulk_create(
        [SearchKeyword(keyword=k.lower()[:255]) for k in live],
        ignore_conflicts=True,
    )
    seen, out = set(), []
    for keyword in live:
        if keyword.lower() in seen:
            continue
        seen.add(keyword.lower())
        out.append(keyword)
        if len(out) >= limit:
            break
    return out


def toggle_product_ask(user, product):
    """Toggles `user`'s 'Ask Review' request for this exact product — the
    product detail page's Ask Review button. Returns True if now asked,
    False if now un-asked (dismissed)."""
    existing = SeekRequest.objects.filter(user=user, matched_product=product, status='open').first()
    if existing:
        existing.status = 'dismissed'
        existing.save(update_fields=['status'])
        return False

    seek = log_or_touch_seek(user, product.product_title, has_local_results=False, matched_product=product)
    mark_seek_asked(seek)
    return True


def toggle_product_use(user, product):
    """Toggles `user`'s "I use this" mark on a product — a review row with
    no rating. A real review already says they use it, so it's left alone.
    Returns True if the user now uses it (marked or reviewed), False if the
    mark was removed."""
    existing = Review.objects.filter(user=user, product=product).first()
    if existing is None:
        Review.objects.create(user=user, product=product, rating=None)
        return True
    if existing.rating is None:
        existing.delete()
        return False
    return True


def notify_followers(actor, notif_type, **kwargs):
    """Fans a Notification out to every accepted follower of `actor` (and
    schedules any push for it — core/push.py)."""
    follower_ids = Follow.objects.filter(
        followee=actor, status='accepted',
    ).values_list('follower_id', flat=True)
    create_notifications([
        Notification(recipient_id=fid, actor=actor, type=notif_type, **kwargs)
        for fid in follower_ids
    ])


def notify_review_added(review):
    """A new review (not an "I use this" mark) notifies the reviewer's
    followers. Followers with an open ask for this product get
    'ask_answered' — a Tier 1 push — instead of the in-app-only
    'review_added'. Must run before resolve_seeks_for_review, which may
    close those asks."""
    product = review.product
    follower_ids = get_follower_ids(review.user)
    if not follower_ids:
        return
    matches = Q(matched_product=product) | Q(
        matched_product__isnull=True, normalized_query__in=_title_terms(product.product_title),
    )
    asks = {
        seek.user_id: seek
        for seek in SeekRequest.objects
        .filter(matches, status='open', asked_publicly=True, user_id__in=follower_ids)
        .order_by('last_seen_at')
    }
    create_notifications([
        Notification(
            recipient_id=fid, actor=review.user, review=review,
            type='ask_answered' if fid in asks else 'review_added',
            seek_request=asks.get(fid),
        )
        for fid in follower_ids
    ])


def mark_seek_asked(seek):
    """Called when the owning user taps 'Ask for Review'. Idempotent —
    also the single choke point for fanning out 'ask_posted'
    notifications, so a repeat tap never double-notifies."""
    if not seek.asked_publicly:
        seek.asked_publicly = True
        seek.asked_at = timezone.now()
        seek.save(update_fields=['asked_publicly', 'asked_at'])
        notify_followers(seek.user, 'ask_posted', seek_request=seek)
    return seek


def _refresh_community_ai_summary(summary, product):
    """Regenerates `summary.community_summary` unconditionally — callers
    decide whether it's actually due. A failed OpenAI call leaves the
    existing cached value in place rather than clearing it."""
    review_texts = list(
        Review.objects.filter(product=product)
        .exclude(review_text='')
        .order_by('-created_at')
        .values_list('review_text', flat=True)[:50]
    )
    try:
        text = openai_summarize_community_reviews(product.product_title, review_texts)
    except requests.RequestException:
        text = ''
    if text:
        summary.community_summary = text
        summary.community_review_count = Review.objects.filter(product=product).count()
        summary.community_generated_at = timezone.now()
        summary.save(update_fields=['community_summary', 'community_review_count', 'community_generated_at'])
    return summary


def _refresh_internet_ai_summary(summary, product):
    """Regenerates `summary.internet_summary` unconditionally — callers
    decide whether it's actually due. A failed OpenAI call leaves the
    existing cached value in place rather than clearing it."""
    try:
        fields = openai_web_review_summary(product.product_title)
    except requests.RequestException:
        fields = {}
    if fields:
        summary.internet_summary = fields
        summary.internet_generated_at = timezone.now()
        summary.save(update_fields=['internet_summary', 'internet_generated_at'])
    return summary


def _ai_summary_refresh_available(generated_at, ttl_days):
    """For the app's manual refresh button — a half that's never been
    generated isn't offered a "refresh" (there's nothing to refresh, and no
    date to show the button next to)."""
    return generated_at is not None and timezone.now() - generated_at > timedelta(days=ttl_days)


def _serialize_ai_summary(summary):
    config = AppConfig.load()
    return {
        'community_summary': summary.community_summary,
        'community_generated_at': summary.community_generated_at,
        # Independent of the review-count-triggered auto-refresh above,
        # since a quiet product (no new reviews) can still sit on a
        # months-old take forever otherwise.
        'community_refresh_available': _ai_summary_refresh_available(
            summary.community_generated_at, config.ai_summary_community_refresh_days
        ),
        'internet_summary': summary.internet_summary,
        'internet_generated_at': summary.internet_generated_at,
        'internet_refresh_available': _ai_summary_refresh_available(
            summary.internet_generated_at, config.ai_summary_internet_refresh_days
        ),
    }


def get_product_ai_summary(product):
    """The AI Summary tab's two halves, both shared across every viewer and
    cached on a single ProductAiSummary row:
    - community: an OpenAI summary of CircleFinds' own reviews for this
      product, auto-refreshed only when the review count has grown since
      the cached copy was generated.
    - internet: a structured OpenAI web-search summary of review sentiment
      out on the open web (see core.integrations.INTERNET_SUMMARY_FIELDS),
      generated once, the first time it's asked for, and never
      auto-refreshed after that — the web-search call is slow and costly,
      so only the manual refresh button (offered once it's older than
      AppConfig.ai_summary_internet_refresh_days) regenerates it.

    Each serialized half also carries a `*_refresh_available` flag the app
    uses to show a manual refresh button — see `force_refresh_product_ai_summary`
    for what tapping it does.

    A failed OpenAI call (bad key, rate limit, network) never breaks this —
    it just leaves that half showing whatever was cached before (possibly
    empty, if it's never succeeded yet), rather than erroring the page out.
    """
    summary, _created = ProductAiSummary.objects.get_or_create(product=product)

    current_review_count = Review.objects.filter(product=product).count()
    if current_review_count and summary.community_review_count != current_review_count:
        summary = _refresh_community_ai_summary(summary, product)

    if summary.internet_generated_at is None:
        summary = _refresh_internet_ai_summary(summary, product)

    return _serialize_ai_summary(summary)


def force_refresh_product_ai_summary(product, target):
    """Manual refresh — called when the user taps the refresh button on
    either AI Summary card. `target` is 'community' or 'internet';
    regenerates unconditionally, bypassing the normal staleness checks
    `get_product_ai_summary` uses for its silent auto-refresh."""
    summary, _created = ProductAiSummary.objects.get_or_create(product=product)
    if target == 'community':
        summary = _refresh_community_ai_summary(summary, product)
    elif target == 'internet':
        summary = _refresh_internet_ai_summary(summary, product)
    return _serialize_ai_summary(summary)


# --- Guest (logged-out) browsing -------------------------------------------
# Everything below backs the /public/ endpoints. Only reviews by public
# accounts are ever read here, so nothing a private account wrote — or who
# they are — can reach a logged-out viewer.

PUBLIC_PREVIEW_REVIEW_COUNT = 1


def get_public_reviews_queryset():
    """Public accounts' real reviews — a bare "I use this" mark (no
    rating) means nothing to a guest, who follows no one."""
    return Review.objects.filter(user__is_private=False, rating__isnull=False)


def get_public_product_rows(reviews_qs):
    """One row per product ({product_id, review_count, latest}), most
    reviewed first, then most recently reviewed."""
    return (
        reviews_qs.values('product_id')
        .annotate(review_count=Count('id', distinct=True), latest=Max('created_at'))
        .order_by('-review_count', '-latest')
    )


def get_public_search_queryset(q):
    base, title_match = _search_match(q)
    return base.filter(title_match, user__is_private=False, rating__isnull=False)


def get_public_product_preview_reviews(product):
    """(newest public-account reviews up to PUBLIC_PREVIEW_REVIEW_COUNT,
    total number of reviews on the product across all accounts — "I use
    this" marks left out of both)."""
    shown = list(
        get_public_reviews_queryset().filter(product=product)
        .select_related('user').order_by('-created_at')[:PUBLIC_PREVIEW_REVIEW_COUNT]
    )
    total = Review.objects.filter(product=product, rating__isnull=False).count()
    return shown, total


def get_cached_product_ai_summary(product):
    """The full AI summary as already stored, in `get_product_ai_summary`'s
    shape — but never generates or refreshes either half, so a logged-out
    viewer can't trigger an OpenAI call. No refresh buttons either."""
    summary = ProductAiSummary.objects.filter(product=product).first()
    if summary is None:
        # Unsaved: serializes as empty without creating a row.
        summary = ProductAiSummary(product=product)
    return {
        **_serialize_ai_summary(summary),
        'community_refresh_available': False,
        'internet_refresh_available': False,
    }
