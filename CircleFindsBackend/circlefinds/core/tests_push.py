import json
from datetime import datetime, timedelta, timezone as dt_timezone
from unittest.mock import patch

from django.contrib.auth import get_user_model
from django.test import TestCase

from .healper import (
    create_or_update_follow,
    mark_seek_asked,
    remove_follow,
    respond_to_follow_request,
    toggle_like,
    toggle_product_ask,
)
from .models import (
    AppConfig,
    DeviceToken,
    Notification,
    NotificationSettings,
    Product,
    PushLog,
    Review,
    SeekRequest,
    User,
)
from .push import deliver_due
from .views import ADMIN_CONSOLE_SECTIONS, AdminConsoleForm

# 10:00 UTC — the middle of the day, outside default quiet hours for UTC users.
NOON = datetime(2026, 12, 4, 10, 0, tzinfo=dt_timezone.utc)


class PushTestCase(TestCase):
    def setUp(self):
        self.sent = []

        def fake_send(tokens, title, body, data, collapse_key, errors=None):
            self.sent.append({'tokens': [t.token for t in tokens], 'title': title, 'body': body, 'data': data, 'collapse': collapse_key})
            return len(tokens)

        patcher = patch('core.push.send_to_devices', side_effect=fake_send)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.now = NOON
        clock = patch('django.utils.timezone.now', side_effect=lambda: self.now)
        clock.start()
        self.addCleanup(clock.stop)

    def create_user(self, name, first_name='', offset=0, device=True, **kwargs):
        user = User.objects.create(
            phone_number_hash=f'hash-{name}', user_id=f'uid-{name}', user_name=name,
            first_name=first_name, **kwargs,
        )
        NotificationSettings.objects.create(user=user, utc_offset_minutes=offset)
        if device:
            DeviceToken.objects.create(user=user, token=f'token-{name}', platform='ios')
        return user

    def call(self, user, method, path, data=None):
        user_info = {'user_id': user.user_id}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            fn = getattr(self.client, method)
            if data is not None:
                return fn(path, data=json.dumps(data), content_type='application/json', HTTP_AUTHORIZATION='Bearer t')
            return fn(path, HTTP_AUTHORIZATION='Bearer t')


class TierOneTests(PushTestCase):
    def test_friend_review_answers_ask_and_pushes_right_away(self):
        ravi = self.create_user('ravi', 'Ravi')
        asker = self.create_user('asker')
        create_or_update_follow(asker, ravi)
        product = Product.objects.create(product_title='Sony WH-1000XM5')
        toggle_product_ask(asker, product)

        self.call(ravi, 'post', '/api/reviews/', {'product_id': product.id, 'rating': 5})

        row = Notification.objects.get(recipient=asker, actor=ravi)
        self.assertEqual(row.type, 'ask_answered')
        self.assertEqual(row.push_state, 'pending')
        self.assertEqual(deliver_due(), 1)
        self.assertEqual(self.sent[0]['title'], 'Ravi reviewed your ask')
        self.assertEqual(self.sent[0]['body'], 'Sony WH-1000XM5')
        self.assertEqual(self.sent[0]['data']['screen'], 'product')
        self.assertEqual(self.sent[0]['data']['product_id'], str(product.id))

    def test_second_answer_merges_names(self):
        ravi = self.create_user('ravi', 'Ravi')
        anu = self.create_user('anu', 'Anu')
        asker = self.create_user('asker')
        create_or_update_follow(asker, ravi)
        create_or_update_follow(asker, anu)
        product = Product.objects.create(product_title='Mixer')
        toggle_product_ask(asker, product)

        self.call(ravi, 'post', '/api/reviews/', {'product_id': product.id, 'rating': 4})
        deliver_due()
        self.call(anu, 'post', '/api/reviews/', {'product_id': product.id, 'rating': 4})
        deliver_due()

        self.assertEqual(self.sent[-1]['title'], '2 people reviewed your ask')
        self.assertEqual(self.sent[-1]['body'], 'Ravi and Anu reviewed Mixer')
        self.assertEqual(self.sent[0]['collapse'], self.sent[1]['collapse'])

    def test_follower_without_ask_gets_in_app_only(self):
        ravi = self.create_user('ravi')
        follower = self.create_user('follower')
        create_or_update_follow(follower, ravi)
        product = Product.objects.create(product_title='Kettle')

        self.call(ravi, 'post', '/api/reviews/', {'product_id': product.id, 'rating': 4})

        row = Notification.objects.get(recipient=follower, type='review_added')
        self.assertEqual(row.push_state, 'none')

    def test_follow_request_push_and_withdraw_cancels(self):
        private = self.create_user('private', is_private=True)
        priya = self.create_user('priya', 'Priya')

        create_or_update_follow(priya, private)
        self.assertEqual(Notification.objects.get(recipient=private).type, 'follow_request')
        remove_follow(priya, private)

        self.assertFalse(Notification.objects.filter(recipient=private).exists())
        self.assertEqual(deliver_due(), 0)

    def test_accepting_request_notifies_requester(self):
        priya = self.create_user('priya', 'Priya', is_private=True)
        fan = self.create_user('fan')
        create_or_update_follow(fan, priya)
        deliver_due()

        respond_to_follow_request(priya, fan.id, accept=True)
        deliver_due()

        titles = [s['title'] for s in self.sent]
        bodies = [s['body'] for s in self.sent]
        self.assertIn('New follow request', titles)
        self.assertIn('fan wants to follow you. Tap to accept or decline.', bodies)
        self.assertIn('Priya accepted your request', titles)
        self.assertIsNotNone(Notification.objects.get(recipient=priya, type='follow_request').read_at)


