import json
from datetime import timedelta
from unittest.mock import MagicMock, patch

import requests
from django.core.cache import cache
from django.test import TestCase, override_settings
from django.utils import timezone

from . import integrations
from .healper import (
    block_user,
    can_user_view_review,
    can_user_view_profile_content,
    create_or_update_follow,
    get_common_seek_pool,
    get_contact_matched_users,
    get_feed_queryset,
    get_grouped_seeks_for_followers,
    force_refresh_product_ai_summary,
    get_product_ai_summary,
    get_product_suggestions,
    get_searchable_reviews_queryset,
    get_suggested_users,
    hash_value,
    log_or_touch_seek,
    mark_seek_asked,
    remove_follow,
    resolve_seeks_for_review,
    respond_to_follow_request,
    sync_contact_hashes,
    toggle_like,
    unblock_user,
)
from .models import (
    AppConfig,
    Block,
    ContactHash,
    ContactSubmission,
    Feedback,
    Follow,
    Like,
    Notification,
    Product,
    ProductAiSummary,
    Report,
    Review,
    SearchKeyword,
    SeekRequest,
    User,
)
from .views import _seek_dict, my_seeks_view, seek_detail_view


class FollowGraphTests(TestCase):
    def create_user(self, suffix, is_private=False, first_name=''):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
            first_name=first_name or f'User{suffix}',
            is_private=is_private,
        )

    def test_follow_public_account_is_accepted_immediately(self):
        follower = self.create_user('follower')
        public_user = self.create_user('public', is_private=False)

        follow, created = create_or_update_follow(follower, public_user)

        self.assertTrue(created)
        self.assertEqual(follow.status, 'accepted')

    def test_follow_private_account_is_pending_until_accepted(self):
        follower = self.create_user('follower2')
        private_user = self.create_user('private', is_private=True)

        follow, _ = create_or_update_follow(follower, private_user)
        self.assertEqual(follow.status, 'pending')
        self.assertFalse(can_user_view_profile_content(follower, private_user))

        accepted = respond_to_follow_request(private_user, follower.id, accept=True)
        self.assertEqual(accepted.status, 'accepted')
        self.assertTrue(can_user_view_profile_content(follower, private_user))

    def test_rejecting_follow_request_deletes_it(self):
        follower = self.create_user('follower3')
        private_user = self.create_user('private2', is_private=True)

        create_or_update_follow(follower, private_user)
        result = respond_to_follow_request(private_user, follower.id, accept=False)

        self.assertIsNone(result)
        self.assertFalse(Follow.objects.filter(follower=follower, followee=private_user).exists())

    def test_unfollow_removes_edge(self):
        follower = self.create_user('follower4')
        followee = self.create_user('followee4')

        create_or_update_follow(follower, followee)
        remove_follow(follower, followee)

        self.assertFalse(Follow.objects.filter(follower=follower, followee=followee).exists())

    def create_review(self, user, title, rating=4):
        product = Product.objects.create(product_title=title)
        return Review.objects.create(user=user, product=product, rating=rating)

    def test_public_account_content_visible_without_following(self):
        viewer = self.create_user('viewer')
        public_owner = self.create_user('public-owner', is_private=False)
        review = self.create_review(public_owner, 'Public product')

        self.assertTrue(can_user_view_review(viewer, review))

    def test_feed_only_includes_followed_accounts_and_self(self):
        viewer = self.create_user('feed-viewer')
        followed = self.create_user('followed')
        not_followed = self.create_user('not-followed')

        create_or_update_follow(viewer, followed)

        own_review = self.create_review(viewer, 'Mine')
        followed_review = self.create_review(followed, 'Theirs')
        self.create_review(not_followed, 'Stranger')

        feed_ids = set(get_feed_queryset(viewer).values_list('id', flat=True))
        self.assertSetEqual(feed_ids, {own_review.id, followed_review.id})

    def test_search_excludes_private_accounts_you_dont_follow(self):
        viewer = self.create_user('search-viewer')
        public_owner = self.create_user('search-public', is_private=False)
        private_owner = self.create_user('search-private', is_private=True)

        public_review = self.create_review(public_owner, 'Findable')
        self.create_review(private_owner, 'Hidden')

        visible_ids = set(get_searchable_reviews_queryset(viewer).values_list('id', flat=True))
        self.assertSetEqual(visible_ids, {public_review.id})

    def test_suggestions_prioritize_mutual_connections(self):
        viewer = self.create_user('suggest-viewer')
        friend = self.create_user('suggest-friend')
        mutual_a = self.create_user('suggest-mutual-a')
        mutual_b = self.create_user('suggest-mutual-b')
        stranger = self.create_user('suggest-stranger')

        create_or_update_follow(viewer, friend)
        # Both mutual_a and mutual_b are followed by `friend`; mutual_a is
        # also followed by a second person the viewer follows indirectly
        # via `friend`, so mutual_a should rank ahead of a plain stranger.
        create_or_update_follow(friend, mutual_a)
        create_or_update_follow(friend, mutual_b)

        suggestion_ids = [u.id for u in get_suggested_users(viewer, limit=10)]

        self.assertIn(mutual_a.id, suggestion_ids)
        self.assertIn(mutual_b.id, suggestion_ids)
        self.assertNotIn(friend.id, suggestion_ids)  # already followed
        self.assertNotIn(viewer.id, suggestion_ids)
        # Mutual connections should be ranked ahead of the unrelated stranger.
        self.assertLess(suggestion_ids.index(mutual_a.id), suggestion_ids.index(stranger.id))