class QuietHoursTests(PushTestCase):
    def test_held_until_morning_in_users_time_zone(self):
        # 10:00 UTC is 23:00 for a UTC+13 user.
        night_owl = self.create_user('owl', offset=13 * 60, is_private=True)
        fan = self.create_user('fan')
        create_or_update_follow(fan, night_owl)

        row = Notification.objects.get(recipient=night_owl)
        local_after = row.push_after + timedelta(hours=13)
        self.assertEqual((local_after.hour, local_after.date()), (8, (NOON + timedelta(hours=13, days=1)).date()))
        self.assertEqual(deliver_due(), 0)

        self.now = row.push_after
        self.assertEqual(deliver_due(), 1)


class LikeTests(PushTestCase):
    def setUp(self):
        super().setUp()
        self.author = self.create_user('author')
        self.product = Product.objects.create(product_title='Desk Lamp')
        self.review = Review.objects.create(user=self.author, product=self.product, rating=4)

    def test_first_like_now_later_likes_merge_at_window_end(self):
        a, b, c = (self.create_user(n, n.title()) for n in ('ann', 'bob', 'cal'))
        toggle_like(a, self.review)
        self.assertEqual(deliver_due(), 1)
        self.assertEqual(self.sent[0]['title'], 'Ann liked your review')
        self.assertEqual(self.sent[0]['body'], 'Your review of Desk Lamp')

        self.now = NOON + timedelta(hours=1)
        toggle_like(b, self.review)
        toggle_like(c, self.review)
        self.assertEqual(deliver_due(), 0)

        self.now = NOON + timedelta(hours=6)
        self.assertEqual(deliver_due(), 1)
        self.assertEqual(self.sent[1]['title'], 'Bob and Cal liked your review')

    def test_unlike_before_push_cancels(self):
        fan = self.create_user('fan')
        toggle_like(fan, self.review)
        toggle_like(fan, self.review)
        self.assertEqual(deliver_due(), 0)
        self.assertFalse(Notification.objects.filter(recipient=self.author).exists())

    def test_own_like_never_notifies(self):
        toggle_like(self.author, self.review)
        self.assertFalse(Notification.objects.exists())

    def test_daily_like_cap(self):
        for i in range(4):
            review = Review.objects.create(
                user=self.author, product=Product.objects.create(product_title=f'P{i}'), rating=3,
            )
            toggle_like(self.create_user(f'fan{i}'), review)
        deliver_due()
        self.assertEqual(PushLog.objects.filter(user=self.author, kind='likes').count(), 3)


class NewFollowersTests(PushTestCase):
    def test_evening_followers_batch_opens_followers_list(self):
        me = self.create_user('me')
        for name in ('ann', 'bob', 'cal'):
            create_or_update_follow(self.create_user(name, name.title()), me)

        self.now = NOON.replace(hour=19)
        self.assertEqual(deliver_due(user_ids=[me.id]), 1)
        self.assertEqual(self.sent[0]['title'], '3 new followers')
        self.assertEqual(self.sent[0]['body'], 'Ann and 2 others started following you.')
        self.assertEqual(self.sent[0]['data']['screen'], 'followers')
        self.assertEqual(self.sent[0]['data']['user_id'], str(me.id))


class TierThreeTests(PushTestCase):
    def ask(self, user, text):
        seek = SeekRequest.objects.create(user=user, query_text=text, normalized_query=text.lower())
        mark_seek_asked(seek)
        return seek

    def test_friends_asks_go_out_as_one_evening_digest(self):
        me = self.create_user('me')
        ravi, anu = self.create_user('ravi', 'Ravi'), self.create_user('anu', 'Anu')
        create_or_update_follow(me, ravi)
        create_or_update_follow(me, anu)
        self.ask(ravi, 'headphones')
        self.ask(anu, 'a mixer')
        self.ask(anu, 'running shoes')

        self.assertEqual(deliver_due(user_ids=[me.id]), 0)
        self.now = NOON.replace(hour=19)
        self.assertEqual(deliver_due(user_ids=[me.id]), 1)
        self.assertEqual(self.sent[0]['title'], '2 friends are asking for reviews')
        self.assertEqual(self.sent[0]['body'], 'headphones, a mixer and running shoes')
        self.assertEqual(self.sent[0]['data']['screen'], 'asks')

    def test_digest_skips_asks_already_seen_in_app(self):
        me = self.create_user('me')
        ravi = self.create_user('ravi')
        create_or_update_follow(me, ravi)
        self.ask(ravi, 'headphones')
        self.call(me, 'post', '/api/notifications/mark-read/')

        self.now = NOON.replace(hour=19)
        self.assertEqual(deliver_due(user_ids=[me.id]), 0)

    def test_friend_asks_about_something_you_reviewed(self):
        me = self.create_user('me')
        ravi = self.create_user('ravi', 'Ravi')
        create_or_update_follow(me, ravi)
        product = Product.objects.create(product_title='Air Fryer')
        Review.objects.create(user=me, product=product, rating=5)

        toggle_product_ask(ravi, product)

        self.assertEqual(deliver_due(user_ids=[me.id]), 1)
        self.assertEqual(self.sent[0]['title'], 'Ravi needs your review')
        self.assertEqual(self.sent[0]['body'], "They're asking about Air Fryer. You've reviewed it, so tap to help.")

    def test_second_can_help_same_day_falls_back_to_digest(self):
        me = self.create_user('me')
        ravi, anu = self.create_user('ravi'), self.create_user('anu')
        create_or_update_follow(me, ravi)
        create_or_update_follow(me, anu)
        p1, p2 = Product.objects.create(product_title='A'), Product.objects.create(product_title='B')
        Review.objects.create(user=me, product=p1, rating=5)
        Review.objects.create(user=me, product=p2, rating=5)

        toggle_product_ask(ravi, p1)
        deliver_due(user_ids=[me.id])
        toggle_product_ask(anu, p2)
        deliver_due(user_ids=[me.id])

        self.assertEqual(PushLog.objects.filter(user=me, kind='can_help').count(), 1)
        self.assertEqual(Notification.objects.get(actor=anu, recipient=me).push_group, 'digest')

    def test_digest_drops_to_weekly_after_unopened_streak(self):
        me = self.create_user('me')
        ravi = self.create_user('ravi')
        create_or_update_follow(me, ravi)
        prefs = me.notification_settings
        prefs.digest_skip_streak = 3
        prefs.last_digest_at = NOON - timedelta(days=1)
        prefs.save()

        self.ask(ravi, 'tent')
        self.now = NOON.replace(hour=19)
        self.assertEqual(deliver_due(user_ids=[me.id]), 0)
        row = Notification.objects.get(recipient=me)
        self.assertGreaterEqual(row.push_after, prefs.last_digest_at + timedelta(days=7))

    def test_opening_a_digest_resets_streak(self):
        me = self.create_user('me')
        NotificationSettings.objects.filter(user=me).update(digest_skip_streak=5)
        log = PushLog.objects.create(user=me, kind='digest', tier=3)

        self.call(me, 'post', '/api/notifications/push-opened/', {'log_id': log.id})

        self.assertEqual(NotificationSettings.objects.get(user=me).digest_skip_streak, 0)


class SwitchAndCapTests(PushTestCase):
    def test_admin_pause_skips_push_but_keeps_in_app_row(self):
        AppConfig.objects.update_or_create(pk=1, defaults={'push_enabled': False})
        private = self.create_user('private', is_private=True)
        create_or_update_follow(self.create_user('fan'), private)

        row = Notification.objects.get(recipient=private)
        self.assertEqual((row.push_state, row.push_skip_reason), ('skipped', 'paused'))

    def test_pause_after_queueing_still_stops_delivery(self):
        private = self.create_user('private', is_private=True)
        create_or_update_follow(self.create_user('fan'), private)
        AppConfig.objects.update_or_create(pk=1, defaults={'push_tier1_enabled': False})

        self.assertEqual(deliver_due(), 0)
        self.assertEqual(Notification.objects.get(recipient=private).push_skip_reason, 'paused')

    def test_user_switch_off(self):
        private = self.create_user('private', is_private=True)
        self.call(private, 'put', '/api/notifications/settings/', {'answers_and_requests': False})
        create_or_update_follow(self.create_user('fan'), private)
        self.assertEqual(Notification.objects.get(recipient=private).push_skip_reason, 'user_off')

    def test_tier_two_and_three_daily_cap(self):
        me = self.create_user('me')
        for i in range(4):
            PushLog.objects.create(user=me, kind='likes', tier=2)
        review = Review.objects.create(user=me, product=Product.objects.create(product_title='X'), rating=4)
        toggle_like(self.create_user('fan'), review)
        self.assertEqual(deliver_due(), 0)
        self.assertEqual(Notification.objects.get(recipient=me).push_skip_reason, 'daily_cap')

    def test_no_device_means_no_push(self):
        private = self.create_user('private', is_private=True, device=False)
        create_or_update_follow(self.create_user('fan'), private)
        self.assertEqual(deliver_due(), 0)
        self.assertEqual(Notification.objects.get(recipient=private).push_skip_reason, 'no_device')