class FollowRequestsViewTests(TestCase):
    def create_user(self, suffix, is_private=False):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
            is_private=is_private,
        )

    def call_authenticated(self, user, method, path):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return getattr(self.client, method)(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_only_includes_pending_requests(self):
        # Home's "N requests waiting for your approval" banner just counts
        # this list's length — an already-accepted request must not appear
        # here, or that count/banner would be wrong.
        me = self.create_user('freq-me', is_private=True)
        pending_follower = self.create_user('freq-pending')
        accepted_follower = self.create_user('freq-accepted')

        create_or_update_follow(pending_follower, me)
        create_or_update_follow(accepted_follower, me)
        respond_to_follow_request(me, accepted_follower.id, accept=True)

        response = self.call_authenticated(me, 'get', '/api/follow-requests/')

        self.assertEqual(response.status_code, 200)
        ids = [r['user']['id'] for r in response.json()['requests']]
        self.assertEqual(ids, [pending_follower.id])

    def test_public_user_dict_reports_follows_me(self):
        me = self.create_user('freq-back-me', is_private=True)
        follows_me = self.create_user('freq-follows-me')
        stranger = self.create_user('freq-stranger')

        create_or_update_follow(follows_me, me)
        respond_to_follow_request(me, follows_me.id, accept=True)

        response = self.call_authenticated(me, 'get', f'/api/users/{follows_me.id}/')
        self.assertTrue(response.json()['follows_me'])

        response = self.call_authenticated(me, 'get', f'/api/users/{stranger.id}/')
        self.assertFalse(response.json()['follows_me'])


class SeekRequestTests(TestCase):
    def create_user(self, suffix, is_private=False, first_name=''):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
            first_name=first_name or f'User{suffix}',
            is_private=is_private,
        )

    def create_review(self, user, title, rating=4):
        product = Product.objects.create(product_title=title)
        return Review.objects.create(user=user, product=product, rating=rating)

    def call_authenticated(self, user, method, path, data=None):
        from unittest.mock import patch
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            client_method = getattr(self.client, method)
            if data is not None:
                return client_method(path, data=json.dumps(data), content_type='application/json', HTTP_AUTHORIZATION='Bearer faketoken')
            return client_method(path, HTTP_AUTHORIZATION='Bearer faketoken')

    # ---------- log_or_touch_seek dedupe/cooldown ----------

    def test_log_or_touch_seek_dedupes_within_cooldown(self):
        user = self.create_user('seeker1')

        first = log_or_touch_seek(user, 'Wireless Earphones', has_local_results=False)
        second = log_or_touch_seek(user, 'wireless earphones  ', has_local_results=False)

        self.assertEqual(first.id, second.id)
        self.assertEqual(SeekRequest.objects.filter(user=user, normalized_query='wireless earphones').count(), 1)

    def test_log_or_touch_seek_upgrades_has_local_results(self):
        user = self.create_user('seeker2')

        seek = log_or_touch_seek(user, 'waffle maker', has_local_results=False)
        self.assertFalse(seek.has_local_results)

        touched = log_or_touch_seek(user, 'waffle maker', has_local_results=True)
        touched.refresh_from_db()

        self.assertEqual(seek.id, touched.id)
        self.assertTrue(touched.has_local_results)

    def test_log_or_touch_seek_creates_new_row_outside_cooldown(self):
        from datetime import timedelta
        from django.utils import timezone

        user = self.create_user('seeker3')
        old = log_or_touch_seek(user, 'desk lamp', has_local_results=False)
        SeekRequest.objects.filter(id=old.id).update(
            created_at=timezone.now() - timedelta(days=15)
        )

        fresh = log_or_touch_seek(user, 'desk lamp', has_local_results=False, cooldown_days=14)

        self.assertNotEqual(old.id, fresh.id)

    # ---------- resolve_seeks_for_review ----------

    def test_resolve_seeks_for_review_needs_two_friend_reviews(self):
        seeker = self.create_user('resolver-seeker')
        friend1 = self.create_user('resolver-friend1')
        friend2 = self.create_user('resolver-friend2')
        Follow.objects.create(follower=seeker, followee=friend1, status='accepted')
        Follow.objects.create(follower=seeker, followee=friend2, status='accepted')

        seek = log_or_touch_seek(seeker, 'espresso machine', has_local_results=False)
        first = self.create_review(friend1, 'espresso machine', rating=5)
        resolve_seeks_for_review(first)
        seek.refresh_from_db()
        self.assertEqual(seek.status, 'open')

        second = Review.objects.create(user=friend2, product=first.product, rating=4)
        resolve_seeks_for_review(second)
        seek.refresh_from_db()

        self.assertEqual(seek.status, 'resolved')
        self.assertEqual(seek.resolved_by_review_id, second.id)
        self.assertIsNotNone(seek.resolved_at)

    def test_resolve_seeks_for_review_ignores_reviews_outside_friend_circle(self):
        seeker = self.create_user('resolver-seeker3')
        friend = self.create_user('resolver-friend3')
        stranger = self.create_user('resolver-stranger')
        pending = self.create_user('resolver-pending')
        Follow.objects.create(follower=seeker, followee=friend, status='accepted')
        Follow.objects.create(follower=seeker, followee=pending, status='pending')
        # Someone who follows the seeker, but whom the seeker doesn't follow.
        Follow.objects.create(follower=stranger, followee=seeker, status='accepted')

        seek = log_or_touch_seek(seeker, 'espresso machine', has_local_results=False)
        review = self.create_review(friend, 'espresso machine', rating=5)
        for other in (stranger, pending):
            Review.objects.create(user=other, product=review.product, rating=4)
        resolve_seeks_for_review(review)
        seek.refresh_from_db()

        self.assertEqual(seek.status, 'open')

    def test_resolve_seeks_for_review_ignores_i_use_this_marks(self):
        seeker = self.create_user('resolver-seeker5')
        friend1 = self.create_user('resolver-friend5')
        friend2 = self.create_user('resolver-friend6')
        Follow.objects.create(follower=seeker, followee=friend1, status='accepted')
        Follow.objects.create(follower=seeker, followee=friend2, status='accepted')

        seek = log_or_touch_seek(seeker, 'espresso machine', has_local_results=False)
        review = self.create_review(friend1, 'espresso machine', rating=5)
        Review.objects.create(user=friend2, product=review.product, rating=None)
        resolve_seeks_for_review(review)
        seek.refresh_from_db()

        self.assertEqual(seek.status, 'open')

    def test_toggle_product_use_marks_and_unmarks(self):
        user = self.create_user('user-mark')
        product = Product.objects.create(product_title='kettle')

        response = self.call_authenticated(user, 'post', f'/api/products/{product.id}/use/')
        self.assertEqual(response.json(), {'uses': True})
        mark = Review.objects.get(user=user, product=product)
        self.assertIsNone(mark.rating)
        product.refresh_from_db()
        self.assertEqual(product.review_count, 0)

        response = self.call_authenticated(user, 'post', f'/api/products/{product.id}/use/')
        self.assertEqual(response.json(), {'uses': False})
        self.assertFalse(Review.objects.filter(user=user, product=product).exists())

    def test_update_product_details_changes_title(self):
        user = self.create_user('details-editor')
        product = Product.objects.create(product_title='Wrong name')

        response = self.call_authenticated_multipart(user, f'/api/products/{product.id}/details/', {'title': 'Right name'})

        self.assertEqual(response.status_code, 200)
        product.refresh_from_db()
        self.assertEqual(product.product_title, 'Right name')

    def test_update_product_details_refused_once_others_reviewed(self):
        user = self.create_user('details-editor2')
        other = self.create_user('details-other')
        review = self.create_review(other, 'Shared name', rating=4)

        response = self.call_authenticated_multipart(user, f'/api/products/{review.product_id}/details/', {'title': 'Mine'})

        self.assertEqual(response.status_code, 403)
        review.product.refresh_from_db()
        self.assertEqual(review.product.product_title, 'Shared name')

    def test_resolve_product_reports_whether_it_was_created(self):
        user = self.create_user('resolver-created')
        payload = {'source': 'other', 'title': 'Desk lamp', 'link': 'https://example.com/lamp'}

        first = self.call_authenticated(user, 'post', '/api/products/resolve/', payload).json()
        second = self.call_authenticated(user, 'post', '/api/products/resolve/', payload).json()

        self.assertTrue(first['created'])
        self.assertFalse(second['created'])
        self.assertEqual(first['product_id'], second['product_id'])

    def call_authenticated_multipart(self, user, path, data):
        from unittest.mock import patch
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return self.client.post(path, data=data, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_toggle_product_use_leaves_a_real_review_alone(self):
        user = self.create_user('user-mark2')
        review = self.create_review(user, 'kettle', rating=4)

        response = self.call_authenticated(user, 'post', f'/api/products/{review.product_id}/use/')

        self.assertEqual(response.json(), {'uses': True})
        review.refresh_from_db()
        self.assertEqual(review.rating, 4)

    def test_resolve_seeks_for_review_closes_when_seeker_reviews_it(self):
        seeker = self.create_user('resolver-seeker4')

        seek = log_or_touch_seek(seeker, 'espresso machine', has_local_results=False)
        review = self.create_review(seeker, 'espresso machine', rating=5)
        resolve_seeks_for_review(review)
        seek.refresh_from_db()

        self.assertEqual(seek.status, 'resolved')

    def test_resolve_seeks_for_review_ignores_non_matching_seek(self):
        seeker = self.create_user('resolver-seeker2')
        reviewer = self.create_user('resolver-reviewer2')

        seek = log_or_touch_seek(seeker, 'unrelated gadget', has_local_results=False)
        review = self.create_review(reviewer, 'espresso machine', rating=5)

        resolve_seeks_for_review(review)
        seek.refresh_from_db()

        self.assertEqual(seek.status, 'open')

    # ---------- _seek_dict identity stripping ----------

    def test_seek_dict_strips_identity_when_not_asked(self):
        seeker = self.create_user('privacy-seeker', first_name='Priya')
        seek = SeekRequest.objects.create(
            user=seeker, query_text='wireless earphones',
            normalized_query='wireless earphones', has_local_results=False,
        )

        payload = _seek_dict(seek)

        self.assertFalse(payload['attributed'])
        self.assertIsNone(payload['seeker_user_id'])
        self.assertIsNone(payload['seeker_user_name'])
        self.assertIsNone(payload['seeker_display_name'])
        self.assertIsNone(payload['seeker_profile_photo'])
        self.assertEqual(payload['query_text'], 'wireless earphones')

    def test_seek_dict_includes_identity_when_asked(self):
        seeker = self.create_user('asked-seeker', first_name='Priya')
        seek = SeekRequest.objects.create(
            user=seeker, query_text='wireless earphones',
            normalized_query='wireless earphones', has_local_results=False,
            asked_publicly=True,
        )

        payload = _seek_dict(seek)

        self.assertTrue(payload['attributed'])
        self.assertEqual(payload['seeker_user_id'], seeker.id)
        self.assertEqual(payload['seeker_user_name'], seeker.user_name)

    # ---------- search_products view: 3-section response ----------

    def test_search_returns_following_and_public_sections(self):
        from unittest.mock import patch

        viewer = self.create_user('search-viewer2')
        followed = self.create_user('search-followed')
        public_owner = self.create_user('search-public2', is_private=False)
        private_owner = self.create_user('search-private2', is_private=True)

        create_or_update_follow(viewer, followed)

        self.create_review(followed, 'Wireless Earphones Pro')
        self.create_review(public_owner, 'Wireless Earphones Basic')
        # Private accounts now count toward the community bucket too —
        # anonymized (a count, not their identity).
        self.create_review(private_owner, 'Wireless Earphones Hidden')

        with patch('core.views.amazon_search_products', return_value=[{'asin': 'B0Z', 'title': 'Wireless Earphones X', 'image': ''}]):
            response = self.call_authenticated(viewer, 'get', '/api/search/?q=wireless+earphones')
        self.assertEqual(response.status_code, 200)
        body = response.json()

        self.assertTrue(body['has_local_results'])
        # A seek is still logged even with local results, so the app can
        # offer an "ask your friends for more" action here too.
        self.assertIsNotNone(body['seek_id'])
        # Amazon fallback results are now always shown alongside local
        # results too, not just when there are none.
        self.assertEqual(body['amazon_fallback'], [{'asin': 'B0Z', 'title': 'Wireless Earphones X', 'image': ''}])
        self.assertEqual(len(body['following']), 1)
        # Two distinct products in the community bucket (public_owner's and
        # private_owner's) — each with review_count 1, no owner identity.
        self.assertEqual(len(body['public']), 2)
        for row in body['public']:
            self.assertEqual(row['review_count'], 1)
            self.assertNotIn('owner_id', row)
            self.assertNotIn('owner_name', row)

        seek = SeekRequest.objects.get(id=body['seek_id'])
        self.assertEqual(seek.user_id, viewer.id)
        self.assertTrue(seek.has_local_results)

    def test_search_community_section_collapses_reviewers_of_same_product(self):
        viewer = self.create_user('search-viewer-collapse')
        public_owner = self.create_user('search-collapse-public', is_private=False)
        private_owner = self.create_user('search-collapse-private', is_private=True)

        product = Product.objects.create(product_title='Standing Desk Pro')
        Review.objects.create(user=public_owner, product=product, rating=4)
        Review.objects.create(user=private_owner, product=product, rating=5)

        response = self.call_authenticated(viewer, 'get', '/api/search/?q=standing+desk')
        body = response.json()

        self.assertEqual(len(body['public']), 1)
        self.assertEqual(body['public'][0]['product_id'], product.id)
        self.assertEqual(body['public'][0]['review_count'], 2)

    def test_search_query_ignores_whitespace_differences(self):
        viewer = self.create_user('search-viewer-nospace')
        self.create_review(viewer, 'Air Fryer Deluxe')

        response = self.call_authenticated(viewer, 'get', '/api/search/?q=airfryer')
        self.assertEqual(response.status_code, 200)
        body = response.json()

        self.assertTrue(body['has_local_results'])
        self.assertEqual(len(body['following']), 1)

    def test_search_with_no_local_results_creates_seek_and_amazon_fallback(self):
        from unittest.mock import patch

        viewer = self.create_user('search-viewer3')

        with patch('core.views.amazon_search_products', return_value=[{'asin': 'B0X', 'title': 'Waffle Maker', 'image': ''}]):
            response = self.call_authenticated(viewer, 'get', '/api/search/?q=waffle+maker')

        self.assertEqual(response.status_code, 200)
        body = response.json()

        self.assertFalse(body['has_local_results'])
        self.assertEqual(body['following'], [])
        self.assertEqual(body['public'], [])
        self.assertIsNotNone(body['seek_id'])
        self.assertEqual(body['amazon_fallback'], [{'asin': 'B0X', 'title': 'Waffle Maker', 'image': ''}])

        seek = SeekRequest.objects.get(id=body['seek_id'])
        self.assertEqual(seek.user_id, viewer.id)
        self.assertEqual(seek.normalized_query, 'waffle maker')
        self.assertFalse(seek.has_local_results)

    # ---------- seeks/following/ endpoint identity stripping over the wire ----------

    def test_following_seeks_endpoint_only_returns_asked_seeks(self):
        viewer = self.create_user('feed-viewer2')
        followed = self.create_user('feed-followed2', first_name='Priya')
        create_or_update_follow(viewer, followed)

        SeekRequest.objects.create(
            user=followed, query_text='ergonomic chair',
            normalized_query='ergonomic chair', has_local_results=False,
            search_count=2,
        )
        SeekRequest.objects.create(
            user=followed, query_text='standing desk',
            normalized_query='standing desk', has_local_results=False,
            asked_publicly=True,
        )

        response = self.call_authenticated(viewer, 'get', '/api/seeks/following/')
        self.assertEqual(response.status_code, 200)
        seeks = response.json()['seeks']

        # The repeatedly-searched but never-asked seek stays hidden entirely.
        self.assertEqual([s['query_text'] for s in seeks], ['standing desk'])
        self.assertTrue(seeks[0]['attributed'])
        self.assertEqual(seeks[0]['seeker_user_id'], followed.id)

    def test_ask_seek_view_sets_asked_publicly(self):
        user = self.create_user('ask-user')
        seek = SeekRequest.objects.create(
            user=user, query_text='desk lamp', normalized_query='desk lamp', has_local_results=False,
        )

        response = self.call_authenticated(user, 'post', f'/api/seeks/{seek.id}/ask/', data={})
        self.assertEqual(response.status_code, 200)

        seek.refresh_from_db()
        self.assertTrue(seek.asked_publicly)
        self.assertIsNotNone(seek.asked_at)

    def test_seek_detail_view_dismisses_seek(self):
        user = self.create_user('dismiss-user')
        seek = SeekRequest.objects.create(
            user=user, query_text='desk lamp', normalized_query='desk lamp', has_local_results=False,
        )

        response = self.call_authenticated(user, 'delete', f'/api/seeks/{seek.id}/')
        self.assertEqual(response.status_code, 200)

        seek.refresh_from_db()
        self.assertEqual(seek.status, 'dismissed')

    def test_seek_detail_view_rewords_seek(self):
        user = self.create_user('reword-user')
        product = Product.objects.create(product_title='Desk Lamp')
        seek = SeekRequest.objects.create(
            user=user, query_text='Desk Lamp', normalized_query='desk lamp', matched_product=product,
        )

        # Same text, different case: still about the product.
        response = self.call_authenticated(user, 'patch', f'/api/seeks/{seek.id}/', data={'query_text': 'desk lamp'})
        self.assertEqual(response.status_code, 200)
        seek.refresh_from_db()
        self.assertEqual((seek.query_text, seek.matched_product_id), ('desk lamp', product.id))

        response = self.call_authenticated(user, 'patch', f'/api/seeks/{seek.id}/', data={'query_text': ' Floor lamp '})
        self.assertEqual(response.json()['seek']['query_text'], 'Floor lamp')
        seek.refresh_from_db()
        self.assertEqual((seek.normalized_query, seek.matched_product_id), ('floor lamp', None))

    def test_seek_detail_view_reword_rejects_blank_duplicate_and_others_seeks(self):
        user, other = self.create_user('reword-a'), self.create_user('reword-b')
        seek = SeekRequest.objects.create(user=user, query_text='kettle', normalized_query='kettle')
        SeekRequest.objects.create(user=user, query_text='Toaster', normalized_query='toaster')

        path = f'/api/seeks/{seek.id}/'
        self.assertEqual(self.call_authenticated(user, 'patch', path, data={'query_text': '  '}).status_code, 400)
        self.assertEqual(self.call_authenticated(user, 'patch', path, data={'query_text': 'TOASTER'}).status_code, 409)
        self.assertEqual(self.call_authenticated(other, 'patch', path, data={'query_text': 'mine'}).status_code, 404)
        seek.refresh_from_db()
        self.assertEqual(seek.query_text, 'kettle')

    # ---------- get_grouped_seeks_for_followers per-user cap ----------

    def test_grouped_seeks_for_followers_caps_at_four_per_same_user(self):
        from django.utils import timezone
        from datetime import timedelta

        viewer = self.create_user('cap-viewer')
        followed = self.create_user('cap-followed')
        create_or_update_follow(viewer, followed)

        seeks = [
            SeekRequest.objects.create(
                user=followed, query_text=f'item {i}', normalized_query=f'item {i}',
                has_local_results=False, asked_publicly=True,
            )
            for i in range(5)
        ]
        # auto_now stamps these near-simultaneously in a tight loop; force distinct,
        # increasing timestamps so "most recent first" is deterministic.
        base = timezone.now()
        for i, seek in enumerate(seeks):
            SeekRequest.objects.filter(id=seek.id).update(last_seen_at=base + timedelta(seconds=i))

        result = [g['seek'] for g in get_grouped_seeks_for_followers(viewer)]

        self.assertEqual(len(result), 4)
        self.assertEqual([s.query_text for s in result], ['item 4', 'item 3', 'item 2', 'item 1'])

    def test_following_seeks_endpoint_pages_through_seeks(self):
        from django.utils import timezone
        from datetime import timedelta

        viewer = self.create_user('page-viewer')
        base = timezone.now()
        # Two followed seekers × 3 asks each, so the per-user cap of 4
        # doesn't hide any.
        for u in range(2):
            followed = self.create_user(f'page-followed-{u}')
            create_or_update_follow(viewer, followed)
            for i in range(3):
                seek = SeekRequest.objects.create(
                    user=followed, query_text=f'u{u} item {i}', normalized_query=f'u{u} item {i}',
                    has_local_results=False, asked_publicly=True,
                )
                SeekRequest.objects.filter(id=seek.id).update(
                    last_seen_at=base + timedelta(seconds=u * 3 + i),
                )

        first = self.call_authenticated(viewer, 'get', '/api/seeks/following/?page_size=4').json()
        second = self.call_authenticated(
            viewer, 'get', '/api/seeks/following/?page_number=1&page_size=4',
        ).json()

        self.assertEqual(
            [s['query_text'] for s in first['seeks']],
            ['u1 item 2', 'u1 item 1', 'u1 item 0', 'u0 item 2'],
        )
        self.assertTrue(first['has_more'])
        self.assertEqual([s['query_text'] for s in second['seeks']], ['u0 item 1', 'u0 item 0'])
        self.assertFalse(second['has_more'])

    def test_following_seeks_combines_asks_for_the_same_thing(self):
        from django.utils import timezone
        from datetime import timedelta

        viewer = self.create_user('group-viewer')
        shalini, vivek, ravi = (self.create_user(f'group-{n}') for n in ('shalini', 'vivek', 'ravi'))
        kettle = Product.objects.create(product_title='Steel Kettle')
        base = timezone.now()
        for i, (user, text, product) in enumerate([
            (vivek, 'steel kettle', kettle),
            (ravi, 'air fryer', None),
            (shalini, 'Steel Kettle', kettle),
            (vivek, 'Air Fryer', None),
        ]):
            create_or_update_follow(viewer, user)
            seek = SeekRequest.objects.create(
                user=user, query_text=text, normalized_query=text.lower(),
                matched_product=product, has_local_results=False, asked_publicly=True,
            )
            SeekRequest.objects.filter(id=seek.id).update(last_seen_at=base + timedelta(seconds=i))
        # The viewer is asking about the air fryer too.
        SeekRequest.objects.create(
            user=viewer, query_text='air fryer', normalized_query='air fryer',
            has_local_results=False, asked_publicly=True,
        )

        seeks = self.call_authenticated(viewer, 'get', '/api/seeks/following/').json()['seeks']

        self.assertEqual(
            [(s['query_text'], s['seeker_user_id'], s['other_seekers_count'], s['viewer_asked']) for s in seeks],
            [('Air Fryer', vivek.id, 1, True), ('Steel Kettle', shalini.id, 1, False)],
        )

    # ---------- visibility: only explicitly asked seeks ----------

    def test_grouped_seeks_for_followers_hides_seek_searched_only_once(self):
        viewer = self.create_user('threshold-viewer1')
        followed = self.create_user('threshold-followed1')
        create_or_update_follow(viewer, followed)

        log_or_touch_seek(followed, 'bluetooth speaker', has_local_results=False)

        result = [g['seek'] for g in get_grouped_seeks_for_followers(viewer)]

        self.assertEqual(result, [])

    def test_grouped_seeks_for_followers_hides_seek_searched_twice_without_ask(self):
        viewer = self.create_user('threshold-viewer2')
        followed = self.create_user('threshold-followed2')
        create_or_update_follow(viewer, followed)

        log_or_touch_seek(followed, 'bluetooth speaker', has_local_results=False)
        log_or_touch_seek(followed, 'bluetooth speaker', has_local_results=False)

        result = [g['seek'] for g in get_grouped_seeks_for_followers(viewer)]

        self.assertEqual(result, [])

    def test_grouped_seeks_for_followers_shows_asked_seek_after_single_search(self):
        viewer = self.create_user('threshold-viewer3')
        followed = self.create_user('threshold-followed3')
        create_or_update_follow(viewer, followed)

        seek = log_or_touch_seek(followed, 'bluetooth speaker', has_local_results=False)
        mark_seek_asked(seek)

        result = [g['seek'] for g in get_grouped_seeks_for_followers(viewer)]

        self.assertEqual(len(result), 1)
        self.assertEqual(result[0].id, seek.id)

    def test_log_or_touch_seek_increments_search_count(self):
        user = self.create_user('threshold-counter')

        first = log_or_touch_seek(user, 'bluetooth speaker', has_local_results=False)
        self.assertEqual(first.search_count, 1)

        second = log_or_touch_seek(user, 'bluetooth speaker', has_local_results=False)
        self.assertEqual(second.search_count, 2)

    # ---------- seeks/mine/ endpoint ----------

    def test_my_seeks_endpoint_returns_only_own_asked_open_seeks(self):
        user = self.create_user('mine-user')
        other = self.create_user('mine-other')

        asked_open = SeekRequest.objects.create(
            user=user, query_text='wireless earphones', normalized_query='wireless earphones',
            has_local_results=False, asked_publicly=True, status='open',
        )
        SeekRequest.objects.create(
            user=user, query_text='anonymous one', normalized_query='anonymous one',
            has_local_results=False, asked_publicly=False, status='open',
        )
        SeekRequest.objects.create(
            user=user, query_text='resolved one', normalized_query='resolved one',
            has_local_results=False, asked_publicly=True, status='resolved',
        )
        SeekRequest.objects.create(
            user=other, query_text='someone elses', normalized_query='someone elses',
            has_local_results=False, asked_publicly=True, status='open',
        )

        response = self.call_authenticated(user, 'get', '/api/seeks/mine/')
        self.assertEqual(response.status_code, 200)
        seeks = response.json()['seeks']

        self.assertEqual(len(seeks), 1)
        self.assertEqual(seeks[0], {
            'id': asked_open.id,
            'query_text': 'wireless earphones',
            'created_at': asked_open.created_at.isoformat(),
            'matched_product_id': None,
            'matched_product_title': None,
            'matched_product_photo': None,
            'matched_product_link': None,
        })

    def test_my_seeks_endpoint_includes_matched_product_fields(self):
        user = self.create_user('mine-matched-user')
        product = Product.objects.create(product_title='Air Fryer Pro', product_link='https://example.com/af')
        seek = SeekRequest.objects.create(
            user=user, query_text='Air Fryer Pro', normalized_query='air fryer pro',
            has_local_results=False, asked_publicly=True, status='open', matched_product=product,
        )

        response = self.call_authenticated(user, 'get', '/api/seeks/mine/')
        seeks = response.json()['seeks']

        self.assertEqual(seeks[0]['matched_product_id'], product.id)
        self.assertEqual(seeks[0]['matched_product_title'], 'Air Fryer Pro')
        self.assertEqual(seeks[0]['matched_product_link'], 'https://example.com/af')

    def test_following_seeks_endpoint_includes_matched_product_fields(self):
        viewer = self.create_user('follow-matched-viewer')
        followed = self.create_user('follow-matched-followed')
        create_or_update_follow(viewer, followed)
        product = Product.objects.create(product_title='Standing Desk')
        SeekRequest.objects.create(
            user=followed, query_text='Standing Desk', normalized_query='standing desk',
            has_local_results=False, asked_publicly=True, status='open', matched_product=product,
        )

        response = self.call_authenticated(viewer, 'get', '/api/seeks/following/')
        seeks = response.json()['seeks']

        self.assertEqual(seeks[0]['matched_product_id'], product.id)
        self.assertEqual(seeks[0]['matched_product_title'], 'Standing Desk')

    def test_seeks_mine_url_does_not_shadow_numeric_seek_id(self):
        from django.urls import resolve

        self.assertIs(resolve('/api/seeks/mine/').func, my_seeks_view)
        self.assertEqual(resolve('/api/seeks/123/').kwargs, {'seek_id': 123})
        self.assertIs(resolve('/api/seeks/123/').func, seek_detail_view)

    # ---------- pagination params threaded to amazon_search_products ----------

    def test_amazon_search_view_passes_page_param_through(self):
        from unittest.mock import patch

        user = self.create_user('amazon-page-user')

        with patch('core.views.amazon_search_products', return_value=[]) as mock_search:
            response = self.call_authenticated(user, 'get', '/api/products/search/?q=waffle+maker&page=3')

        self.assertEqual(response.status_code, 200)
        mock_search.assert_called_once()
        _, kwargs = mock_search.call_args
        self.assertEqual(kwargs['page'], 3)

    def test_amazon_search_view_clamps_page_to_minimum_one(self):
        from unittest.mock import patch

        user = self.create_user('amazon-page-user2')

        with patch('core.views.amazon_search_products', return_value=[]) as mock_search:
            response = self.call_authenticated(user, 'get', '/api/products/search/?q=waffle+maker&page=0')

        self.assertEqual(response.status_code, 200)
        _, kwargs = mock_search.call_args
        self.assertEqual(kwargs['page'], 1)

    def test_search_amazon_page_paginates_fallback_without_new_seek(self):
        from unittest.mock import patch

        viewer = self.create_user('search-viewer4')
        log_or_touch_seek(viewer, 'waffle maker', has_local_results=False)

        with patch('core.views.amazon_search_products', return_value=[{'asin': 'B0Y', 'title': 'Waffle Maker 2', 'image': ''}]) as mock_search:
            response = self.call_authenticated(viewer, 'get', '/api/search/?q=waffle+maker&amazon_page=2')

        self.assertEqual(response.status_code, 200)
        body = response.json()

        self.assertFalse(body['has_local_results'])
        self.assertIsNone(body['seek_id'])
        self.assertEqual(body['amazon_fallback'], [{'asin': 'B0Y', 'title': 'Waffle Maker 2', 'image': ''}])
        _, kwargs = mock_search.call_args
        self.assertEqual(kwargs['page'], 2)
        # No duplicate SeekRequest created for a later page of the same search.
        self.assertEqual(SeekRequest.objects.filter(user=viewer, normalized_query='waffle maker').count(), 1)

    # ---------- POST /seeks/ (voluntary creation) ----------

    def test_create_seek_creates_and_marks_asked(self):
        user = self.create_user('voluntary-seeker')

        response = self.call_authenticated(user, 'post', '/api/seeks/', data={'query_text': 'Espresso Machine'})

        self.assertEqual(response.status_code, 201)
        body = response.json()
        self.assertTrue(body['seek']['attributed'])
        self.assertEqual(body['seek']['query_text'], 'Espresso Machine')

        seek = SeekRequest.objects.get(user=user, normalized_query='espresso machine')
        self.assertTrue(seek.asked_publicly)
        self.assertIsNotNone(seek.asked_at)

        # Immediately visible on "My Seek Requests" (asked_publicly=True filter).
        mine = self.call_authenticated(user, 'get', '/api/seeks/mine/')
        self.assertEqual(len(mine.json()['seeks']), 1)

    def test_create_seek_requires_query_text(self):
        user = self.create_user('voluntary-seeker2')

        response = self.call_authenticated(user, 'post', '/api/seeks/', data={'query_text': '   '})

        self.assertEqual(response.status_code, 400)

    def test_create_seek_accepts_matched_product_id(self):
        user = self.create_user('voluntary-seeker3')
        product = Product.objects.create(product_title='Air Fryer')

        response = self.call_authenticated(
            user, 'post', '/api/seeks/',
            data={'query_text': 'Air Fryer', 'matched_product_id': product.id},
        )

        self.assertEqual(response.status_code, 201)
        seek = SeekRequest.objects.get(user=user, normalized_query='air fryer')
        self.assertEqual(seek.matched_product_id, product.id)

    def test_create_seek_sets_added_during_onboarding_flag(self):
        user = self.create_user('voluntary-seeker4')

        response = self.call_authenticated(
            user, 'post', '/api/seeks/',
            data={'query_text': 'Blender', 'added_during_onboarding': True},
        )

        self.assertEqual(response.status_code, 201)
        seek = SeekRequest.objects.get(user=user, normalized_query='blender')
        self.assertTrue(seek.added_during_onboarding)

    def test_create_seek_defaults_omit_matched_product_and_onboarding_flag(self):
        user = self.create_user('voluntary-seeker5')

        response = self.call_authenticated(user, 'post', '/api/seeks/', data={'query_text': 'Toaster'})

        self.assertEqual(response.status_code, 201)
        seek = SeekRequest.objects.get(user=user, normalized_query='toaster')
        self.assertIsNone(seek.matched_product_id)
        self.assertFalse(seek.added_during_onboarding)
        # Still marked asked immediately, regardless of the new optional fields.
        self.assertTrue(seek.asked_publicly)


class ProductSuggestionsTests(TestCase):
    def setUp(self):
        patcher = patch('core.healper.amazon_autocomplete_keywords', return_value=[])
        self.mock_autocomplete = patcher.start()
        self.addCleanup(patcher.stop)

    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated(self, user, path):
        from unittest.mock import patch
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return self.client.get(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_short_query_returns_empty_without_querying(self):
        user = self.create_user('suggest-short')

        response = self.call_authenticated(user, '/api/products/suggest/?q=w')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {'suggestions': []})

    def test_empty_query_returns_empty(self):
        user = self.create_user('suggest-empty')

        response = self.call_authenticated(user, '/api/products/suggest/?q=')

        self.assertEqual(response.json(), {'suggestions': []})

    def test_only_amazon_keywords_are_suggested_and_stored(self):
        user = self.create_user('suggest-amazon')
        product = Product.objects.create(product_title='Earphones Pro Max')
        Review.objects.create(user=user, product=product, rating=5)
        log_or_touch_seek(user, 'Earphones Cheap', has_local_results=False)
        self.mock_autocomplete.return_value = ['earphones', 'Earphones Wired', 'EARPHONES']

        suggestions = get_product_suggestions('earph')

        self.assertEqual(suggestions, ['earphones', 'Earphones Wired'])
        self.assertEqual(
            sorted(SearchKeyword.objects.values_list('keyword', flat=True)),
            ['earphones', 'earphones wired'],
        )

    def test_caps_at_limit(self):
        self.mock_autocomplete.return_value = [f'earphones {i}' for i in range(10)]

        self.assertEqual(len(get_product_suggestions('earph')), 8)

    def test_stored_keywords_are_not_duplicated(self):
        SearchKeyword.objects.create(keyword='earphones')
        self.mock_autocomplete.return_value = ['Earphones', 'earphones usb c']

        get_product_suggestions('earph')

        self.assertEqual(SearchKeyword.objects.filter(keyword='earphones').count(), 1)
        self.assertEqual(SearchKeyword.objects.count(), 2)

    def test_falls_back_to_stored_keywords_when_api_returns_nothing(self):
        SearchKeyword.objects.create(keyword='earphones wired')
        SearchKeyword.objects.create(keyword='headphones')

        suggestions = get_product_suggestions('Earph')

        self.assertEqual(suggestions, ['earphones wired'])


class AmazonAutocompleteTests(TestCase):
    """SerpAPI amazon_autocomplete client. All HTTP is mocked."""

    def setUp(self):
        cache.clear()

    def tearDown(self):
        cache.clear()

    @staticmethod
    def _response(payload):
        response = MagicMock(status_code=200)
        response.json.return_value = payload
        response.raise_for_status.return_value = None
        return response

    def test_keeps_only_keyword_entries(self):
        payload = {'suggestions': [
            {'value': 'Earphones by features', 'type': 'WIDGET', 'items': [{'value': 'Wireless'}]},
            {'value': 'earphones', 'type': 'KEYWORD'},
            {'value': 'earphones sports &amp; gym', 'type': 'KEYWORD'},
        ]}
        with self.settings(SERPAPI_API_KEY='test-key'), \
                patch('core.integrations.requests.get', return_value=self._response(payload)) as get:
            keywords = integrations.amazon_autocomplete_keywords('earph')

        self.assertEqual(keywords, ['earphones', 'earphones sports & gym'])
        params = get.call_args.kwargs['params']
        self.assertEqual(params['engine'], 'amazon_autocomplete')
        self.assertEqual(params['k'], 'earph')
        self.assertEqual(params['amazon_domain'], 'amazon.com')

    def test_caches_per_query(self):
        payload = {'suggestions': [{'value': 'earphones', 'type': 'KEYWORD'}]}
        with self.settings(SERPAPI_API_KEY='test-key'), \
                patch('core.integrations.requests.get', return_value=self._response(payload)) as get:
            integrations.amazon_autocomplete_keywords('earph')
            integrations.amazon_autocomplete_keywords('Earph')

        self.assertEqual(get.call_count, 1)

    def test_returns_empty_without_key_or_on_error(self):
        with self.settings(SERPAPI_API_KEY=''), patch('core.integrations.requests.get') as get:
            self.assertEqual(integrations.amazon_autocomplete_keywords('earph'), [])
            get.assert_not_called()

        with self.settings(SERPAPI_API_KEY='test-key'), \
                patch('core.integrations.requests.get', side_effect=requests.ConnectionError):
            self.assertEqual(integrations.amazon_autocomplete_keywords('earph'), [])


class AmazonCreatorApiTests(TestCase):
    """Amazon Creator API client: token caching/refresh, ASIN extraction,
    and the no-rating normalized shape. All HTTP is mocked."""

    def setUp(self):
        cache.clear()
        integrations._amazon_credentials = ('test-client-id', 'test-client-secret')

    def tearDown(self):
        cache.clear()
        integrations._amazon_credentials = None

    @staticmethod
    def _token_response(token):
        response = MagicMock(status_code=200)
        response.json.return_value = {'access_token': token, 'expires_in': 3600}
        response.raise_for_status.return_value = None
        return response

    def test_token_is_cached_across_calls(self):
        with patch('core.integrations.requests.post', return_value=self._token_response('tok1')) as mock_post:
            first = integrations._creatorsapi_access_token()
            second = integrations._creatorsapi_access_token()

        self.assertEqual(first, 'tok1')
        self.assertEqual(second, 'tok1')
        mock_post.assert_called_once()

    def test_request_retries_once_with_forced_refresh_on_401(self):
        unauthorized = MagicMock(status_code=401)
        success = MagicMock(status_code=200)
        success.raise_for_status.return_value = None
        success.json.return_value = {'searchResult': {'items': []}}

        responses = iter([
            self._token_response('tok1'),  # initial token fetch
            unauthorized,                  # first catalog call -> 401
            self._token_response('tok2'),  # forced refresh
            success,                       # retried catalog call succeeds
        ])

        with patch('core.integrations.requests.post', side_effect=lambda *a, **k: next(responses)) as mock_post:
            result = integrations._creatorsapi_request('searchItems', {'keywords': 'x'})

        self.assertEqual(result, {'searchResult': {'items': []}})
        self.assertEqual(mock_post.call_count, 4)

    def test_asin_regex_matches_dp_path(self):
        match = integrations._ASIN_URL_PATTERN.search(
            'https://www.amazon.in/Some-Title/dp/B0CT9Z3XYZ/ref=xyz'
        )
        self.assertEqual(match.group(1), 'B0CT9Z3XYZ')

    def test_asin_regex_matches_gp_product_path(self):
        match = integrations._ASIN_URL_PATTERN.search(
            'https://www.amazon.in/gp/product/B0CT9Z3XYZ'
        )
        self.assertEqual(match.group(1), 'B0CT9Z3XYZ')

    def test_asin_regex_no_match_for_non_amazon_url(self):
        self.assertIsNone(integrations._ASIN_URL_PATTERN.search('https://example.com/some/page'))

    def test_scrape_by_url_falls_through_for_non_amazon_url(self):
        with patch('core.integrations._resolve_redirect') as resolve:
            result = integrations.amazon_scrape_by_url('https://www.myntra.com/shoes/123/buy')

        self.assertIsNone(result)
        resolve.assert_not_called()

    def test_amazon_host_pattern(self):
        for host in ('www.amazon.in', 'amazon.co.uk', 'amzn.in', 'amzn.to', 'a.co', 'link.amazon'):
            self.assertTrue(integrations._AMAZON_HOST_PATTERN.search(host), host)
        for host in ('www.myntra.com', 'notamazon.in.evil.com', 'amazon.in.evil.com', 'ajio.co'):
            self.assertFalse(integrations._AMAZON_HOST_PATTERN.search(host), host)

    def test_search_products_normalized_shape_has_no_rating_keys(self):
        fake_response = {
            'searchResult': {
                'items': [
                    {
                        'asin': 'B0X',
                        'itemInfo': {'title': {'displayValue': 'Waffle Maker'}},
                        'images': {'primary': {'medium': {'url': 'http://img'}}},
                        'detailPageURL': 'https://www.amazon.in/dp/B0X',
                    }
                ]
            }
        }
        with patch('core.integrations._creatorsapi_request', return_value=fake_response):
            products = integrations.amazon_search_products('waffle maker')

        self.assertEqual(products, [{
            'asin': 'B0X', 'title': 'Waffle Maker', 'image': 'http://img',
            'link': 'https://www.amazon.in/dp/B0X',
        }])
        self.assertNotIn('rating', products[0])
        self.assertNotIn('ratings_total', products[0])

    def test_search_products_page_above_ceiling_returns_empty_without_request(self):
        with patch('core.integrations._creatorsapi_request') as mock_request:
            products = integrations.amazon_search_products('waffle maker', page=11)

        self.assertEqual(products, [])


class ExtractFirstUrlTests(TestCase):
    def test_bare_url_returned_unchanged(self):
        url = 'https://www.example.com/product/123'
        self.assertEqual(integrations.extract_first_url(url), url)

    def test_pulls_url_out_of_share_sheet_text(self):
        text = 'Hey check out this product https://www.example.com/product/123 it looks great'
        self.assertEqual(
            integrations.extract_first_url(text), 'https://www.example.com/product/123'
        )

    def test_strips_trailing_sentence_punctuation(self):
        text = 'Check this out: https://www.example.com/product/123.'
        self.assertEqual(
            integrations.extract_first_url(text), 'https://www.example.com/product/123'
        )

    def test_no_url_returns_original_text(self):
        text = 'no link in here at all'
        self.assertEqual(integrations.extract_first_url(text), text)

    def test_empty_string(self):
        self.assertEqual(integrations.extract_first_url(''), '')


PRODUCT_PAGE = """<html><head>
<title>Buy Glow Sunscreen Online | Store</title>
<meta property="og:title" content="Buy Glow Sunscreen Online">
<meta property="og:image" content="https://cdn.example.com/og.jpg">
<meta property="og:description" content="Buy Glow Sunscreen at the best price">
<script type="application/ld+json">{"@context": "https://schema.org", "@type": "Organization", "name": "Store"}</script>
<script type="application/ld+json">{"@context": "https://schema.org", "@graph": [
  {"@type": "Product", "name": "Glow Sunscreen SPF 50 &amp; Vitamin C",
   "image": [{"@type": "ImageObject", "url": "/img/sunscreen.jpg"}],
   "description": "<p>Lightweight gel sunscreen.</p>"}]}</script>
</head><body></body></html>"""

OG_ONLY_PAGE = """<html><head>
<meta property="og:title" content="Hiking Backpack 20L">
<meta name="description" content="A light daypack">
</head></html>"""


@override_settings(ZYTE_API_KEY='zyte-key')
class LinkMetadataTests(TestCase):
    def setUp(self):
        cache.clear()
        patcher = patch('core.integrations._public_http_url', return_value=True)
        patcher.start()
        self.addCleanup(patcher.stop)

    def page_response(self, body, status=200):
        response = MagicMock(status_code=status, text=body, headers={'content-type': 'text/html; charset=utf-8'})
        return response

    def zyte_response(self, body=None, product=None):
        import base64
        response = MagicMock()
        response.json.return_value = {
            'httpResponseBody': base64.b64encode(body.encode()).decode() if body else None,
            'product': product or {},
        }
        return response

    def test_reads_json_ld_product_before_open_graph(self):
        with patch('core.integrations.curl_requests.get', return_value=self.page_response(PRODUCT_PAGE)), \
                patch('core.integrations.requests.post') as zyte:
            result = integrations.get_link_metadata('https://shop.example.com/p/1')

        self.assertEqual(result, {
            'title': 'Glow Sunscreen SPF 50 & Vitamin C',
            'image': 'https://shop.example.com/img/sunscreen.jpg',
            'description': 'Lightweight gel sunscreen.',
        })
        zyte.assert_not_called()

    def test_falls_back_to_open_graph_and_meta_tags(self):
        page = PRODUCT_PAGE.split('<script')[0] + '</head></html>'
        with patch('core.integrations.curl_requests.get', return_value=self.page_response(page)):
            result = integrations.get_link_metadata('https://shop.example.com/p/2')

        self.assertEqual(result, {
            'title': 'Buy Glow Sunscreen Online',
            'image': 'https://cdn.example.com/og.jpg',
            'description': 'Buy Glow Sunscreen at the best price',
        })

    def test_blocked_page_goes_to_zyte(self):
        zyte = self.zyte_response(PRODUCT_PAGE, {'name': 'AI name', 'description': 'AI description'})
        with patch('core.integrations.curl_requests.get', return_value=self.page_response('denied', status=403)), \
                patch('core.integrations.requests.post', return_value=zyte) as post:
            result = integrations.get_link_metadata('https://shop.example.com/p/3')

        self.assertEqual(result['title'], 'Glow Sunscreen SPF 50 & Vitamin C')
        self.assertEqual(result['description'], 'Lightweight gel sunscreen.')
        args, kwargs = post.call_args
        self.assertEqual(args[0], integrations.ZYTE_EXTRACT_URL)
        self.assertEqual(kwargs['auth'], ('zyte-key', ''))
        self.assertEqual(kwargs['json']['url'], 'https://shop.example.com/p/3')

    def test_retries_zyte_in_a_browser_when_the_raw_fetch_is_refused(self):
        banned = MagicMock()
        banned.raise_for_status.side_effect = requests.HTTPError('520 Website Ban')
        rendered = MagicMock()
        rendered.json.return_value = {'browserHtml': PRODUCT_PAGE, 'product': {}}
        with patch('core.integrations.curl_requests.get', return_value=self.page_response('denied', status=403)), \
                patch('core.integrations.requests.post', side_effect=[banned, rendered]) as post:
            result = integrations.get_link_metadata('https://shop.example.com/p/9')

        self.assertEqual(result['title'], 'Glow Sunscreen SPF 50 & Vitamin C')
        self.assertEqual([call.kwargs['json']['productOptions']['extractFrom'] for call in post.call_args_list],
                         ['httpResponseBody', 'browserHtml'])

    def test_zyte_ai_fields_fill_what_the_page_lacks(self):
        zyte = self.zyte_response(None, {
            'name': 'Hiking Backpack', 'mainImage': {'url': 'https://cdn.example.com/bag.jpg'},
            'description': 'AI description',
        })
        with patch('core.integrations.curl_requests.get', return_value=self.page_response(OG_ONLY_PAGE)), \
                patch('core.integrations.requests.post', return_value=zyte):
            result = integrations.get_link_metadata('https://shop.example.com/p/4')

        self.assertEqual(result, {
            'title': 'Hiking Backpack 20L',
            'image': 'https://cdn.example.com/bag.jpg',
            'description': 'A light daypack',
        })

    def test_skips_a_description_that_repeats_the_title(self):
        page = PRODUCT_PAGE.replace('<p>Lightweight gel sunscreen.</p>', 'Glow Sunscreen SPF 50 &amp; Vitamin C')
        with patch('core.integrations.curl_requests.get', return_value=self.page_response(page)):
            result = integrations.get_link_metadata('https://shop.example.com/p/8')

        self.assertEqual(result['description'], 'Buy Glow Sunscreen at the best price')

    def test_follows_redirects_to_the_product_page(self):
        redirect = MagicMock(status_code=301, text='', headers={'location': '/p/5-final'})
        with patch('core.integrations.curl_requests.get',
                   side_effect=[redirect, self.page_response(PRODUCT_PAGE)]) as get:
            result = integrations.get_link_metadata('https://shop.example.com/p/5')

        self.assertEqual(get.call_args_list[1].args[0], 'https://shop.example.com/p/5-final')
        self.assertEqual(result['image'], 'https://shop.example.com/img/sunscreen.jpg')

    def test_caches_results(self):
        with patch('core.integrations.curl_requests.get', return_value=self.page_response(PRODUCT_PAGE)) as get:
            integrations.get_link_metadata('https://shop.example.com/p/6')
            integrations.get_link_metadata('https://shop.example.com/p/6')
        self.assertEqual(get.call_count, 1)

    @override_settings(ZYTE_API_KEY='')
    def test_nothing_found_without_zyte(self):
        with patch('core.integrations.curl_requests.get', return_value=self.page_response('', status=403)), \
                patch('core.integrations.requests.post') as post:
            result = integrations.get_link_metadata('https://shop.example.com/p/7')

        self.assertEqual(result, {'title': '', 'image': '', 'description': ''})
        post.assert_not_called()


class ResolveRedirectTests(TestCase):
    def setUp(self):
        patcher = patch('core.integrations._public_http_url', return_value=True)
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_follows_each_hop_to_the_product_page(self):
        hops = [
            MagicMock(is_redirect=True, headers={'location': 'https://www.amazon.in/dp/B0H6JD6TWL?ref=x'}),
            MagicMock(is_redirect=False, headers={}),
        ]
        with patch('core.integrations.requests.get', side_effect=hops) as get:
            url = integrations._resolve_redirect('https://amzn.in/d/0dbndw3f', timeout=5)

        self.assertEqual(url, 'https://www.amazon.in/dp/B0H6JD6TWL?ref=x')
        self.assertFalse(get.call_args.kwargs['allow_redirects'])

    def test_keeps_the_last_url_reached_when_a_hop_fails(self):
        hops = [MagicMock(is_redirect=True, headers={'location': '/dl/product?pid=ABC'}),
                requests.Timeout()]
        with patch('core.integrations.requests.get', side_effect=hops):
            url = integrations._resolve_redirect('https://dl.flipkart.com/s/abc', timeout=5)

        self.assertEqual(url, 'https://dl.flipkart.com/dl/product?pid=ABC')


class PublicUrlTests(TestCase):
    def test_rejects_private_and_non_http_addresses(self):
        for url in ('http://127.0.0.1/', 'http://169.254.169.254/latest/meta-data',
                    'http://10.0.0.4/', 'http://localhost:8000/', 'file:///etc/passwd'):
            self.assertFalse(integrations._public_http_url(url), url)

    def test_accepts_public_addresses(self):
        self.assertTrue(integrations._public_http_url('https://93.184.215.14/product'))


class SearchByUrlViewTests(TestCase):
    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated(self, user, path, query=None):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return self.client.get(path, query, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_extracts_url_from_share_sheet_text_before_resolving(self):
        user = self.create_user('shareurl1')
        shared_text = 'Hey check out this product https://www.example.com/product/123 it looks great'

        with patch('core.views.amazon_scrape_by_url', return_value=None) as mock_amazon, \
             patch('core.views.get_link_metadata', return_value={
                 'title': 'A Product', 'image': 'https://example.com/img.jpg', 'description': ''
             }) as mock_og:
            response = self.call_authenticated(
                user, '/api/products/search-by-url/', {'url': shared_text}
            )

        self.assertEqual(response.status_code, 200)
        mock_amazon.assert_called_once_with('https://www.example.com/product/123')
        mock_og.assert_called_once_with('https://www.example.com/product/123')
        self.assertEqual(response.json()['type'], 'fallback')


class FeedbackTests(TestCase):
    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated(self, user, method, path, data=None):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            client_method = getattr(self.client, method)
            if data is not None:
                return client_method(path, data=json.dumps(data), content_type='application/json', HTTP_AUTHORIZATION='Bearer faketoken')
            return client_method(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_submit_feedback_creates_row(self):
        user = self.create_user('feedback1')

        response = self.call_authenticated(user, 'post', '/api/feedback/', data={'message': 'Loving the app so far!'})

        self.assertEqual(response.status_code, 201)
        self.assertEqual(Feedback.objects.filter(user=user).count(), 1)
        self.assertEqual(Feedback.objects.get(user=user).message, 'Loving the app so far!')

    def test_submit_feedback_requires_non_empty_message(self):
        user = self.create_user('feedback2')

        response = self.call_authenticated(user, 'post', '/api/feedback/', data={'message': '   '})

        self.assertEqual(response.status_code, 400)
        self.assertEqual(Feedback.objects.filter(user=user).count(), 0)

    def test_submit_feedback_requires_auth(self):
        response = self.client.post('/api/feedback/', data=json.dumps({'message': 'hi'}), content_type='application/json')

        self.assertEqual(response.status_code, 401)


class ContactFormTests(TestCase):
    def test_contact_form_submission_creates_row(self):
        response = self.client.post('/contact/', {
            'name': 'Priya',
            'email': 'priya@example.com',
            'message': 'Love the app, quick question about my account.',
        })

        self.assertEqual(response.status_code, 200)
        self.assertTrue(response.context['sent'])
        self.assertEqual(ContactSubmission.objects.count(), 1)
        submission = ContactSubmission.objects.get()
        self.assertEqual(submission.name, 'Priya')
        self.assertEqual(submission.email, 'priya@example.com')

    def test_contact_form_missing_field_does_not_save(self):
        response = self.client.post('/contact/', {
            'name': 'Priya',
            'email': '',
            'message': 'Missing my email.',
        })

        self.assertEqual(response.status_code, 200)
        self.assertFalse(response.context['sent'])
        self.assertEqual(ContactSubmission.objects.count(), 0)

    def test_contact_page_get_renders_form(self):
        response = self.client.get('/contact/')

        self.assertEqual(response.status_code, 200)
        self.assertFalse(response.context['sent'])


class RegistrationTests(TestCase):
    def test_register_requires_terms_accepted(self):
        user_info = {'user_id': 'newuser1', 'phone_number': '+911234500001'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            response = self.client.post(
                '/api/user/register/',
                data={'first_name': 'Priya', 'user_name': 'priya_test1'},
                HTTP_AUTHORIZATION='Bearer faketoken',
            )

        self.assertEqual(response.status_code, 400)
        self.assertFalse(User.objects.filter(user_id='newuser1').exists())

    def test_register_with_terms_accepted_stamps_timestamp(self):
        user_info = {'user_id': 'newuser2', 'phone_number': '+911234500002'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            response = self.client.post(
                '/api/user/register/',
                data={'first_name': 'Priya', 'user_name': 'priya_test2', 'terms_accepted': 'true'},
                HTTP_AUTHORIZATION='Bearer faketoken',
            )

        self.assertEqual(response.status_code, 201)
        user = User.objects.get(user_id='newuser2')
        self.assertIsNotNone(user.terms_accepted_at)


class UserOperationsSelfTests(TestCase):
    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated(self, user, method, path):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return getattr(self.client, method)(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_self_get_includes_zero_reviews_count(self):
        user = self.create_user('self-noreview')

        response = self.call_authenticated(user, 'get', '/api/self/')

        self.assertEqual(response.status_code, 200)
        body = json.loads(response.content)
        self.assertEqual(body['reviews_count'], 0)

    def test_self_get_reviews_count_reflects_reviews_written(self):
        user = self.create_user('self-review')
        product_a = Product.objects.create(product_title='Kettle')
        product_b = Product.objects.create(product_title='Toaster')
        Review.objects.create(user=user, product=product_a, rating=4)
        Review.objects.create(user=user, product=product_b, rating=5)

        response = self.call_authenticated(user, 'get', '/api/self/')

        self.assertEqual(response.status_code, 200)
        body = json.loads(response.content)
        self.assertEqual(body['reviews_count'], 2)

    def test_self_get_following_or_requested_count_includes_pending(self):
        user = self.create_user('self-pending')
        accepted_target = self.create_user('self-pending-accepted')
        pending_target = self.create_user('self-pending-pending')
        Follow.objects.create(follower=user, followee=accepted_target, status='accepted')
        Follow.objects.create(follower=user, followee=pending_target, status='pending')

        response = self.call_authenticated(user, 'get', '/api/self/')

        body = json.loads(response.content)
        # following_count (accepted-only) stays unaffected — used for the
        # user's actual "Following" display elsewhere in the app.
        self.assertEqual(body['following_count'], 1)
        self.assertEqual(body['following_or_requested_count'], 2)

    def test_self_get_includes_zero_asks_count(self):
        user = self.create_user('self-noask')

        response = self.call_authenticated(user, 'get', '/api/self/')

        self.assertEqual(response.status_code, 200)
        body = json.loads(response.content)
        self.assertEqual(body['asks_count'], 0)

    def test_self_get_asks_count_reflects_open_public_asks(self):
        user = self.create_user('self-ask')
        product = Product.objects.create(product_title='Kettle')
        SeekRequest.objects.create(
            user=user, query_text='Kettle', normalized_query='kettle',
            matched_product=product, status='open', asked_publicly=True,
        )
        SeekRequest.objects.create(
            user=user, query_text='AirPods', normalized_query='airpods',
            status='open', asked_publicly=True,
        )
        # Dismissed — shouldn't count.
        SeekRequest.objects.create(
            user=user, query_text='Blender', normalized_query='blender',
            status='dismissed', asked_publicly=True,
        )

        response = self.call_authenticated(user, 'get', '/api/self/')

        body = json.loads(response.content)
        self.assertEqual(body['asks_count'], 2)


class AppConfigViewTests(TestCase):
    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated(self, user, method, path):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return getattr(self.client, method)(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_returns_default_thresholds_on_first_fetch(self):
        user = self.create_user('config-default')

        response = self.call_authenticated(user, 'get', '/api/config/')

        self.assertEqual(response.status_code, 200)
        body = json.loads(response.content)
        self.assertEqual(body['min_app_opens_before_contacts_prompt'], 3)
        self.assertEqual(body['min_following_before_contacts_prompt'], 5)
        self.assertEqual(body['min_follows_to_continue_onboarding'], 2)
        self.assertEqual(body['min_following_for_home_suggestions_below_feed'], 5)
        self.assertEqual(AppConfig.objects.count(), 1)

    def test_reflects_admin_edited_values(self):
        user = self.create_user('config-edited')
        AppConfig.objects.create(
            pk=1,
            min_app_opens_before_contacts_prompt=1,
            min_following_before_contacts_prompt=10,
            min_follows_to_continue_onboarding=3,
            min_following_for_home_suggestions_below_feed=8,
        )

        response = self.call_authenticated(user, 'get', '/api/config/')

        body = json.loads(response.content)
        self.assertEqual(body['min_app_opens_before_contacts_prompt'], 1)
        self.assertEqual(body['min_follows_to_continue_onboarding'], 3)
        self.assertEqual(body['min_following_before_contacts_prompt'], 10)
        self.assertEqual(body['min_following_for_home_suggestions_below_feed'], 8)

    def test_requires_auth(self):
        response = self.client.get('/api/config/')
        self.assertEqual(response.status_code, 401)


class AppVersionViewTests(TestCase):
    def test_is_public_and_returns_defaults(self):
        # No auth header at all — this gate must work for logged-out users.
        response = self.client.get('/api/app-version/')

        self.assertEqual(response.status_code, 200)
        body = json.loads(response.content)
        self.assertEqual(body['min_supported_build_ios'], 0)
        self.assertEqual(body['min_supported_build_android'], 0)
        self.assertIn('apps.apple.com', body['appstore_url'])
        self.assertIn('play.google.com', body['playstore_url'])

    def test_reflects_admin_edited_thresholds(self):
        AppConfig.objects.create(pk=1, min_supported_build_ios=30, min_supported_build_android=28)

        response = self.client.get('/api/app-version/')

        body = json.loads(response.content)
        self.assertEqual(body['min_supported_build_ios'], 30)
        self.assertEqual(body['min_supported_build_android'], 28)


class ProductAiSummaryTests(TestCase):
    """get_product_ai_summary: the community summary hits OpenAI only when
    the review count changed; the internet one only when never generated
    (after that, only a manual refresh regenerates it). All OpenAI calls are mocked — no real
    network/API usage in tests."""

    SAMPLE_INTERNET_FIELDS = {
        'overall_rating': '4.3/5 - well rated',
        'expert_verdict': 'Reviewers recommend it.',
        'ecommerce_ratings': 'Amazon: 4.3/5 (1,200 ratings)',
        'pros': 'Quiet, efficient',
        'cons': 'Small capacity',
    }

    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def test_community_summary_generated_on_first_call_and_cached_on_second(self):
        reviewer = self.create_user('ai-community-reviewer')
        product = Product.objects.create(product_title='Air Fryer')
        Review.objects.create(user=reviewer, product=product, rating=4, review_text='Works well')

        with patch('core.healper.openai_summarize_community_reviews', return_value='Generally positive.') as mock_community, \
             patch('core.healper.openai_web_review_summary', return_value=self.SAMPLE_INTERNET_FIELDS):
            first = get_product_ai_summary(product)

        self.assertEqual(first['community_summary'], 'Generally positive.')
        mock_community.assert_called_once()
        self.assertEqual(ProductAiSummary.objects.get(product=product).community_review_count, 1)

        with patch('core.healper.openai_summarize_community_reviews') as mock_community_again, \
             patch('core.healper.openai_web_review_summary') as mock_internet_again:
            second = get_product_ai_summary(product)

        mock_community_again.assert_not_called()
        mock_internet_again.assert_not_called()
        self.assertEqual(second['community_summary'], 'Generally positive.')

    def test_community_summary_regenerates_when_new_review_added(self):
        reviewer = self.create_user('ai-regen-reviewer')
        product = Product.objects.create(product_title='Kettle')
        Review.objects.create(user=reviewer, product=product, rating=4, review_text='Decent')

        with patch('core.healper.openai_summarize_community_reviews', return_value='First summary.'), \
             patch('core.healper.openai_web_review_summary', return_value=self.SAMPLE_INTERNET_FIELDS):
            get_product_ai_summary(product)

        second_reviewer = self.create_user('ai-regen-reviewer-2')
        Review.objects.create(user=second_reviewer, product=product, rating=5, review_text='Great')

        with patch('core.healper.openai_summarize_community_reviews', return_value='Updated summary.') as mock_community, \
             patch('core.healper.openai_web_review_summary') as mock_internet:
            result = get_product_ai_summary(product)

        mock_community.assert_called_once()
        mock_internet.assert_not_called()  # internet half is time-based only, still fresh
        self.assertEqual(result['community_summary'], 'Updated summary.')
        self.assertEqual(ProductAiSummary.objects.get(product=product).community_review_count, 2)

    def test_internet_summary_generated_when_never_generated(self):
        product = Product.objects.create(product_title='Microwave')

        with patch('core.healper.openai_web_review_summary', return_value=self.SAMPLE_INTERNET_FIELDS) as mock_internet:
            result = get_product_ai_summary(product)

        mock_internet.assert_called_once()
        self.assertEqual(result['internet_summary'], self.SAMPLE_INTERNET_FIELDS)
        self.assertIsNotNone(ProductAiSummary.objects.get(product=product).internet_generated_at)

    def test_internet_summary_not_auto_refreshed_after_ttl_only_offered(self):
        product = Product.objects.create(product_title='Microwave')
        AppConfig.objects.create(pk=1, ai_summary_internet_refresh_days=7)
        old_fields = {'overall_rating': 'Old 3.5/5'}
        ProductAiSummary.objects.create(
            product=product,
            internet_summary=old_fields,
            internet_generated_at=timezone.now() - timedelta(days=8),
        )

        with patch('core.healper.openai_web_review_summary') as mock_internet:
            result = get_product_ai_summary(product)

        mock_internet.assert_not_called()
        self.assertEqual(result['internet_summary'], old_fields)
        self.assertTrue(result['internet_refresh_available'])

    def test_openai_failure_keeps_previous_cached_summary(self):
        product = Product.objects.create(product_title='Vacuum')
        previous_fields = {'overall_rating': '4.0/5 - previously generated'}
        ProductAiSummary.objects.create(
            product=product,
            internet_summary=previous_fields,
            internet_generated_at=timezone.now() - timedelta(days=30),
        )

        with patch('core.healper.openai_web_review_summary', side_effect=requests.RequestException('boom')):
            result = force_refresh_product_ai_summary(product, 'internet')

        self.assertEqual(result['internet_summary'], previous_fields)

    def test_refresh_available_flags_follow_each_halfs_own_threshold(self):
        product = Product.objects.create(product_title='Blender')
        AppConfig.objects.create(pk=1, ai_summary_community_refresh_days=7, ai_summary_internet_refresh_days=30)
        ProductAiSummary.objects.create(
            product=product,
            community_summary='Old community take.',
            community_generated_at=timezone.now() - timedelta(days=10),  # past the 7-day community threshold
            internet_summary=self.SAMPLE_INTERNET_FIELDS,
            internet_generated_at=timezone.now() - timedelta(days=10),  # still within the 30-day internet threshold
        )

        result = get_product_ai_summary(product)

        self.assertTrue(result['community_refresh_available'])
        self.assertFalse(result['internet_refresh_available'])

    def test_refresh_available_false_when_never_generated(self):
        # Nothing to refresh yet — the button shouldn't offer to "refresh"
        # a summary that's never existed.
        product = Product.objects.create(product_title='Kettle')

        result = get_product_ai_summary(product)

        self.assertFalse(result['community_refresh_available'])
        self.assertFalse(result['internet_refresh_available'])

    def test_force_refresh_community_ignores_unchanged_review_count(self):
        reviewer = self.create_user('ai-force-reviewer')
        product = Product.objects.create(product_title='Toaster')
        Review.objects.create(user=reviewer, product=product, rating=4, review_text='Fine')

        with patch('core.healper.openai_summarize_community_reviews', return_value='First.'), \
             patch('core.healper.openai_web_review_summary', return_value=self.SAMPLE_INTERNET_FIELDS):
            get_product_ai_summary(product)  # establishes community_review_count = 1, nothing changed since

        with patch('core.healper.openai_summarize_community_reviews', return_value='Manually refreshed.') as mock_community, \
             patch('core.healper.openai_web_review_summary') as mock_internet:
            result = force_refresh_product_ai_summary(product, 'community')

        mock_community.assert_called_once()
        mock_internet.assert_not_called()  # only the requested target refreshes
        self.assertEqual(result['community_summary'], 'Manually refreshed.')

    def test_force_refresh_internet_only_touches_internet(self):
        product = Product.objects.create(product_title='Mixer')

        with patch('core.healper.openai_web_review_summary', return_value=self.SAMPLE_INTERNET_FIELDS) as mock_internet, \
             patch('core.healper.openai_summarize_community_reviews') as mock_community:
            result = force_refresh_product_ai_summary(product, 'internet')

        mock_internet.assert_called_once()
        mock_community.assert_not_called()
        self.assertEqual(result['internet_summary'], self.SAMPLE_INTERNET_FIELDS)


class ProductAiSummaryViewTests(TestCase):
    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated(self, user, method, path):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return getattr(self.client, method)(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_requires_auth(self):
        product = Product.objects.create(product_title='Hair Dryer')
        response = self.client.get(f'/api/products/{product.id}/ai-summary/')
        self.assertEqual(response.status_code, 401)

    def test_returns_summary_for_authenticated_user(self):
        user = self.create_user('ai-summary-view-user')
        product = Product.objects.create(product_title='Hair Straightener')

        with patch('core.healper.openai_web_review_summary', return_value={'overall_rating': '4.1/5'}), \
             patch('core.healper.openai_summarize_community_reviews'):
            response = self.call_authenticated(user, 'get', f'/api/products/{product.id}/ai-summary/')

        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual(body['internet_summary']['overall_rating'], '4.1/5')
        self.assertIn('community_refresh_available', body)
        self.assertIn('internet_refresh_available', body)


class ProductAiSummaryRefreshViewTests(TestCase):
    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated(self, user, method, path, data=None):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            client_method = getattr(self.client, method)
            if data is not None:
                return client_method(path, data=json.dumps(data), content_type='application/json', HTTP_AUTHORIZATION='Bearer faketoken')
            return client_method(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_refresh_endpoint_regenerates_requested_target_only(self):
        user = self.create_user('ai-refresh-view-user')
        product = Product.objects.create(product_title='Rice Cooker')

        with patch('core.healper.openai_web_review_summary', return_value={'overall_rating': '4.0/5'}) as mock_internet, \
             patch('core.healper.openai_summarize_community_reviews') as mock_community:
            response = self.call_authenticated(
                user, 'post', f'/api/products/{product.id}/ai-summary/refresh/', data={'target': 'internet'},
            )

        self.assertEqual(response.status_code, 200)
        mock_internet.assert_called_once()
        mock_community.assert_not_called()
        body = response.json()
        self.assertEqual(body['internet_summary']['overall_rating'], '4.0/5')
        self.assertIn('internet_refresh_available', body)
        self.assertIn('community_refresh_available', body)

    def test_refresh_endpoint_rejects_invalid_target(self):
        user = self.create_user('ai-refresh-view-bad-target')
        product = Product.objects.create(product_title='Grinder')

        response = self.call_authenticated(
            user, 'post', f'/api/products/{product.id}/ai-summary/refresh/', data={'target': 'nonsense'},
        )

        self.assertEqual(response.status_code, 400)

    def test_refresh_endpoint_requires_auth(self):
        product = Product.objects.create(product_title='Juicer')
        response = self.client.post(
            f'/api/products/{product.id}/ai-summary/refresh/',
            data=json.dumps({'target': 'community'}),
            content_type='application/json',
        )
        self.assertEqual(response.status_code, 401)


class ReviewReferralInfoTests(TestCase):
    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated(self, user, method, path, data=None):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            client_method = getattr(self.client, method)
            if data is not None:
                return client_method(path, data=json.dumps(data), content_type='application/json', HTTP_AUTHORIZATION='Bearer faketoken')
            return client_method(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_submit_review_saves_and_returns_referral_info(self):
        user = self.create_user('referral-submit')
        product = Product.objects.create(product_title='Air Fryer')

        response = self.call_authenticated(user, 'post', '/api/reviews/', data={
            'product_id': product.id, 'rating': 4, 'review_text': 'Great',
            'referral_info': 'SAVE10',
        })

        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()['product']['referral_info'], 'SAVE10')
        self.assertEqual(Review.objects.get(user=user, product=product).referral_info, 'SAVE10')

    def test_update_review_changes_referral_info(self):
        user = self.create_user('referral-update')
        product = Product.objects.create(product_title='Blender')
        review = Review.objects.create(user=user, product=product, rating=5, referral_info='OLDCODE')

        response = self.call_authenticated(
            user, 'put', f'/api/reviews/{review.id}/', data={'referral_info': 'https://example.com/ref/abc'},
        )

        self.assertEqual(response.status_code, 200)
        review.refresh_from_db()
        self.assertEqual(review.referral_info, 'https://example.com/ref/abc')

    def test_product_reviews_view_surfaces_referral_info(self):
        viewer = self.create_user('referral-viewer')
        reviewer = self.create_user('referral-reviewer')
        product = Product.objects.create(product_title='Standing Desk')
        create_or_update_follow(viewer, reviewer)
        Review.objects.create(user=reviewer, product=product, rating=5, referral_info='DESK20')

        response = self.call_authenticated(viewer, 'get', f'/api/products/{product.id}/reviews/')

        following = response.json()['following']
        self.assertEqual(following[0]['referral_info'], 'DESK20')

    def test_product_reviews_view_names_only_followed_askers(self):
        viewer = self.create_user('askers-viewer')
        followed = self.create_user('askers-followed')
        follower = self.create_user('askers-follower')  # follows the viewer, not followed back
        stranger = self.create_user('askers-stranger')
        product = Product.objects.create(product_title='Air Fryer')
        create_or_update_follow(viewer, followed)
        create_or_update_follow(follower, viewer)
        for user in (viewer, followed, follower, stranger):
            SeekRequest.objects.create(
                user=user, query_text='air fryer', normalized_query='air fryer',
                matched_product=product, asked_publicly=True,
            )

        body = self.call_authenticated(viewer, 'get', f'/api/products/{product.id}/reviews/').json()

        # The viewer comes last, after the people they follow.
        self.assertEqual([u['id'] for u in body['seeking_reviewers']], [followed.id, viewer.id])
        self.assertEqual(body['community_seekers_count'], 2)

    def test_product_reviews_view_hides_uses_only_marks_from_people_not_followed(self):
        viewer = self.create_user('uses-viewer')
        friend = self.create_user('uses-friend')
        stranger = self.create_user('uses-stranger')
        private_stranger = self.create_user('uses-private')
        private_stranger.is_private = True
        private_stranger.save(update_fields=['is_private'])
        reviewer = self.create_user('uses-reviewer')
        product = Product.objects.create(product_title='Desk Lamp')
        create_or_update_follow(viewer, friend)
        for user in (friend, stranger, private_stranger):
            Review.objects.create(user=user, product=product, rating=None)
        Review.objects.create(user=reviewer, product=product, rating=4, review_text='Bright')

        body = self.call_authenticated(viewer, 'get', f'/api/products/{product.id}/reviews/').json()

        self.assertEqual([r['owner_id'] for r in body['following']], [friend.id])
        self.assertEqual([r['owner_id'] for r in body['public']], [reviewer.id])
        self.assertEqual(body['second_degree'], [])
        self.assertEqual(body['private_reviewers'], [])


class ReportTests(TestCase):
    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated(self, user, method, path, data=None):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            client_method = getattr(self.client, method)
            if data is not None:
                return client_method(path, data=json.dumps(data), content_type='application/json', HTTP_AUTHORIZATION='Bearer faketoken')
            return client_method(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_report_review_creates_row(self):
        reporter = self.create_user('reporter1')
        target_user = self.create_user('target1')
        product = Product.objects.create(product_title='Widget')
        review = Review.objects.create(user=target_user, product=product, rating=1, review_text='bad')

        response = self.call_authenticated(reporter, 'post', '/api/report/', data={
            'content_type': 'review', 'object_id': review.id, 'reason': 'spam',
        })

        self.assertEqual(response.status_code, 201)
        self.assertEqual(
            Report.objects.filter(reporter=reporter, content_type='review', object_id=review.id).count(), 1
        )

    def test_report_invalid_content_type_rejected(self):
        reporter = self.create_user('reporter2')

        response = self.call_authenticated(reporter, 'post', '/api/report/', data={
            'content_type': 'not_a_thing', 'object_id': 1,
        })

        self.assertEqual(response.status_code, 400)

    def test_report_nonexistent_object_rejected(self):
        reporter = self.create_user('reporter3')

        response = self.call_authenticated(reporter, 'post', '/api/report/', data={
            'content_type': 'review', 'object_id': 999999,
        })

        self.assertEqual(response.status_code, 404)


class BlockTests(TestCase):
    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated(self, user, method, path, data=None):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            client_method = getattr(self.client, method)
            if data is not None:
                return client_method(path, data=json.dumps(data), content_type='application/json', HTTP_AUTHORIZATION='Bearer faketoken')
            return client_method(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_block_view_removes_follow_both_ways(self):
        blocker = self.create_user('blocker1')
        blocked = self.create_user('blocked1')
        create_or_update_follow(blocker, blocked)
        create_or_update_follow(blocked, blocker)

        response = self.call_authenticated(blocker, 'post', f'/api/users/{blocked.id}/block/')

        self.assertEqual(response.status_code, 201)
        self.assertTrue(Block.objects.filter(blocker=blocker, blocked=blocked).exists())
        self.assertEqual(Follow.objects.filter(follower=blocker, followee=blocked).count(), 0)
        self.assertEqual(Follow.objects.filter(follower=blocked, followee=blocker).count(), 0)

    def test_block_hides_content_from_feed_and_search(self):
        blocker = self.create_user('blocker2')
        blocked = self.create_user('blocked2')
        create_or_update_follow(blocker, blocked)
        product = Product.objects.create(product_title='Waffle Maker Deluxe')
        Review.objects.create(user=blocked, product=product, rating=5, review_text='great')

        self.assertEqual(get_feed_queryset(blocker).count(), 1)
        self.assertEqual(get_searchable_reviews_queryset(blocker).count(), 1)

        block_user(blocker, blocked)

        self.assertEqual(get_feed_queryset(blocker).count(), 0)
        self.assertEqual(get_searchable_reviews_queryset(blocker).count(), 0)

    def test_cannot_block_self(self):
        user = self.create_user('selfblock')

        response = self.call_authenticated(user, 'post', f'/api/users/{user.id}/block/')

        self.assertEqual(response.status_code, 400)

    def test_unblock_removes_block_row(self):
        blocker = self.create_user('blocker3')
        blocked = self.create_user('blocked3')
        block_user(blocker, blocked)

        response = self.call_authenticated(blocker, 'delete', f'/api/users/{blocked.id}/block/')

        self.assertEqual(response.status_code, 200)
        self.assertFalse(Block.objects.filter(blocker=blocker, blocked=blocked).exists())


class UploadProductPhotoTests(TestCase):
    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated_multipart(self, user, path, data):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return self.client.post(path, data=data, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_upload_product_photo_returns_url(self):
        from django.core.files.uploadedfile import SimpleUploadedFile

        user = self.create_user('upload1')
        photo = SimpleUploadedFile('test.jpg', b'fake-image-bytes', content_type='image/jpeg')

        with patch('core.views.default_storage.save', return_value='product_photos/abc123.jpg') as mock_save, \
                patch(
                    'core.views.default_storage.url',
                    return_value='https://example.blob.core.windows.net/media/product_photos/abc123.jpg',
                ):
            response = self.call_authenticated_multipart(
                user, '/api/products/upload-photo/', {'photo': photo}
            )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(
            response.json()['url'],
            'https://example.blob.core.windows.net/media/product_photos/abc123.jpg',
        )
        mock_save.assert_called_once()

    def test_upload_product_photo_requires_file(self):
        user = self.create_user('upload2')

        response = self.call_authenticated_multipart(user, '/api/products/upload-photo/', {})

        self.assertEqual(response.status_code, 400)


class ContactSyncTests(TestCase):
    def create_user(self, suffix, phone='', is_private=False):
        return User.objects.create(
            phone_number_hash=hash_value(phone) if phone else f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
            is_private=is_private,
        )

    def call_authenticated(self, user, method, path, data=None):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            client_method = getattr(self.client, method)
            if data is not None:
                return client_method(
                    path, data=json.dumps(data), content_type='application/json',
                    HTTP_AUTHORIZATION='Bearer faketoken',
                )
            return client_method(path, HTTP_AUTHORIZATION='Bearer faketoken')

    # ---------- sync_contact_hashes replace-all semantics ----------

    def test_sync_contact_hashes_replaces_existing_set(self):
        viewer = self.create_user('sync-viewer1')

        sync_contact_hashes(viewer, ['aaa', 'bbb'])
        self.assertEqual(
            set(ContactHash.objects.filter(owner=viewer).values_list('phone_number_hash', flat=True)),
            {'aaa', 'bbb'},
        )

        sync_contact_hashes(viewer, ['ccc'])
        self.assertEqual(
            set(ContactHash.objects.filter(owner=viewer).values_list('phone_number_hash', flat=True)),
            {'ccc'},
        )

    def test_sync_contact_hashes_dedupes_and_ignores_blanks(self):
        viewer = self.create_user('sync-viewer2')

        count = sync_contact_hashes(viewer, ['aaa', 'aaa', '', 'bbb'])

        self.assertEqual(count, 2)
        self.assertEqual(ContactHash.objects.filter(owner=viewer).count(), 2)

    # ---------- get_contact_matched_users ----------

    def test_get_contact_matched_users_finds_matches_excluding_self(self):
        viewer = self.create_user('match-viewer1', phone='+919990000001')
        friend = self.create_user('match-friend1', phone='+919990000002')
        self.create_user('match-stranger1', phone='+919990000003')

        sync_contact_hashes(viewer, [hash_value('+919990000002'), hash_value('+919990000001')])

        matches = get_contact_matched_users(viewer)

        self.assertEqual([u.id for u in matches], [friend.id])

    def test_get_contact_matched_users_excludes_already_followed_and_blocked(self):
        viewer = self.create_user('match-viewer2', phone='+919990000010')
        already_following = self.create_user('match-following2', phone='+919990000011')
        blocked = self.create_user('match-blocked2', phone='+919990000012')
        create_or_update_follow(viewer, already_following)
        block_user(viewer, blocked)

        sync_contact_hashes(viewer, [
            hash_value('+919990000011'),
            hash_value('+919990000012'),
        ])

        self.assertEqual(get_contact_matched_users(viewer), [])

    # ---------- get_suggested_users ranking ----------

    def test_get_suggested_users_ranks_contact_match_above_mutual_follow(self):
        viewer = self.create_user('rank-viewer', phone='+919990000020')
        mutual_friend = self.create_user('rank-mutual', phone='+919990000021')
        contact_match = self.create_user('rank-contact', phone='+919990000022')
        # viewer follows mutual_friend, who in turn follows contact_match —
        # makes contact_match a second-degree (mutual-follow) suggestion too,
        # so this also proves the contact tier takes priority over it.
        create_or_update_follow(viewer, mutual_friend)
        create_or_update_follow(mutual_friend, contact_match)

        sync_contact_hashes(viewer, [hash_value('+919990000022')])

        suggestions = get_suggested_users(viewer, limit=10)

        self.assertEqual(suggestions[0].id, contact_match.id)

    # ---------- /api/users/sync-contacts/ view ----------

    def test_sync_contacts_view_returns_matches(self):
        viewer = self.create_user('view-viewer1', phone='+919990000030')
        friend = self.create_user('view-friend1', phone='+919990000031')

        response = self.call_authenticated(
            viewer, 'post', '/api/users/sync-contacts/',
            data={'hashes': [hash_value('+919990000031')]},
        )

        self.assertEqual(response.status_code, 200)
        users = response.json()['users']
        self.assertEqual(len(users), 1)
        self.assertEqual(users[0]['id'], friend.id)
        self.assertEqual(ContactHash.objects.filter(owner=viewer).count(), 1)

    def test_sync_contacts_view_requires_hashes_list(self):
        viewer = self.create_user('view-viewer2')

        response = self.call_authenticated(
            viewer, 'post', '/api/users/sync-contacts/', data={'hashes': 'not-a-list'},
        )

        self.assertEqual(response.status_code, 400)

    def test_sync_contacts_view_delete_clears_hashes(self):
        viewer = self.create_user('view-viewer3')
        sync_contact_hashes(viewer, ['aaa', 'bbb'])

        response = self.call_authenticated(viewer, 'delete', '/api/users/sync-contacts/')

        self.assertEqual(response.status_code, 200)
        self.assertEqual(ContactHash.objects.filter(owner=viewer).count(), 0)

    # ---------- /api/users/search/ contact-priority sort ----------

    def test_search_users_sorts_contact_matches_first(self):
        viewer = self.create_user('search-sort-viewer', phone='+919990000040')
        contact_match = self.create_user('search-sort-contact', phone='+919990000041')
        self.create_user('search-sort-stranger', phone='+919990000042')

        sync_contact_hashes(viewer, [hash_value('+919990000041')])

        response = self.call_authenticated(viewer, 'get', '/api/users/search/')

        self.assertEqual(response.status_code, 200)
        users = response.json()['users']
        # Alphabetically 'search-sort-contact' would sort before
        # 'search-sort-stranger' anyway, so this alone wouldn't prove the
        # contact tier is doing anything — the real proof is the next test.
        self.assertEqual(users[0]['id'], contact_match.id)

    def test_search_users_contact_match_sorts_before_alphabetically_earlier_stranger(self):
        viewer = self.create_user('search-sort-viewer2', phone='+919990000050')
        # Deliberately named to sort AFTER the stranger alphabetically, so
        # only the contact-priority tier (not username order) explains it
        # appearing first.
        contact_match = self.create_user('search-sort-zzz-contact', phone='+919990000051')
        User.objects.filter(id=contact_match.id).update(user_name='zzz_contact')
        stranger = self.create_user('search-sort-aaa-stranger', phone='+919990000052')
        User.objects.filter(id=stranger.id).update(user_name='aaa_stranger')

        sync_contact_hashes(viewer, [hash_value('+919990000051')])

        response = self.call_authenticated(viewer, 'get', '/api/users/search/')

        ids = [u['id'] for u in response.json()['users']]
        self.assertLess(ids.index(contact_match.id), ids.index(stranger.id))

    def test_search_users_includes_private_users(self):
        viewer = self.create_user('search-private-viewer')
        private_user = self.create_user('search-private-target', is_private=True)

        response = self.call_authenticated(viewer, 'get', '/api/users/search/')

        ids = [u['id'] for u in response.json()['users']]
        self.assertIn(private_user.id, ids)

    def test_search_users_is_paginated(self):
        viewer = self.create_user('search-page-viewer')
        for i in range(5):
            self.create_user(f'search-page-{i}')

        response = self.call_authenticated(
            viewer, 'get', '/api/users/search/?page_number=0&page_size=2',
        )

        body = response.json()
        self.assertEqual(len(body['users']), 2)
        self.assertEqual(body['control_data']['page_size'], 2)
        self.assertGreaterEqual(body['control_data']['max_page'], 2)


class CommonSeekPoolTests(TestCase):
    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated(self, user, method, path):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return getattr(self.client, method)(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_ranks_by_distinct_seeker_count(self):
        popular_seekers = [self.create_user(f'pool-popular-{i}') for i in range(3)]
        for seeker in popular_seekers:
            SeekRequest.objects.create(
                user=seeker, query_text='Air Fryer', normalized_query='air fryer', has_local_results=False,
            )
        rare_seeker = self.create_user('pool-rare')
        SeekRequest.objects.create(
            user=rare_seeker, query_text='Desk Lamp', normalized_query='desk lamp', has_local_results=False,
        )

        pool = get_common_seek_pool(limit=30)

        queries = [row['query_text'] for row in pool]
        self.assertLess(queries.index('Air Fryer'), queries.index('Desk Lamp'))
        by_query = {row['query_text']: row for row in pool}
        self.assertEqual(by_query['Air Fryer']['seeker_count'], 3)

    def test_prefers_representative_with_matched_product(self):
        product = Product.objects.create(product_title='Blender 3000')
        unmatched_seeker = self.create_user('pool-unmatched')
        matched_seeker = self.create_user('pool-matched')
        SeekRequest.objects.create(
            user=unmatched_seeker, query_text='blender', normalized_query='blender', has_local_results=False,
        )
        SeekRequest.objects.create(
            user=matched_seeker, query_text='Blender', normalized_query='blender', has_local_results=False,
            matched_product=product,
        )

        pool = get_common_seek_pool(limit=30)

        row = next(r for r in pool if r['query_text'] == 'Blender')
        self.assertEqual(row['matched_product_id'], product.id)

    def test_excludes_dismissed_seeks(self):
        seeker = self.create_user('pool-dismissed')
        SeekRequest.objects.create(
            user=seeker, query_text='Toaster', normalized_query='toaster', has_local_results=False,
            status='dismissed',
        )

        pool = get_common_seek_pool(limit=30)

        self.assertNotIn('toaster', [row['query_text'].lower() for row in pool])

    def test_common_seeks_view_returns_pool(self):
        viewer = self.create_user('pool-view-viewer')
        seeker = self.create_user('pool-view-seeker')
        SeekRequest.objects.create(
            user=seeker, query_text='Standing Desk', normalized_query='standing desk', has_local_results=False,
        )

        response = self.call_authenticated(viewer, 'get', '/api/seeks/common/')

        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertIn('seeks', body)
        row = next(r for r in body['seeks'] if r['query_text'] == 'Standing Desk')
        self.assertEqual(row['seeker_count'], 1)
        self.assertIn('matched_product_id', row)


class SuggestedUsersReviewedProductTierTests(TestCase):
    def create_user(self, suffix, phone=''):
        return User.objects.create(
            phone_number_hash=hash_value(phone) if phone else f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def create_review(self, user, product, rating=4):
        return Review.objects.create(user=user, product=product, rating=rating)

    def test_reviewer_of_matched_product_ranks_above_mutual_follow(self):
        viewer = self.create_user('rp-viewer')
        product = Product.objects.create(product_title='Espresso Machine')
        SeekRequest.objects.create(
            user=viewer, query_text='Espresso Machine', normalized_query='espresso machine',
            has_local_results=False, matched_product=product,
        )

        mutual_friend = self.create_user('rp-mutual-friend')
        mutual_suggestion = self.create_user('rp-mutual-suggestion')
        create_or_update_follow(viewer, mutual_friend)
        create_or_update_follow(mutual_friend, mutual_suggestion)

        reviewer = self.create_user('rp-reviewer')
        self.create_review(reviewer, product)

        suggestions = get_suggested_users(viewer, limit=10)
        ids = [u.id for u in suggestions]

        self.assertIn(reviewer.id, ids)
        self.assertLess(ids.index(reviewer.id), ids.index(mutual_suggestion.id))

    def test_contact_match_still_ranks_above_reviewer_tier(self):
        viewer = self.create_user('rp-cviewer', phone='+919990000060')
        product = Product.objects.create(product_title='Blender')
        SeekRequest.objects.create(
            user=viewer, query_text='Blender', normalized_query='blender',
            has_local_results=False, matched_product=product,
        )

        contact_match = self.create_user('rp-contact', phone='+919990000061')
        sync_contact_hashes(viewer, [hash_value('+919990000061')])

        reviewer = self.create_user('rp-reviewer2')
        self.create_review(reviewer, product)

        suggestions = get_suggested_users(viewer, limit=10)

        self.assertEqual(suggestions[0].id, contact_match.id)

    def test_seek_without_matched_product_contributes_nothing(self):
        viewer = self.create_user('rp-nomatch-viewer')
        SeekRequest.objects.create(
            user=viewer, query_text='Something vague', normalized_query='something vague',
            has_local_results=False,
        )
        unrelated_product = Product.objects.create(product_title='Unrelated Product')
        reviewer = self.create_user('rp-nomatch-reviewer')
        self.create_review(reviewer, unrelated_product)

        # If the reviewed-matching-product tier ran despite the seek having no
        # matched_product, `reviewer` would land in ranked_ids directly and show
        # up regardless of ordering. To isolate that (rather than relying on the
        # unrelated popularity-fallback tier happening not to pick them), fill
        # every remaining slot with newer decoy users so the popularity tier
        # alone can't possibly reach `reviewer` either.
        limit = 5
        for i in range(limit):
            self.create_user(f'rp-nomatch-decoy-{i}')

        suggestions = get_suggested_users(viewer, limit=limit)

        self.assertNotIn(reviewer.id, [u.id for u in suggestions])

    def test_excludes_already_followed_and_blocked_reviewers(self):
        viewer = self.create_user('rp-excl-viewer')
        product = Product.objects.create(product_title='Air Purifier')
        SeekRequest.objects.create(
            user=viewer, query_text='Air Purifier', normalized_query='air purifier',
            has_local_results=False, matched_product=product,
        )

        already_followed = self.create_user('rp-excl-followed')
        create_or_update_follow(viewer, already_followed)
        self.create_review(already_followed, product)

        blocked = self.create_user('rp-excl-blocked')
        block_user(viewer, blocked)
        self.create_review(blocked, product)

        suggestions = get_suggested_users(viewer, limit=10)
        ids = [u.id for u in suggestions]

        self.assertNotIn(already_followed.id, ids)
        self.assertNotIn(blocked.id, ids)

    def test_reviewer_of_multiple_matched_products_appears_once(self):
        viewer = self.create_user('rp-dedupe-viewer')
        product_a = Product.objects.create(product_title='Product A')
        product_b = Product.objects.create(product_title='Product B')
        SeekRequest.objects.create(
            user=viewer, query_text='Product A', normalized_query='product a',
            has_local_results=False, matched_product=product_a,
        )
        SeekRequest.objects.create(
            user=viewer, query_text='Product B', normalized_query='product b',
            has_local_results=False, matched_product=product_b,
        )

        reviewer = self.create_user('rp-dedupe-reviewer')
        self.create_review(reviewer, product_a)
        self.create_review(reviewer, product_b)

        suggestions = get_suggested_users(viewer, limit=10)

        self.assertEqual([u.id for u in suggestions].count(reviewer.id), 1)



class NotificationTests(TestCase):
    def create_user(self, suffix):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
        )

    def call_authenticated(self, user, method, path, data=None):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            client_method = getattr(self.client, method)
            if data is not None:
                return client_method(path, data=json.dumps(data), content_type='application/json', HTTP_AUTHORIZATION='Bearer faketoken')
            return client_method(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def test_new_review_notifies_followers_only(self):
        actor = self.create_user('notif-review-actor')
        follower = self.create_user('notif-review-follower')
        stranger = self.create_user('notif-review-stranger')
        create_or_update_follow(follower, actor)
        product = Product.objects.create(product_title='Air Fryer')

        response = self.call_authenticated(actor, 'post', '/api/reviews/', data={
            'product_id': product.id, 'rating': 4, 'review_text': 'Great',
        })

        self.assertEqual(response.status_code, 201)
        review = Review.objects.get(user=actor, product=product)
        self.assertTrue(
            Notification.objects.filter(
                recipient=follower, actor=actor, type='review_added', review=review,
            ).exists()
        )
        self.assertFalse(Notification.objects.filter(recipient=stranger).exists())
        # (The actor's own 'new_follower' row is from the follow, not the review.)
        self.assertFalse(Notification.objects.filter(recipient=actor).exclude(type='new_follower').exists())

    def test_editing_review_does_not_renotify(self):
        actor = self.create_user('notif-edit-actor')
        follower = self.create_user('notif-edit-follower')
        create_or_update_follow(follower, actor)
        product = Product.objects.create(product_title='Blender')

        self.call_authenticated(actor, 'post', '/api/reviews/', data={
            'product_id': product.id, 'rating': 3, 'review_text': 'Okay',
        })
        self.assertEqual(Notification.objects.filter(recipient=follower).count(), 1)

        # Re-submitting for the same (user, product) updates in place —
        # shouldn't create a second notification.
        response = self.call_authenticated(actor, 'post', '/api/reviews/', data={
            'product_id': product.id, 'rating': 5, 'review_text': 'Actually great',
        })

        self.assertEqual(response.status_code, 201)
        self.assertEqual(Notification.objects.filter(recipient=follower).count(), 1)

    def test_ask_posted_notifies_followers(self):
        actor = self.create_user('notif-ask-actor')
        follower = self.create_user('notif-ask-follower')
        create_or_update_follow(follower, actor)
        product = Product.objects.create(product_title='Standing Desk')

        response = self.call_authenticated(actor, 'post', f'/api/products/{product.id}/ask-review/')

        self.assertEqual(response.status_code, 200)
        self.assertTrue(response.json()['asked'])
        seek = SeekRequest.objects.get(user=actor, matched_product=product)
        self.assertTrue(
            Notification.objects.filter(
                recipient=follower, actor=actor, type='ask_posted', seek_request=seek,
            ).exists()
        )

    def test_mark_seek_asked_is_idempotent_about_notifying(self):
        actor = self.create_user('notif-idempotent-actor')
        follower = self.create_user('notif-idempotent-follower')
        create_or_update_follow(follower, actor)
        seek = SeekRequest.objects.create(
            user=actor, query_text='Desk Lamp', normalized_query='desk lamp',
        )

        mark_seek_asked(seek)
        mark_seek_asked(seek)  # calling again on the same, already-asked seek

        self.assertEqual(
            Notification.objects.filter(recipient=follower, type='ask_posted').count(), 1
        )

    def test_unread_count_and_mark_read(self):
        actor = self.create_user('notif-unread-actor')
        follower = self.create_user('notif-unread-follower')
        create_or_update_follow(follower, actor)
        product = Product.objects.create(product_title='Kettle')
        self.call_authenticated(actor, 'post', '/api/reviews/', data={
            'product_id': product.id, 'rating': 4,
        })

        count_response = self.call_authenticated(follower, 'get', '/api/notifications/unread-count/')
        self.assertEqual(count_response.json()['count'], 1)

        mark_response = self.call_authenticated(follower, 'post', '/api/notifications/mark-read/')
        self.assertEqual(mark_response.json()['marked'], 1)

        count_response = self.call_authenticated(follower, 'get', '/api/notifications/unread-count/')
        self.assertEqual(count_response.json()['count'], 0)

    def test_notifications_list_newest_first_with_actor_and_product(self):
        actor = self.create_user('notif-list-actor')
        follower = self.create_user('notif-list-follower')
        create_or_update_follow(follower, actor)
        product_a = Product.objects.create(product_title='First Product')
        product_b = Product.objects.create(product_title='Second Product')

        self.call_authenticated(actor, 'post', '/api/reviews/', data={'product_id': product_a.id, 'rating': 4})
        self.call_authenticated(actor, 'post', '/api/reviews/', data={'product_id': product_b.id, 'rating': 5})

        response = self.call_authenticated(follower, 'get', '/api/notifications/')

        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual(body['control_data']['current_page'], 0)
        notifications = body['notifications']
        self.assertEqual(len(notifications), 2)
        # Newest (product_b's review) first.
        self.assertEqual(notifications[0]['product_title'], 'Second Product')
        self.assertEqual(notifications[0]['actor_user_name'], actor.user_name)
        self.assertFalse(notifications[0]['read'])


class ProductRatingTests(TestCase):
    def create_user(self, suffix, **kwargs):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
            **kwargs,
        )

    def test_rating_tracks_review_create_update_and_delete(self):
        product = Product.objects.create(product_title='Kettle')
        alice = self.create_user('rating-alice')
        bob = self.create_user('rating-bob', is_private=True)

        Review.objects.create(user=alice, product=product, rating=4)
        review = Review.objects.create(user=bob, product=product, rating=5)
        product.refresh_from_db()
        self.assertEqual((product.average_rating, product.review_count), (4.5, 2))

        review.rating = 2
        review.save()
        product.refresh_from_db()
        self.assertEqual((product.average_rating, product.review_count), (3.0, 2))

        review.delete()
        product.refresh_from_db()
        self.assertEqual((product.average_rating, product.review_count), (4.0, 1))

    def test_rating_updates_when_reviewer_account_is_deleted(self):
        product = Product.objects.create(product_title='Toaster')
        alice = self.create_user('cascade-alice')
        Review.objects.create(user=alice, product=product, rating=3)

        alice.delete()
        product.refresh_from_db()
        self.assertEqual((product.average_rating, product.review_count), (None, 0))

    @override_settings(ADMIN_HELPER_API_KEY='test-key')
    def test_backfill_endpoint_populates_ratings(self):
        product = Product.objects.create(product_title='Mixer')
        empty = Product.objects.create(product_title='Unreviewed')
        alice = self.create_user('backfill-alice')
        Review.objects.create(user=alice, product=product, rating=4)
        # Simulate rows that predate the columns.
        Product.objects.update(average_rating=None, review_count=0)

        response = self.client.post(
            '/api/helper/backfill-product-ratings/', HTTP_X_ADMIN_KEY='test-key',
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()['updated'], 1)
        product.refresh_from_db()
        empty.refresh_from_db()
        self.assertEqual((product.average_rating, product.review_count), (4.0, 1))
        self.assertEqual((empty.average_rating, empty.review_count), (None, 0))

    def test_backfill_endpoint_requires_admin_key(self):
        response = self.client.post('/api/helper/backfill-product-ratings/')
        self.assertEqual(response.status_code, 403)


class GroupedProductCardsTests(TestCase):
    def create_user(self, suffix, **kwargs):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
            **kwargs,
        )

    def get_as(self, user, path):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return self.client.get(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def setUp(self):
        self.viewer = self.create_user('viewer')
        self.mohan = self.create_user('mohan', first_name='Mohan')
        self.priya = self.create_user('priya', first_name='Priya')
        self.gagana = self.create_user('gagana', first_name='Gagana', is_private=True)
        for friend in (self.mohan, self.priya):
            Follow.objects.create(follower=self.viewer, followee=friend, status='accepted')
        self.kettle = Product.objects.create(product_title='Steel Kettle')
        self.lamp = Product.objects.create(product_title='Desk Lamp')
        self.fan = Product.objects.create(product_title='Table Fan')
        Review.objects.create(user=self.viewer, product=self.kettle, rating=3)
        Review.objects.create(user=self.mohan, product=self.kettle, rating=4)
        Review.objects.create(user=self.gagana, product=self.kettle, rating=5)
        Review.objects.create(user=self.viewer, product=self.lamp, rating=2)
        Review.objects.create(user=self.gagana, product=self.fan, rating=5)

    def test_grouped_feed_has_one_card_per_product_naming_a_friend(self):
        response = self.get_as(self.viewer, '/api/feed/?group=product')

        cards = {c['product_id']: c for c in response.json()['products']}
        self.assertEqual(set(cards), {self.kettle.id, self.lamp.id})
        kettle = cards[self.kettle.id]
        # Followed reviewer named over the viewer; count/average cover everyone.
        self.assertEqual(kettle['reviewer_name'], 'Mohan')
        self.assertFalse(kettle['reviewer_is_self'])
        self.assertEqual(kettle['review_count'], 3)
        self.assertEqual(kettle['average_rating'], 4.0)
        self.assertNotIn('product_review', kettle)
        self.assertTrue(cards[self.lamp.id]['reviewer_is_self'])

    def test_ungrouped_feed_keeps_one_entry_per_review(self):
        response = self.get_as(self.viewer, '/api/feed/')
        self.assertEqual(len(response.json()['products']), 3)

    def test_community_feed_skips_products_the_circle_reviewed(self):
        response = self.get_as(self.viewer, '/api/feed/community/')

        products = response.json()['products']
        self.assertEqual([p['product_id'] for p in products], [self.fan.id])
        self.assertEqual(products[0]['average_rating'], 5.0)

    def test_grouped_search_dedupes_following_and_community(self):
        Review.objects.create(user=self.priya, product=self.kettle, rating=2)
        with patch('core.views.amazon_search_products', return_value=[]):
            response = self.get_as(self.viewer, '/api/search/?q=kettle&group=product')

        body = response.json()
        self.assertEqual([c['product_id'] for c in body['following']], [self.kettle.id])
        self.assertEqual(body['following'][0]['reviewer_name'], 'Priya')
        self.assertEqual(body['following'][0]['review_count'], 4)
        self.assertEqual(body['public'], [])

    def test_use_only_products_are_not_listed(self):
        used = Product.objects.create(product_title='Steel Bottle')
        community_used = Product.objects.create(product_title='Steel Tumbler')
        Review.objects.create(user=self.mohan, product=used, rating=None)
        Review.objects.create(user=self.gagana, product=community_used, rating=None)

        feed = self.get_as(self.viewer, '/api/feed/?group=product').json()
        community = self.get_as(self.viewer, '/api/feed/community/').json()
        with patch('core.views.amazon_search_products', return_value=[]):
            search = self.get_as(self.viewer, '/api/search/?q=steel&group=product').json()

        hidden = {used.id, community_used.id}
        self.assertFalse(hidden & {c['product_id'] for c in feed['products']})
        self.assertFalse(hidden & {c['product_id'] for c in community['products']})
        self.assertEqual([c['product_id'] for c in search['following']], [self.kettle.id])
        self.assertEqual(search['public'], [])


class UseMarkVisibilityTests(TestCase):
    """A public account's real reviews are for everyone; its bare "I use
    this" marks only for its accepted followers (and itself)."""

    def create_user(self, suffix, **kwargs):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
            **kwargs,
        )

    def get_as(self, user, path):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return self.client.get(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def setUp(self):
        self.mohan = self.create_user('mohan', first_name='Mohan')
        self.madhu = self.create_user('madhu', first_name='Madhu')
        self.fan = self.create_user('fan', first_name='Fan')
        Follow.objects.create(follower=self.fan, followee=self.mohan, status='accepted')
        self.reviewed = Review.objects.create(
            user=self.mohan, product=Product.objects.create(product_title='Kettle'), rating=4,
        )
        self.used = Review.objects.create(
            user=self.mohan, product=Product.objects.create(product_title='Lamp'), rating=None,
        )

    def profile_ids(self, viewer):
        body = self.get_as(viewer, f'/api/reviews/?user_id={self.mohan.id}').json()
        return {int(p['id']) for p in body['products']}, body['total_products']

    def test_non_follower_sees_only_real_reviews(self):
        self.assertEqual(self.profile_ids(self.madhu), ({self.reviewed.id}, 1))
        profile = self.get_as(self.madhu, f'/api/users/{self.mohan.id}/').json()
        self.assertEqual(profile['products_count'], 1)
        self.assertEqual(self.get_as(self.madhu, f'/api/reviews/{self.used.id}/').status_code, 404)
        self.assertEqual(self.get_as(self.madhu, f'/api/reviews/{self.reviewed.id}/').status_code, 200)

    def test_follower_and_owner_see_use_marks_too(self):
        both = ({self.reviewed.id, self.used.id}, 2)
        self.assertEqual(self.profile_ids(self.fan), both)
        self.assertEqual(self.profile_ids(self.mohan), both)
        profile = self.get_as(self.fan, f'/api/users/{self.mohan.id}/').json()
        self.assertEqual(profile['products_count'], 2)
        self.assertEqual(self.get_as(self.fan, f'/api/reviews/{self.used.id}/').status_code, 200)


class UserSeeksTests(TestCase):
    def create_user(self, suffix, **kwargs):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
            **kwargs,
        )

    def get_as(self, user, path):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return self.client.get(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def setUp(self):
        self.viewer = self.create_user('viewer')
        self.priya = self.create_user('priya', first_name='Priya')
        self.gagana = self.create_user('gagana', is_private=True)
        self.kettle = Product.objects.create(product_title='Steel Kettle')
        SeekRequest.objects.create(
            user=self.priya, query_text='kettle', normalized_query='kettle',
            matched_product=self.kettle, asked_publicly=True,
        )
        # Explicit asks are listed, answered (resolved) ones included; ones
        # never asked publicly, or cancelled, are not.
        SeekRequest.objects.create(user=self.priya, query_text='lamp', normalized_query='lamp')
        SeekRequest.objects.create(
            user=self.priya, query_text='fan', normalized_query='fan',
            asked_publicly=True, status='resolved',
        )
        SeekRequest.objects.create(
            user=self.priya, query_text='heater', normalized_query='heater',
            asked_publicly=True, status='dismissed',
        )
        SeekRequest.objects.create(
            user=self.gagana, query_text='mixer', normalized_query='mixer', asked_publicly=True,
        )

    def test_lists_open_and_answered_public_asks(self):
        response = self.get_as(self.viewer, f'/api/users/{self.priya.id}/seeks/')

        seeks = {s['query_text']: s for s in response.json()['seeks']}
        self.assertEqual(set(seeks), {'kettle', 'fan'})
        self.assertEqual(seeks['kettle']['seeker_display_name'], 'Priya')
        self.assertEqual(seeks['kettle']['matched_product_id'], self.kettle.id)

    def test_private_account_hides_asks_until_followed(self):
        path = f'/api/users/{self.gagana.id}/seeks/'
        self.assertEqual(self.get_as(self.viewer, path).status_code, 403)

        Follow.objects.create(follower=self.viewer, followee=self.gagana, status='accepted')
        seeks = self.get_as(self.viewer, path).json()['seeks']
        self.assertEqual([s['query_text'] for s in seeks], ['mixer'])


class PublicGuestEndpointsTests(TestCase):
    """The logged-out /public/ endpoints: no token needed, only public
    accounts' reviews ever surface, and no OpenAI/Amazon calls or seeks."""

    def setUp(self):
        cache.clear()
        self.public_user = self.create_user('guest-public', first_name='Ananya')
        self.private_user = self.create_user('guest-private', is_private=True, first_name='Secret')

    def tearDown(self):
        cache.clear()

    def create_user(self, suffix, is_private=False, first_name=''):
        return User.objects.create(
            phone_number_hash=f'hash-{suffix}',
            user_id=f'user-{suffix}',
            user_name=f'user_{suffix}',
            first_name=first_name,
            is_private=is_private,
        )

    def test_feed_is_public_and_excludes_private_only_products(self):
        shared = Product.objects.create(product_title='Air Fryer')
        private_only = Product.objects.create(product_title='Hidden Kettle')
        Review.objects.create(user=self.public_user, product=shared, rating=5, review_text='Crisp')
        Review.objects.create(user=self.private_user, product=private_only, rating=4, review_text='Fine')

        response = self.client.get('/api/public/feed/')

        self.assertEqual(response.status_code, 200)
        ids = [p['product_id'] for p in response.json()['products']]
        self.assertEqual(ids, [shared.id])

    def test_use_only_marks_are_hidden_from_guests(self):
        reviewed = Product.objects.create(product_title='Blender Pro')
        used_only = Product.objects.create(product_title='Blender Lite')
        Review.objects.create(user=self.public_user, product=reviewed, rating=5, review_text='Smooth')
        Review.objects.create(user=self.public_user, product=used_only, rating=None)
        other = self.create_user('guest-user-mark', first_name='Ravi')
        Review.objects.create(user=other, product=reviewed, rating=None)

        feed = self.client.get('/api/public/feed/').json()
        search = self.client.get('/api/public/search/?q=blender').json()
        preview = self.client.get(f'/api/public/products/{reviewed.id}/').json()

        self.assertEqual([p['product_id'] for p in feed['products']], [reviewed.id])
        self.assertEqual([p['product_id'] for p in search['products']], [reviewed.id])
        self.assertEqual([r['review_text'] for r in preview['reviews']], ['Smooth'])
        self.assertEqual(preview['locked_count'], 0)

    def test_feed_stops_after_max_pages(self):
        for i in range(5):
            product = Product.objects.create(product_title=f'Product {i}')
            Review.objects.create(user=self.public_user, product=product, rating=4)

        third = self.client.get('/api/public/feed/?page_number=2&page_size=1').json()
        fourth = self.client.get('/api/public/feed/?page_number=3&page_size=1').json()

        self.assertEqual(len(third['products']), 1)
        self.assertFalse(third['has_more'])
        self.assertEqual(fourth['products'], [])

    def test_product_preview_shows_newest_public_reviews_and_locks_the_rest(self):
        product = Product.objects.create(product_title='Headphones')
        others = [self.create_user(f'guest-extra-{i}', first_name=f'Extra{i}') for i in range(3)]
        for i, user in enumerate(others):
            Review.objects.create(user=user, product=product, rating=4, review_text=f'public {i}')
        Review.objects.create(user=self.private_user, product=product, rating=1, review_text='private words')

        response = self.client.get(f'/api/public/products/{product.id}/')

        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual([r['review_text'] for r in body['reviews']], ['public 2'])
        self.assertEqual(body['locked_count'], 3)
        self.assertNotIn('private words', response.content.decode())
        self.assertNotIn('Secret', response.content.decode())
        for review in body['reviews']:
            self.assertNotIn('owner_id', review)
            self.assertNotIn('owner_user_name', review)

    def test_product_preview_404s_for_unknown_product(self):
        response = self.client.get('/api/public/products/999999/')
        self.assertEqual(response.status_code, 404)

    def test_ai_summary_returns_full_cached_summary_without_calling_openai(self):
        product = Product.objects.create(product_title='Mixer')
        ProductAiSummary.objects.create(
            product=product,
            community_summary='Members love it.',
            internet_summary={
                'overall_rating': '4.2/5',
                'expert_verdict': 'Solid.',
                'ecommerce_ratings': 'Amazon 4.2',
                'pros': 'Powerful motor',
                'cons': 'Loud',
            },
        )

        with patch('core.healper.openai_summarize_community_reviews') as mock_community, \
             patch('core.healper.openai_web_review_summary') as mock_internet:
            response = self.client.get(f'/api/public/products/{product.id}/ai-summary/')

        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual(body['community_summary'], 'Members love it.')
        self.assertEqual(body['internet_summary']['overall_rating'], '4.2/5')
        self.assertEqual(body['internet_summary']['pros'], 'Powerful motor')
        self.assertFalse(body['community_refresh_available'])
        self.assertFalse(body['internet_refresh_available'])
        mock_community.assert_not_called()
        mock_internet.assert_not_called()

    def test_ai_summary_is_empty_and_not_generated_when_nothing_cached(self):
        product = Product.objects.create(product_title='Kettle')

        with patch('core.healper.openai_web_review_summary') as mock_internet:
            response = self.client.get(f'/api/public/products/{product.id}/ai-summary/')

        body = response.json()
        self.assertEqual(body['community_summary'], '')
        self.assertEqual(body['internet_summary'], {})
        mock_internet.assert_not_called()
        self.assertFalse(ProductAiSummary.objects.filter(product=product).exists())

    def test_search_matches_public_reviews_only_and_skips_amazon_and_seeks(self):
        public_match = Product.objects.create(product_title='Philips Air Fryer')
        private_match = Product.objects.create(product_title='Inalsa Air Fryer')
        Review.objects.create(user=self.public_user, product=public_match, rating=4)
        Review.objects.create(user=self.private_user, product=private_match, rating=4)

        with patch('core.views.amazon_search_products') as mock_amazon:
            response = self.client.get('/api/public/search/?q=airfryer')

        self.assertEqual(response.status_code, 200)
        self.assertEqual([p['product_id'] for p in response.json()['products']], [public_match.id])
        mock_amazon.assert_not_called()
        self.assertFalse(SeekRequest.objects.exists())

    def test_rate_limit_returns_429_after_limit(self):
        for _ in range(60):
            self.assertEqual(self.client.get('/api/public/feed/', REMOTE_ADDR='10.0.0.9').status_code, 200)

        self.assertEqual(self.client.get('/api/public/feed/', REMOTE_ADDR='10.0.0.9').status_code, 429)
        self.assertEqual(self.client.get('/api/public/feed/', REMOTE_ADDR='10.0.0.10').status_code, 200)


@override_settings(FLIPKART_AFFILIATE_ID='aff-id', FLIPKART_AFFILIATE_TOKEN='aff-token')
class FlipkartTests(TestCase):
    """Flipkart Affiliate API client and its use alongside Amazon search.
    All HTTP is mocked."""

    @staticmethod
    def _base(pid, title, description='', url=''):
        return {
            'productId': pid,
            'title': title,
            'productDescription': description,
            'imageUrls': {'400x400': f'https://img/{pid}/400.jpeg?q=90', '800x800': f'https://img/{pid}/800.jpeg?q=90'},
            'productUrl': url or f'https://www.flipkart.com/x/p/itm1?pid={pid}&affid=aff-id',
        }

    @staticmethod
    def _response(payload):
        response = MagicMock(status_code=200)
        response.json.return_value = payload
        response.raise_for_status.return_value = None
        return response

    def call_authenticated(self, user, method, path, data=None):
        user_info = {'user_id': user.user_id, 'phone_number': f'+{user.user_id}'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            if data is not None:
                return getattr(self.client, method)(
                    path, data=json.dumps(data), content_type='application/json', HTTP_AUTHORIZATION='Bearer faketoken',
                )
            return getattr(self.client, method)(path, HTTP_AUTHORIZATION='Bearer faketoken')

    def setUp(self):
        self.user = User.objects.create(phone_number_hash='hash-fk', user_id='user-fk', user_name='user_fk')

    def test_search_normalizes_and_collapses_colour_variants(self):
        payload = {'products': [
            {'productBaseInfoV1': self._base('PID1', 'boAt Airdopes Alpha(Deep Blue, In the Ear)')},
            {'productBaseInfoV1': self._base('PID2', 'boAt Airdopes Alpha(Black, In the Ear)')},
            {'productBaseInfoV1': self._base('PID3', 'boAt Rockerz 255')},
        ]}
        with patch('core.integrations.requests.get', return_value=self._response(payload)) as get:
            results = integrations.flipkart_search_products('boat earphones')

        self.assertEqual([r['asin'] for r in results], ['PID1', 'PID3'])
        self.assertEqual(results[0]['source'], 'flipkart')
        self.assertEqual(results[0]['image'], 'https://img/PID1/400.jpeg?q=90')
        headers = get.call_args.kwargs['headers']
        self.assertEqual(headers, {'Fk-Affiliate-Id': 'aff-id', 'Fk-Affiliate-Token': 'aff-token'})

    @override_settings(FLIPKART_AFFILIATE_TOKEN='')
    def test_unconfigured_flipkart_makes_no_calls(self):
        with patch('core.integrations.requests.get') as get:
            self.assertEqual(integrations.flipkart_search_products('x'), [])
            self.assertIsNone(integrations.flipkart_product_details('PID1'))
        get.assert_not_called()

    def test_details_fall_back_to_key_specs_and_strip_bad_characters(self):
        payload = {
            'productBaseInfoV1': self._base('PID1', 'boAt�s Airdopes'),
            'categorySpecificInfoV1': {'keySpecs': ['With Mic:Yes', '40 hours Playtime.']},
        }
        with patch('core.integrations.requests.get', return_value=self._response(payload)):
            product = integrations.flipkart_product_details('PID1')

        self.assertEqual(product['source'], 'flipkart')
        self.assertEqual(product['external_id'], 'PID1')
        self.assertEqual(product['title'], 'boAts Airdopes')
        self.assertEqual(product['description'], 'With Mic:Yes. 40 hours Playtime')
        self.assertEqual(product['image'], 'https://img/PID1/800.jpeg?q=90')

    def test_scrape_by_url_reads_pid_from_product_link(self):
        payload = {'productBaseInfoV1': self._base('ACCH9K5BHNFZQGFZ', 'boAt Airdopes')}
        url = 'https://www.flipkart.com/boat-airdopes/p/itmd6b839c49e815?pid=ACCH9K5BHNFZQGFZ&lid=x'
        with patch('core.integrations.requests.get', return_value=self._response(payload)) as get:
            result = integrations.flipkart_scrape_by_url(url)

        self.assertEqual(result['type'], 'detailed')
        self.assertEqual(result['product']['external_id'], 'ACCH9K5BHNFZQGFZ')
        self.assertEqual(get.call_args.kwargs['params'], {'id': 'ACCH9K5BHNFZQGFZ'})

    def test_scrape_by_url_follows_share_links(self):
        payload = {'productBaseInfoV1': self._base('PIDSHARE12', 'Shared thing')}
        with patch('core.integrations._resolve_redirect', return_value='https://www.flipkart.com/x/p/itm1?pid=PIDSHARE12'), \
                patch('core.integrations.requests.get', return_value=self._response(payload)):
            result = integrations.flipkart_scrape_by_url('https://dl.flipkart.com/s/abc123')

        self.assertEqual(result['product']['external_id'], 'PIDSHARE12')

    def test_scrape_by_url_ignores_other_sites(self):
        with patch('core.integrations.requests.get') as get:
            self.assertIsNone(integrations.flipkart_scrape_by_url('https://www.amazon.in/dp/B0ABCDEFGH?pid=ACCH9K5BHNFZQGFZ'))
        get.assert_not_called()

    def test_search_view_mixes_stores_unless_amazon_only(self):
        amazon = [{'asin': 'B01', 'title': 'A1', 'image': ''}, {'asin': 'B02', 'title': 'A2', 'image': ''}]
        flipkart = [{'source': 'flipkart', 'asin': 'F01', 'title': 'F1', 'image': ''}]
        with patch('core.views.amazon_search_products', return_value=amazon), \
                patch('core.views.flipkart_search_products', return_value=flipkart) as fk:
            amazon_only = self.call_authenticated(self.user, 'get', '/api/products/search/?q=x&sources=amazon').json()['products']
            mixed = self.call_authenticated(self.user, 'get', '/api/products/search/?q=x&sources=amazon,flipkart').json()['products']
            page2 = self.call_authenticated(self.user, 'get', '/api/products/search/?q=x&sources=amazon,flipkart&page=2').json()['products']

        self.assertEqual([p['asin'] for p in amazon_only], ['B01', 'B02'])
        self.assertEqual([(p['source'], p['asin']) for p in mixed], [('amazon', 'B01'), ('flipkart', 'F01'), ('amazon', 'B02')])
        self.assertEqual([p['asin'] for p in page2], ['B01', 'B02'])
        fk.assert_called_once()

    def test_search_view_still_returns_flipkart_when_amazon_fails(self):
        flipkart = [{'source': 'flipkart', 'asin': 'F01', 'title': 'F1', 'image': ''}]
        with patch('core.views.amazon_search_products', side_effect=requests.ConnectionError), \
                patch('core.views.flipkart_search_products', return_value=flipkart):
            response = self.call_authenticated(self.user, 'get', '/api/products/search/?q=x&sources=amazon,flipkart')

        self.assertEqual(response.status_code, 200)
        self.assertEqual([p['asin'] for p in response.json()['products']], ['F01'])

    def test_search_by_url_resolves_flipkart_links(self):
        detailed = {'type': 'detailed', 'product': {'source': 'flipkart', 'external_id': 'PID1', 'title': 'T'}}
        with patch('core.views.flipkart_scrape_by_url', return_value=detailed), \
                patch('core.views.amazon_scrape_by_url') as amazon:
            response = self.call_authenticated(
                self.user, 'get', '/api/products/search-by-url/?url=https://www.flipkart.com/x/p/itm1?pid=PID1',
            )

        self.assertEqual(response.json(), detailed)
        amazon.assert_not_called()

    def test_review_for_flipkart_product_dedupes_by_pid(self):
        detail = {
            'source': 'flipkart', 'external_id': 'PID1', 'title': 'boAt Airdopes',
            'description': '', 'category': '', 'image': '', 'link': 'https://www.flipkart.com/x?pid=PID1',
        }
        other = User.objects.create(phone_number_hash='hash-fk2', user_id='user-fk2', user_name='user_fk2')
        with patch('core.views.flipkart_product_details', return_value=detail):
            for user in (self.user, other):
                response = self.call_authenticated(user, 'post', '/api/reviews/', {
                    'source': 'flipkart', 'external_id': 'PID1', 'rating': 4, 'review_text': 'good',
                })
                self.assertEqual(response.status_code, 201)

        product = Product.objects.get()
        self.assertEqual((product.source, product.external_id), ('flipkart', 'PID1'))
        self.assertEqual(product.reviews.count(), 2)


class InContactsFlagTests(TestCase):
    """`in_contacts` on user summaries: set only for people whose number is
    in the viewer's own synced contacts."""

    def setUp(self):
        self.viewer = User.objects.create(phone_number_hash='hash-viewer', user_id='u-viewer', user_name='viewer')
        self.friend = User.objects.create(phone_number_hash='hash-friend', user_id='u-friend', user_name='friend')
        self.stranger = User.objects.create(phone_number_hash='hash-stranger', user_id='u-stranger', user_name='stranger')
        ContactHash.objects.create(owner=self.viewer, phone_number_hash='hash-friend')
        # The stranger has the viewer in *their* contacts — that alone mustn't count.
        ContactHash.objects.create(owner=self.stranger, phone_number_hash='hash-viewer')

    def get(self, path):
        user_info = {'user_id': self.viewer.user_id, 'phone_number': '+1'}
        with patch('core.decorators.verify_firebase_token', return_value=user_info):
            return self.client.get(path, HTTP_AUTHORIZATION='Bearer faketoken').json()

    def test_suggestions_flag_contacts(self):
        users = {u['user_name']: u['in_contacts'] for u in self.get('/api/users/suggestions/?limit=10')['users']}
        self.assertIs(users['friend'], True)
        self.assertIs(users.get('stranger', False), False)

    def test_profile_flags_contacts(self):
        self.assertIs(self.get(f'/api/users/{self.friend.id}/')['in_contacts'], True)
        self.assertIs(self.get(f'/api/users/{self.stranger.id}/')['in_contacts'], False)
        self.assertIs(self.get(f'/api/users/{self.viewer.id}/')['in_contacts'], False)


@override_settings(ADMIN_HELPER_API_KEY='test-key')
class DataTransferTests(TestCase):
    def setUp(self):
        from django.contrib.auth.models import Group, Permission
        from django.contrib.auth.models import User as AuthUser

        # Burn some ids first so exported ids aren't just 1, 2, 3...
        burned = User.objects.create(phone_number_hash='h-x', user_id='u-x', user_name='x')
        burned.delete()

        self.alice = User.objects.create(phone_number_hash='h-a', user_id='u-a', user_name='alice')
        self.bob = User.objects.create(
            phone_number_hash='h-b', user_id='u-b', user_name='bob', is_private=True,
            profile_photo='profile_photos/bob.jpg',
        )
        Follow.objects.create(follower=self.alice, followee=self.bob, status='pending')
        self.product = Product.objects.create(product_title='Kettle', product_photo='product_photos/k.jpg')
        self.review = Review.objects.create(user=self.bob, product=self.product, rating=4, review_text='Nice')
        Like.objects.create(user=self.alice, review=self.review)
        self.seek = SeekRequest.objects.create(
            user=self.alice, query_text='kettle', normalized_query='kettle',
            matched_product=self.product, resolved_by_review=self.review, status='resolved',
        )
        Notification.objects.create(
            recipient=self.alice, actor=self.bob, type='ask_answered',
            review=self.review, seek_request=self.seek,
        )
        ProductAiSummary.objects.create(product=self.product, internet_summary={'pros': ['fast']})
        AppConfig.load()
        # Backdate a timestamp to check auto_now_add values survive.
        self.old_created = timezone.now() - timedelta(days=400)
        User.objects.filter(pk=self.alice.pk).update(created_at=self.old_created)

        group = Group.objects.create(name='moderators')
        group.permissions.add(Permission.objects.get(codename='change_review'))
        admin = AuthUser.objects.create_superuser('admin', 'a@example.com', 'pw')
        admin.groups.add(group)

    def export(self):
        response = self.client.get('/api/helper/export-data/', HTTP_X_ADMIN_KEY='test-key')
        self.assertEqual(response.status_code, 200)
        return response.json()

    def import_payload(self, payload, query=''):
        return self.client.post(
            f'/api/helper/import-data/{query}', data=json.dumps(payload),
            content_type='application/json', HTTP_X_ADMIN_KEY='test-key',
        )

    def snapshot(self):
        from .data_transfer import exported_models
        return {
            model._meta.label_lower: list(model._base_manager.order_by('pk').values())
            for model in exported_models()
        }

    def test_round_trip_restores_rows_ids_and_relations_exactly(self):
        from django.contrib.auth.models import User as AuthUser

        before = self.snapshot()
        payload = self.export()
        self.assertEqual(payload['counts']['core.user'], 2)

        response = self.import_payload(payload, '?replace=true')

        self.assertEqual(response.status_code, 200, response.content)
        self.assertEqual(response.json()['mismatched'], {})
        self.assertEqual(self.snapshot(), before)
        alice = User.objects.get(pk=self.alice.pk)
        self.assertEqual(alice.created_at, self.old_created)
        seek = SeekRequest.objects.get(pk=self.seek.pk)
        self.assertEqual(
            (seek.matched_product_id, seek.resolved_by_review_id), (self.product.pk, self.review.pk),
        )
        admin = AuthUser.objects.get(username='admin')
        self.assertTrue(admin.check_password('pw'))
        self.assertTrue(admin.has_perm('core.change_review'))
        # New rows still get fresh ids after explicit-id inserts.
        new_user = User.objects.create(phone_number_hash='h-c', user_id='u-c', user_name='carol')
        self.assertGreater(new_user.pk, self.bob.pk)

    def test_import_into_empty_database(self):
        from .data_transfer import exported_models

        before = self.snapshot()
        payload = self.export()
        for model in reversed(exported_models()):
            model._base_manager.all().delete()

        response = self.import_payload(payload)

        self.assertEqual(response.status_code, 200, response.content)
        self.assertEqual(self.snapshot(), before)

    def test_import_refuses_non_empty_target_without_replace(self):
        response = self.import_payload(self.export())

        self.assertEqual(response.status_code, 400)
        self.assertIn('replace=true', response.json()['error'])

    def test_import_refuses_migration_mismatch(self):
        payload = self.export()
        payload['migrations']['core'] = '0001_initial'

        response = self.import_payload(payload, '?replace=true')

        self.assertEqual(response.status_code, 400)
        self.assertEqual(User.objects.count(), 2)

    def test_import_accepts_multipart_file(self):
        from django.core.files.uploadedfile import SimpleUploadedFile

        upload = SimpleUploadedFile('export.json', json.dumps(self.export()).encode())
        response = self.client.post(
            '/api/helper/import-data/?replace=true', {'file': upload}, HTTP_X_ADMIN_KEY='test-key',
        )

        self.assertEqual(response.status_code, 200, response.content)

    @override_settings(ADMIN_HELPER_API_KEY='')
    def test_endpoints_disabled_without_admin_key(self):
        self.assertEqual(self.client.get('/api/helper/export-data/').status_code, 403)
        self.assertEqual(self.client.post('/api/helper/import-data/').status_code, 403)