class EndpointTests(PushTestCase):
    def test_register_device_moves_token_and_stores_offset(self):
        a = self.create_user('a', device=False)
        b = self.create_user('b', device=False)
        self.call(a, 'post', '/api/devices/', {'token': 'tok', 'platform': 'android', 'utc_offset_minutes': 330})
        self.call(b, 'post', '/api/devices/', {'token': 'tok', 'platform': 'android', 'utc_offset_minutes': 330})

        self.assertEqual(DeviceToken.objects.get(token='tok').user, b)
        self.assertEqual(NotificationSettings.objects.get(user=b).utc_offset_minutes, 330)

        self.call(b, 'delete', '/api/devices/', {'token': 'tok'})
        self.assertFalse(DeviceToken.objects.exists())

    def test_settings_default_on(self):
        me = self.create_user('me')
        body = self.call(me, 'get', '/api/notifications/settings/').json()
        self.assertEqual(body, {'answers_and_requests': True, 'likes_and_followers': True, 'friends_asks': True})

    def test_old_app_builds_only_see_legacy_types(self):
        me = self.create_user('me')
        create_or_update_follow(self.create_user('fan'), me)  # new_follower

        self.assertEqual(self.call(me, 'get', '/api/notifications/').json()['notifications'], [])
        self.assertEqual(len(self.call(me, 'get', '/api/notifications/?v=2').json()['notifications']), 1)
        self.assertEqual(self.call(me, 'get', '/api/notifications/unread-count/?v=2').json()['count'], 1)

    def test_old_app_builds_see_ask_answered_as_review_added(self):
        me, friend = self.create_user('me'), self.create_user('friend')
        review = Review.objects.create(user=friend, product=Product.objects.create(product_title='Fan'), rating=5)
        Notification.objects.create(recipient=me, actor=friend, type='ask_answered', review=review)

        [old] = self.call(me, 'get', '/api/notifications/').json()['notifications']
        self.assertEqual((old['type'], old['product_title']), ('review_added', 'Fan'))
        [new] = self.call(me, 'get', '/api/notifications/?v=2').json()['notifications']
        self.assertEqual(new['type'], 'ask_answered')
        self.assertEqual(self.call(me, 'get', '/api/notifications/unread-count/').json()['count'], 1)


class AdminConsoleTests(TestCase):
    def test_every_setting_is_on_the_page(self):
        listed = {name for _, _, names in ADMIN_CONSOLE_SECTIONS for name in names}
        self.assertEqual(listed, set(AdminConsoleForm().fields))

    def test_staff_can_pause_pushes(self):
        staff = get_user_model().objects.create_user('admin', password='pw', is_staff=True)
        self.client.force_login(staff)
        page = self.client.get('/admin/console/')
        self.assertEqual(page.status_code, 200)

        data = {name: field.initial if field.initial is not None else '' for name, field in AdminConsoleForm().fields.items()}
        data = {k: v for k, v in data.items() if v is not False}
        data.pop('push_enabled', None)
        response = self.client.post('/admin/console/', data)

        self.assertEqual(response.status_code, 302)
        self.assertFalse(AppConfig.load().push_enabled)

    def test_requires_staff_login(self):
        self.assertEqual(self.client.get('/admin/console/').status_code, 302)

    def test_test_push_says_why_it_was_not_sent(self):
        staff = get_user_model().objects.create_user('admin', password='pw', is_staff=True)
        self.client.force_login(staff)
        me = User.objects.create(user_id='u-me', user_name='me', phone_number_hash='h-me')

        page = self.client.post('/admin/console/', {'action': 'test_push', 'user_name': 'me'})
        self.assertContains(page, 'Not sent to me: no device registered for pushes.')

        DeviceToken.objects.create(user=me, token='tok', platform='ios')

        def refuse(tokens, title, body, data, collapse_key, errors=None):
            errors.append('ThirdPartyAuthError: Auth error from APNS or Web Push Service')
            return 0

        with patch('core.push.send_to_devices', side_effect=refuse):
            page = self.client.post('/admin/console/', {'action': 'test_push', 'user_name': 'me'})
        self.assertContains(page, 'Firebase refused it — ThirdPartyAuthError: Auth error from APNS')
        self.assertFalse(PushLog.objects.exists())
