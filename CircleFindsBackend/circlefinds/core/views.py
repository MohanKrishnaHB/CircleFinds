"""
Simple function-based views to satisfy your API spec. No viewsets.
Note: these views are intentionally straightforward; add pagination, filtering and robust error handling as needed.
"""
import json
import jwt
from datetime import datetime, timedelta
from django.http import JsonResponse, HttpResponseBadRequest, HttpResponseNotAllowed, HttpResponse, HttpResponseForbidden
from django.views.decorators.csrf import csrf_exempt
from django.conf import settings
from django.utils import timezone
from django.core.cache import cache

from django.contrib.admin.views.decorators import staff_member_required
from django.shortcuts import get_object_or_404, redirect, render
from django import forms
from django.core.validators import MaxValueValidator

from .decorators import admin_api_required, firebase_auth_required, firebase_user_required, public_rate_limit
from .firebase_client import init_firebase, verify_firebase_token
from .models import User, Follow, Product, Review, SeekRequest, Feedback, Report, Block, ContactHash, AppConfig, Notification, DeviceToken, NotificationSettings
from .push import mark_push_opened, run_push_jobs, send_test_push
from .serializers import UserSerializer, USERNAME_PATTERN, USERNAME_FORMAT_HINT
from django.core.paginator import Paginator
from django.db.models import Avg, Case, Count, IntegerField, Max, Q, Value, When

from rest_framework.parsers import MultiPartParser, FormParser
from rest_framework.decorators import api_view, parser_classes

from django.core.exceptions import RequestDataTooBig, ValidationError
from .data_transfer import DataImportError, ExportJSONEncoder, export_data, import_data
from phonenumbers import region_code_for_country_code
from .healper import (
    hash_value,
    find_or_create_product,
    can_user_view_review,
    can_see_use_marks,
    can_user_view_profile_content,
    get_feed_queryset,
    get_following_ids,
    get_blocked_user_ids,
    get_search_sections,
    get_product_suggestions,
    get_product_reviews_grouped,
    get_product_seekers,
    get_product_community_seeker_count,
    get_seekers_by_product,
    get_sought_after_product_ids,
    toggle_product_ask,
    toggle_product_use,
    create_or_update_follow,
    remove_follow,
    respond_to_follow_request,
    get_suggested_users,
    sync_contact_hashes,
    get_contact_matched_users,
    get_contact_matched_user_ids,
    log_or_touch_seek,
    resolve_seeks_for_review,
    notify_review_added,
    get_grouped_seeks_for_followers,
    get_common_seek_pool,
    mark_seek_asked,
    block_user,
    unblock_user,
    toggle_like,
    get_product_ai_summary,
    get_public_reviews_queryset,
    get_public_product_rows,
    get_public_search_queryset,
    get_public_product_preview_reviews,
    get_cached_product_ai_summary,
    force_refresh_product_ai_summary,
)
from .integrations import (
    get_link_metadata,
    amazon_search_products,
    amazon_product_details,
    amazon_scrape_by_url,
    flipkart_search_products,
    flipkart_product_details,
    flipkart_scrape_by_url,
    extract_first_url,
)
from concurrent.futures import ThreadPoolExecutor
import requests
from django.core.files.base import ContentFile
from django.core.files.storage import default_storage
import os
import uuid


def _review_dict(review):
    product = review.product
    owner = review.user
    owner_full_name = f"{owner.first_name or ''} {owner.last_name or ''}".strip()
    return {
        'id': review.id,
        'product_id': product.id,
        'product_title': product.product_title,
        'product_description': product.product_description,
        'category': product.category,
        'product_link': product.product_link,
        'product_photo': product.product_photo.url if product.product_photo and hasattr(product.product_photo, 'url') else '',
        'product_rating': review.rating,
        'product_review': review.review_text,
        'referral_info': review.referral_info,
        'owner_id': owner.id,
        'owner_user_name': owner.user_name,
        'owner_name': owner_full_name if owner_full_name else owner.user_name,
        'owner_profile_photo': owner.profile_photo.url if owner.profile_photo and hasattr(owner.profile_photo, 'url') else '',
        'profile_link': f"/users/{owner.user_name}/",
        'created_at': review.created_at.isoformat(),
    }


def _product_card_dict(product, review_count=None):
    """One product card for the Home/Search grids — the product plus its
    overall rating across every review on CircleFinds, never any single
    review's text. `review_count` is a fallback for products whose stored
    count hasn't been backfilled yet."""
    return {
        'product_id': product.id,
        'product_title': product.product_title,
        'product_photo': product.product_photo.url if product.product_photo and hasattr(product.product_photo, 'url') else '',
        'product_link': product.product_link,
        'review_count': product.review_count or review_count or 0,
        'average_rating': product.average_rating,
    }


def _friend_product_cards(viewer, reviews_qs):
    """Collapses the viewer's own + followed accounts' reviews to one card
    per product, most recently reviewed first, naming one reviewer: the
    latest followed account to review it, else the viewer themselves. The
    app shows that as "Priya and 3 others" using the overall review_count."""
    reviews = list(reviews_qs.select_related('user', 'product').order_by('-created_at'))
    cards = {}
    for review in reviews:
        card = cards.get(review.product_id)
        is_self = review.user_id == viewer.id
        if card is None:
            card = cards[review.product_id] = {
                **_product_card_dict(review.product),
                '_reviewer': review.user,
                '_count': 0,
            }
        elif card['_reviewer'].id == viewer.id and not is_self:
            card['_reviewer'] = review.user
        card['_count'] += 1
    items = []
    for card in cards.values():
        reviewer = card.pop('_reviewer')
        count = card.pop('_count')
        full_name = f"{reviewer.first_name or ''} {reviewer.last_name or ''}".strip()
        card['review_count'] = card['review_count'] or count
        card['reviewer_id'] = reviewer.id
        card['reviewer_name'] = full_name or reviewer.user_name
        card['reviewer_is_self'] = reviewer.id == viewer.id
        items.append(card)
    return items


def _matched_product_fields(seek):
    """Shared by _seek_dict and my_seeks_view — the product a seek is
    anchored to (via 'Ask Review' on its detail page), if any."""
    product = seek.matched_product
    if not product:
        return {
            'matched_product_id': None,
            'matched_product_title': None,
            'matched_product_photo': None,
            'matched_product_link': None,
        }
    return {
        'matched_product_id': product.id,
        'matched_product_title': product.product_title,
        'matched_product_photo': product.product_photo.url if product.product_photo and hasattr(product.product_photo, 'url') else '',
        'matched_product_link': product.product_link,
    }


def _seek_dict(seek):
    attributed = seek.asked_publicly
    return {
        'id': seek.id,
        'attributed': attributed,
        'seeker_user_id': seek.user_id if attributed else None,
        'seeker_user_name': seek.user.user_name if attributed else None,
        'seeker_display_name': f'{seek.user.first_name} {seek.user.last_name}'.strip() if attributed else None,
        'seeker_profile_photo': (seek.user.profile_photo.url if seek.user.profile_photo else '') if attributed else None,
        'query_text': seek.query_text,
        'created_at': seek.created_at.isoformat(),
        **_matched_product_fields(seek),
    }


def _review_summary_dict(review, viewer):
    """Lighter review dict for the grouped product-reviews list — reviewer + rating/text only."""
    owner = review.user
    owner_full_name = f"{owner.first_name or ''}".strip()
    return {
        'id': review.id,
        'rating': review.rating,
        'review_text': review.review_text,
        'referral_info': review.referral_info,
        'created_at': review.created_at.isoformat(),
        'owner_id': owner.id,
        'owner_user_name': owner.user_name,
        'owner_name': owner_full_name if owner_full_name else owner.user_name,
        'owner_profile_photo': owner.profile_photo.url if owner.profile_photo and hasattr(owner.profile_photo, 'url') else '',
        'like_count': review.likes.count(),
        'liked_by_viewer': review.likes.filter(user=viewer).exists(),
    }


def _public_user_dict(target, viewer):
    """Profile summary + follow relationship as seen by `viewer`."""
    follow_status = None
    follows_me = False
    in_contacts = False
    if viewer.id != target.id:
        follow_status = Follow.objects.filter(follower=viewer, followee=target).values_list('status', flat=True).first()
        # Lets the app label the button "Follow Back" instead of a plain
        # "Follow" when this person already follows the viewer.
        follows_me = Follow.objects.filter(follower=target, followee=viewer, status='accepted').exists()
        # Their number is in the viewer's synced phone contacts — the app
        # labels them "In your contacts" so a real-life friend is obvious.
        in_contacts = bool(target.phone_number_hash) and ContactHash.objects.filter(
            owner=viewer, phone_number_hash=target.phone_number_hash,
        ).exists()

    return {
        'id': target.id,
        'user_name': target.user_name,
        'first_name': target.first_name,
        'last_name': target.last_name,
        'profile_photo': target.profile_photo.url if target.profile_photo and hasattr(target.profile_photo, 'url') else '',
        'is_private': target.is_private,
        'is_self': target.id == viewer.id,
        'follow_status': follow_status,  # None | 'pending' | 'accepted'
        'follows_me': follows_me,
        'in_contacts': in_contacts,
        'followers_count': Follow.objects.filter(followee=target, status='accepted').count(),
        'following_count': Follow.objects.filter(follower=target, status='accepted').count(),
        'products_count': (
            Review.objects.filter(user=target)
            if can_see_use_marks(viewer, target)
            else Review.objects.filter(user=target, rating__isnull=False)
        ).count(),
    }

from collections import defaultdict


def _cleanup_user_assets(user):
    """Delete uploaded files related to a user before DB deletion.

    Product photos aren't touched — Products are shared across users' reviews,
    so only this user's own Review rows (cascade-deleted with the user) are
    theirs to clean up, and Review has no owned files of its own.
    """
    try:
        if getattr(user, 'profile_photo', None):
            user.profile_photo.delete(save=False)
    except Exception:
        pass


def _delete_user_account(user):
    _cleanup_user_assets(user)
    user.delete()

# Helpers to issue backend JWT tokens (access + refresh)
def _issue_tokens_for_phone(phone_number, user_pk=None):
    now = datetime.utcnow()
    access_payload = {
        'user_pk': user_pk,
        'phone_number': phone_number,
        'token_type': 'access',
        'exp': int((now + timedelta(seconds=settings.ACCESS_TOKEN_LIFETIME_SECONDS)).timestamp())
    }
    refresh_payload = {
        'user_pk': user_pk,
        'phone_number': phone_number,
        'token_type': 'refresh',
        'exp': int((now + timedelta(seconds=settings.REFRESH_TOKEN_LIFETIME_SECONDS)).timestamp())
    }
    access = jwt.encode(access_payload, settings.JWT_SECRET, algorithm=settings.JWT_ALGORITHM)
    refresh = jwt.encode(refresh_payload, settings.JWT_SECRET, algorithm=settings.JWT_ALGORITHM)
    return access, refresh

@csrf_exempt
def send_otp(request):
    if request.method != 'POST':
        return HttpResponseNotAllowed(['POST'])
    data = json.loads(request.body.decode('utf-8'))
    # In your design, Firebase handles OTP sending on client side. If you want server to trigger, call Firebase.
    country_code = data.get('country_code')
    phone_number = data.get('phone_number')
    # For now, just return success - client usually calls Firebase directly
    return JsonResponse({'message': 'OTP Sent Successfully'})

@csrf_exempt
@firebase_auth_required
def authenticate(request, user_info=None):
    return HttpResponse(json.dumps(user_info), content_type='application/json')
        
@csrf_exempt
def verify_otp(request):
    if request.method != 'POST':
        return HttpResponseNotAllowed(['POST'])
    data = json.loads(request.body.decode('utf-8'))
    country_code = data.get('country_code')
    phone_number = data.get('phone_number')
    otp = data.get('otp')
    # In typical Firebase flow the client exchanges OTP for an ID token with Firebase client SDK and sends that idToken to server.
    # Here we assume the client sent idToken in body under 'id_token' OR we trust phone+otp (not recommended).
    id_token = data.get('id_token')
    if id_token:
        try:
            decoded = verify_firebase_token(id_token)
            # create user in DB if not exist? We will return tokens with user_pk if user exists
            phone = decoded.get('phone_number') or decoded.get('phone')
            user = User.objects.filter(phone_number=phone).first()
            user_pk = user.pk if user else None
            access, refresh = _issue_tokens_for_phone(phone, user_pk)
            return JsonResponse({'access_token': access, 'refresh_token': refresh})
        except Exception as e:
            return HttpResponseBadRequest(json.dumps({'error': str(e)}), content_type='application/json')
    # fallback simulation
    access, refresh = _issue_tokens_for_phone(phone_number, None)
    return JsonResponse({'access_token': access, 'refresh_token': refresh})

# -------------------------------
# REGISTER USER (POST)
# -------------------------------
@csrf_exempt
@api_view(['POST'])
@parser_classes([MultiPartParser, FormParser])
@firebase_auth_required
def register_user(request, user_info=None):
    """
    Create a new user profile.
    Accepts multipart/form-data for profile_photo.
    """
    phone_number = user_info.get('phone_number')
    user_id = user_info.get('user_id')

    if not (phone_number and user_id):
        return HttpResponseBadRequest(
            json.dumps({'error': 'Unauthorized'}),
            content_type='application/json',
            status=401
        )

    # Build a plain dict (QueryDict.copy() can drop assigned keys on multipart).
    data = {}
    if hasattr(request.data, 'dict'):
        data.update(request.data.dict())
    else:
        data.update(request.data)

    data['user_id'] = user_id
    phone_hash = hash_value(phone_number)
    data['phone_number_hash'] = phone_hash
    provided_username = (data.get('user_name') or '').strip()
    data['user_name'] = provided_username or f"{phone_hash}{user_id}"[:64]

    if request.FILES.get('profile_photo'):
        data['profile_photo'] = request.FILES['profile_photo']
    else:
        data.pop('profile_photo', None)

    for optional_key in ('last_name', 'gender', 'date_of_birth'):
        if optional_key in data and data.get(optional_key) in (None, '', 'null'):
            data.pop(optional_key, None)

    terms_accepted = str(data.pop('terms_accepted', '')).strip().lower() in ('1', 'true', 'yes', 'on')
    if not terms_accepted:
        return HttpResponseBadRequest(
            json.dumps({'error': 'You must agree to the Terms of Service to create an account'}),
            content_type='application/json'
        )

    serializer = UserSerializer(data=data)
    if not serializer.is_valid():
        return HttpResponseBadRequest(
            json.dumps({'errors': serializer.errors}),
            content_type='application/json'
        )

    user = serializer.save()
    user.terms_accepted_at = timezone.now()
    user.save(update_fields=['terms_accepted_at'])
    user_data = UserSerializer(user).data
    country_digits = ''.join(
        c for c in str(data.get('country_code', '91')) if c.isdigit()
    )
    try:
        user_data['regionCode'] = region_code_for_country_code(int(country_digits or '91'))
    except Exception:
        user_data['regionCode'] = 'IN'

    return JsonResponse({'user': user_data, 'message': 'User created successfully'}, status=201)

# -------------------------------
# USER OPERATIONS (GET, PUT, DELETE)
# -------------------------------
@csrf_exempt
@api_view(['GET', 'PUT', 'DELETE'])
@parser_classes([MultiPartParser, FormParser])
@firebase_user_required
def user_operations(request, user_info=None, user_obj=None):
    """
    Handles GET (retrieve), PUT (update), DELETE (remove) for a user.
    Accepts multipart/form-data for PUT if profile_photo is updated.
    """
    user = user_obj

    # -------------------------------
    # GET — Return user profile
    # -------------------------------
    if request.method == 'GET':
        serializer = UserSerializer(user)
        data = serializer.data
        data['followers_count'] = Follow.objects.filter(followee=user, status='accepted').count()
        data['following_count'] = Follow.objects.filter(follower=user, status='accepted').count()
        # Onboarding's "follow 2 people" gate counts a sent request as done —
        # whether a private account accepts is out of the new user's
        # control, so it shouldn't strand them back on that screen.
        data['following_or_requested_count'] = Follow.objects.filter(
            follower=user, status__in=['accepted', 'pending'],
        ).count()
        data['reviews_count'] = Review.objects.filter(user=user).count()
        data['asks_count'] = SeekRequest.objects.filter(
            user=user, status='open', asked_publicly=True,
        ).count()
        return JsonResponse(data, status=200)

    # -------------------------------
    # PUT — Update user profile
    # -------------------------------
    elif request.method == 'PUT':
        data = request.data.copy()

        # Remove immutable fields
        data.pop('phone_number_hash', None)
        data.pop('user_id', None)

        # Handle profile photo separately
        if 'profile_photo' in request.FILES:
            data['profile_photo'] = request.FILES['profile_photo']
        else:
            # If no new file uploaded, don't overwrite existing photo
            data.pop('profile_photo', None)

        # 🔑 Filter out empty or null values
        cleaned_data = {}
        for key, value in data.items():
            if value not in [None, '', 'null']:  # skip empty/null
                cleaned_data[key] = value

        # Partial update with cleaned data
        serializer = UserSerializer(user, data=cleaned_data, partial=True)

        if not serializer.is_valid():
            return HttpResponseBadRequest(
                json.dumps({'errors': serializer.errors}),
                content_type='application/json'
            )

        user = serializer.save()
        user_data = UserSerializer(user).data

        return JsonResponse({'user': user_data, 'message': 'User updated successfully'}, status=200)
    # -------------------------------
    # DELETE — Delete user
    # ------------------------------
    elif request.method == 'DELETE':
        _delete_user_account(user)
        return JsonResponse({'message': 'User deleted successfully'}, status=200)

    # -------------------------------
    # Unsupported
    # -------------------------------
    else:
        return HttpResponseNotAllowed(['GET', 'PUT', 'DELETE'])


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def complete_onboarding_view(request, user_info=None, user_obj=None):
    """POST /user/complete-onboarding/ → one-way flag the app sets once it
    determines all three onboarding steps are cleared, so the root gate
    never has to re-derive onboarding stage from live counts again."""
    if not user_obj.has_completed_onboarding:
        user_obj.has_completed_onboarding = True
        user_obj.save(update_fields=['has_completed_onboarding'])
    return JsonResponse({'has_completed_onboarding': True}, status=200)


@firebase_user_required
def app_config_view(request, user_info=None, user_obj=None):
    """GET /config/ → app-wide tunable thresholds (e.g. when the Home feed
    should auto-prompt for contacts access), editable via Django admin
    without a deploy."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])
    config = AppConfig.load()
    return JsonResponse({
        'min_app_opens_before_contacts_prompt': config.min_app_opens_before_contacts_prompt,
        'min_following_before_contacts_prompt': config.min_following_before_contacts_prompt,
        'min_follows_to_continue_onboarding': config.min_follows_to_continue_onboarding,
        'min_following_for_home_suggestions_below_feed': config.min_following_for_home_suggestions_below_feed,
        'notification_prompt_cooldown_days': config.notification_prompt_cooldown_days,
    }, status=200)


APP_STORE_URL = 'https://apps.apple.com/in/app/circlefinds/id6759216044'
PLAY_STORE_URL = 'https://play.google.com/store/apps/details?id=com.circlefinds.com.app&hl=en_IN'


def app_version_view(request):
    """GET /app-version/ → forced-update thresholds, deliberately outside
    firebase_user_required (no token needed) so the app can check this
    before Firebase even initializes — the "update required" screen has
    to show for logged-out users too, not just signed-in ones."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])
    config = AppConfig.load()
    return JsonResponse({
        'min_supported_build_ios': config.min_supported_build_ios,
        'min_supported_build_android': config.min_supported_build_android,
        'appstore_url': APP_STORE_URL,
        'playstore_url': PLAY_STORE_URL,
    }, status=200)


@csrf_exempt
@api_view(['DELETE'])
@firebase_user_required
def delete_user_account(request, user_info=None, user_obj=None):
    """Dedicated endpoint to delete current user and related assets."""
    _delete_user_account(user_obj)
    return JsonResponse({'message': 'User deleted successfully'}, status=200)

# -----------------------------------------------------------
# USERS: PROFILE, SEARCH, FOLLOW GRAPH
# -----------------------------------------------------------

@csrf_exempt
@firebase_user_required
def user_profile_view(request, user_info=None, user_obj=None, target_user_id=None):
    """GET /users/<id>/ → public profile summary + follow status relative to caller."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        target = User.objects.get(id=target_user_id)
    except User.DoesNotExist:
        return JsonResponse({'error': 'User not found'}, status=404)

    return JsonResponse(_public_user_dict(target, user_obj), status=200)


@csrf_exempt
@firebase_auth_required
def check_username_view(request, user_info=None):
    """GET /users/check-username/?username= → live availability check during onboarding."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    username = (request.GET.get('username') or '').strip()
    if not username:
        return JsonResponse({'available': False, 'reason': 'Username is required.'}, status=400)

    if not USERNAME_PATTERN.match(username):
        return JsonResponse({'available': False, 'reason': f'Must be {USERNAME_FORMAT_HINT}'})

    taken = User.objects.filter(user_name__iexact=username).exists()
    return JsonResponse({
        'available': not taken,
        'reason': 'This username is already taken.' if taken else '',
    })


@csrf_exempt
@firebase_user_required
def search_users_view(request, user_info=None, user_obj=None):
    """GET /users/search/?q=&page_number=&page_size= → discover accounts by username/name."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    q = request.GET.get('q', '').strip()
    qs = User.objects.exclude(id=user_obj.id)
    if q:
        qs = qs.filter(
            Q(user_name__icontains=q) | Q(first_name__icontains=q) | Q(last_name__icontains=q)
        )

    # People from the viewer's synced contacts sort first (a no-op ordering
    # tier when they haven't synced — everyone gets the same rank 1). Kept
    # as a stable ordering (not a separate query) so pagination stays
    # correct across pages instead of fragmenting/duplicating results.
    contact_ids = get_contact_matched_user_ids(user_obj)
    qs = qs.annotate(
        _is_contact=Case(
            When(id__in=contact_ids, then=Value(0)),
            default=Value(1),
            output_field=IntegerField(),
        )
    )

    page_number = int(request.GET.get('page_number', 0))
    page_size = int(request.GET.get('page_size', 20))
    total = qs.count()
    start = page_number * page_size
    items = qs.order_by('_is_contact', 'user_name')[start:start + page_size]

    users = [_public_user_dict(u, user_obj) for u in items]
    control_data = {
        'page_size': page_size,
        'current_page': page_number,
        'max_page': (total + page_size - 1) // page_size if total else 0,
    }
    return JsonResponse({'control_data': control_data, 'users': users}, status=200)


@csrf_exempt
@api_view(['POST', 'DELETE'])
@firebase_user_required
def follow_view(request, user_info=None, user_obj=None, target_user_id=None):
    """POST /users/<id>/follow/ → follow (or request to follow); DELETE → unfollow."""
    try:
        target = User.objects.get(id=target_user_id)
    except User.DoesNotExist:
        return JsonResponse({'error': 'User not found'}, status=404)

    if target.id == user_obj.id:
        return JsonResponse({'error': 'Cannot follow yourself'}, status=400)

    if request.method == 'POST':
        follow, created = create_or_update_follow(user_obj, target)
        message = 'Follow request sent' if follow.status == 'pending' else 'Now following'
        return JsonResponse(
            {'message': message, 'follow_status': follow.status},
            status=201 if created else 200,
        )

    remove_follow(user_obj, target)
    return JsonResponse({'message': 'Unfollowed', 'follow_status': None}, status=200)


@csrf_exempt
@api_view(['POST', 'DELETE'])
@firebase_user_required
def block_user_view(request, user_info=None, user_obj=None, target_user_id=None):
    """POST /users/<id>/block/ → block (also severs any follow ties); DELETE → unblock."""
    try:
        target = User.objects.get(id=target_user_id)
    except User.DoesNotExist:
        return JsonResponse({'error': 'User not found'}, status=404)

    if target.id == user_obj.id:
        return JsonResponse({'error': 'Cannot block yourself'}, status=400)

    if request.method == 'POST':
        block, created = block_user(user_obj, target)
        return JsonResponse({'message': 'User blocked'}, status=201 if created else 200)

    unblock_user(user_obj, target)
    return JsonResponse({'message': 'User unblocked'}, status=200)


@csrf_exempt
@firebase_user_required
def followers_view(request, user_info=None, user_obj=None, target_user_id=None):
    """GET /users/<id>/followers/"""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        target = User.objects.get(id=target_user_id)
    except User.DoesNotExist:
        return JsonResponse({'error': 'User not found'}, status=404)

    if not can_user_view_profile_content(user_obj, target):
        return JsonResponse({'error': 'This account is private'}, status=403)

    links = Follow.objects.filter(followee=target, status='accepted').select_related('follower').order_by('-created_at')
    users = [_public_user_dict(link.follower, user_obj) for link in links]
    return JsonResponse({'users': users}, status=200)


@csrf_exempt
@firebase_user_required
def user_seeks_view(request, user_info=None, user_obj=None, target_user_id=None):
    """GET /users/<id>/seeks/ → every ask that user has made of their
    followers, for the Asks tab on their profile — answered (resolved) ones
    too, so the tab is their whole history; only ones they cancelled are
    left out. Same visibility as their products: private accounts only show
    them to accepted followers."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        target = User.objects.get(id=target_user_id)
    except User.DoesNotExist:
        return JsonResponse({'error': 'User not found'}, status=404)

    if not can_user_view_profile_content(user_obj, target):
        return JsonResponse({'error': 'This account is private'}, status=403)

    seeks = (SeekRequest.objects
        .filter(user=target, asked_publicly=True, status__in=['open', 'resolved'])
        .select_related('user', 'matched_product')
        .order_by('-last_seen_at'))
    return JsonResponse({'seeks': [_seek_dict(s) for s in seeks]}, status=200)


@csrf_exempt
@firebase_user_required
def following_view(request, user_info=None, user_obj=None, target_user_id=None):
    """GET /users/<id>/following/"""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        target = User.objects.get(id=target_user_id)
    except User.DoesNotExist:
        return JsonResponse({'error': 'User not found'}, status=404)

    if not can_user_view_profile_content(user_obj, target):
        return JsonResponse({'error': 'This account is private'}, status=403)

    links = Follow.objects.filter(follower=target, status='accepted').select_related('followee').order_by('-created_at')
    users = [_public_user_dict(link.followee, user_obj) for link in links]
    return JsonResponse({'users': users}, status=200)


@csrf_exempt
@firebase_user_required
def suggested_users_view(request, user_info=None, user_obj=None):
    """GET /users/suggestions/?limit= → 'People you may know'."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        limit = max(1, min(int(request.GET.get('limit', 10)), 30))
    except (TypeError, ValueError):
        limit = 10

    suggestions = get_suggested_users(user_obj, limit=limit)
    return JsonResponse({'users': [_public_user_dict(u, user_obj) for u in suggestions]}, status=200)


@csrf_exempt
@api_view(['POST', 'DELETE'])
@firebase_user_required
def sync_contacts_view(request, user_info=None, user_obj=None):
    """
    POST /users/sync-contacts/ → body {'hashes': [...]}. The client hashes
    its contacts' phone numbers on-device before sending — this endpoint
    never receives or stores a raw phone number, only hashes. Replaces the
    caller's stored hash set with this one and returns matched users (people
    already on CircleFinds whose own phone_number_hash is in the set).

    DELETE /users/sync-contacts/ → stop syncing; clears the caller's stored
    hashes.
    """
    if request.method == 'DELETE':
        ContactHash.objects.filter(owner=user_obj).delete()
        return JsonResponse({'message': 'Synced contacts cleared'}, status=200)

    hashes = request.data.get('hashes')
    if not isinstance(hashes, list) or not all(isinstance(h, str) for h in hashes):
        return HttpResponseBadRequest(
            json.dumps({'error': 'hashes must be a list of strings'}),
            content_type='application/json',
        )

    sync_contact_hashes(user_obj, hashes)
    matches = get_contact_matched_users(user_obj)
    return JsonResponse({'users': [_public_user_dict(u, user_obj) for u in matches]}, status=200)


@csrf_exempt
@firebase_user_required
def follow_requests_view(request, user_info=None, user_obj=None):
    """GET /follow-requests/ → still-pending requests awaiting my response
    only. Accepting one is enough for the app to show a "Follow Back" nudge
    for that person in place (client-side) — this endpoint deliberately
    doesn't also return everyone ever accepted, so the "N requests waiting
    for your approval" home banner (which just counts this list) stays
    accurate instead of counting people who need nothing from me."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    pending = (Follow.objects
        .filter(followee=user_obj, status='pending')
        .select_related('follower')
        .order_by('-created_at'))
    data = [
        {
            'user': _public_user_dict(link.follower, user_obj),
            'requested_at': link.created_at.isoformat(),
            'status': link.status,
        }
        for link in pending
    ]
    return JsonResponse({'requests': data}, status=200)


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def respond_follow_request_view(request, user_info=None, user_obj=None, follower_id=None):
    """POST /follow-requests/<follower_id>/respond/ {"accept": true|false}"""
    accept = str(request.data.get('accept', 'true')).lower() in ('1', 'true', 'yes')
    follow = respond_to_follow_request(user_obj, follower_id, accept)

    if accept and follow is None:
        return JsonResponse({'error': 'Follow request not found'}, status=404)

    return JsonResponse({'message': 'Accepted' if accept else 'Rejected'}, status=200)


# -----------------------------------------------------------
# AMAZON PRODUCT SEARCH (for the "add review" flow)
# -----------------------------------------------------------
@csrf_exempt
@firebase_user_required
def amazon_search_view(request, user_info=None, user_obj=None):
    """GET /products/search/?q=&sources=amazon,flipkart → light store search
    results (title + image). Flipkart results are mixed into page 1 only
    when the client asks for them — older app versions treat every result
    as an Amazon ASIN."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    query = request.GET.get('q', '').strip()
    if not query:
        return JsonResponse({'error': 'q is required'}, status=400)

    page = max(1, int(request.GET.get('page', 1)))

    sources = request.GET.get('sources', 'amazon,flipkart').split(',')
    if 'flipkart' not in sources or page > 1:
        try:
            products = amazon_search_products(query, page=page)
        except requests.RequestException as e:
            return JsonResponse({'error': f'Amazon search failed: {e}'}, status=502)
        return JsonResponse({'products': [dict(p, source='amazon') for p in products]}, status=200)

    # Both stores at once, so Flipkart adds no wait on top of Amazon.
    with ThreadPoolExecutor(max_workers=2) as pool:
        amazon_future = pool.submit(amazon_search_products, query, page=page)
        flipkart_future = pool.submit(flipkart_search_products, query)
    amazon, flipkart = [], []
    try:
        amazon = [dict(p, source='amazon') for p in amazon_future.result()]
    except requests.RequestException:
        pass
    try:
        flipkart = flipkart_future.result()
    except requests.RequestException:
        pass
    if not amazon and not flipkart and amazon_future.exception():
        return JsonResponse({'error': f'Product search failed: {amazon_future.exception()}'}, status=502)

    # Alternate the two stores so both show up near the top.
    products = []
    for i in range(max(len(amazon), len(flipkart))):
        products.extend(store[i] for store in (amazon, flipkart) if i < len(store))
    return JsonResponse({'products': products}, status=200)


@csrf_exempt
@firebase_user_required
def amazon_search_by_url_view(request, user_info=None, user_obj=None):
    """
    GET /products/search-by-url/?url= → resolve a pasted product link.

    Returns one of:
    - {'type': 'detailed', 'product': {...}} — a specific Amazon product page.
    - {'type': 'list', 'products': [...]} — an Amazon search results page.
    - {'type': 'fallback', 'product': {...}} — any other link, resolved from
      the page's product data (see get_link_metadata).
    - {'type': 'none'} — nothing could be resolved for this link.
    """
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    url = request.GET.get('url', '').strip()
    if not url:
        return JsonResponse({'error': 'url is required'}, status=400)

    # The client may hand us a whole share-sheet message ("Check out this
    # product: <link>") rather than a bare URL — pull the link out of it.
    url = extract_first_url(url)

    result = flipkart_scrape_by_url(url) or amazon_scrape_by_url(url)
    if result:
        return JsonResponse(result, status=200)

    try:
        og_details = get_link_metadata(url) or {}
    except Exception:
        og_details = {}

    title = (og_details.get('title') or '').strip()
    image = (og_details.get('image') or '').strip()
    if not title and not image:
        return JsonResponse({'type': 'none'}, status=200)

    return JsonResponse({
        'type': 'fallback',
        'product': {
            'source': 'other',
            'external_id': '',
            'title': title,
            'description': (og_details.get('description') or '').strip(),
            'category': '',
            'image': image,
            'link': url,
        },
    }, status=200)


@csrf_exempt
@api_view(['POST'])
@parser_classes([MultiPartParser, FormParser])
@firebase_user_required
def upload_product_photo_view(request, user_info=None, user_obj=None):
    """
    POST /products/upload-photo/ → accepts multipart/form-data with a
    'photo' file, stores it, and returns its URL. Used when the user adds a
    review manually and uploads their own product photo instead of one
    coming from Amazon/OG resolution — the returned URL is then submitted
    like any other product image (find_or_create_product downloads it same
    as an Amazon/OG image).
    """
    uploaded = request.FILES.get('photo')
    if not uploaded:
        return HttpResponseBadRequest(
            json.dumps({'error': 'photo is required'}),
            content_type='application/json',
        )
    ext = os.path.splitext(uploaded.name)[1] or '.jpg'
    saved_path = default_storage.save(f"product_photos/{uuid.uuid4().hex}{ext}", uploaded)
    return JsonResponse({'url': default_storage.url(saved_path)}, status=201)


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def resolve_product_view(request, user_info=None, user_obj=None):
    """POST /products/resolve/ → get-or-create a Product from search/link
    data, without submitting a review. Used by the Add-Review page so
    tapping "Add Review" on a not-yet-cataloged result can hand off to
    ProductDetailPage's inline review form immediately."""
    try:
        data = json.loads(request.body.decode('utf-8'))
    except json.JSONDecodeError:
        return HttpResponseBadRequest(json.dumps({'error': 'Invalid JSON'}), content_type='application/json')

    title = (data.get('title') or '').strip()
    if not title:
        return HttpResponseBadRequest(json.dumps({'error': 'title is required'}), content_type='application/json')

    product = find_or_create_product({
        'source': (data.get('source') or 'other').strip(),
        'external_id': (data.get('external_id') or '').strip(),
        'title': title,
        'description': (data.get('description') or '').strip(),
        'category': (data.get('category') or '').strip(),
        'image': (data.get('image') or '').strip(),
        'link': (data.get('link') or '').strip(),
    })
    # `created`: this call just added it to the catalog (e.g. from a pasted
    # link), so the app offers to correct its fetched name/photo.
    return JsonResponse(
        {'product_id': product.id, 'created': getattr(product, 'was_created', False)},
        status=200,
    )


@csrf_exempt
@firebase_user_required
def browse_products_view(request, user_info=None, user_obj=None):
    """GET /products/browse/?page_number=&page_size= → paginated catalog
    products for the Add-Review page's default (pre-search) list, excluding
    ones the viewer has already reviewed. Products someone in the viewer's
    circle is currently asking for a review on are floated to the very
    top (most-recently-asked first); everything else follows, most
    recently added first."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        page_number = max(0, int(request.GET.get('page_number', 0)))
        page_size = max(1, min(int(request.GET.get('page_size', 20)), 60))
    except (TypeError, ValueError):
        page_number, page_size = 0, 20

    reviewed_ids = list(Review.objects.filter(user=user_obj).values_list('product_id', flat=True))
    sought_ids = get_sought_after_product_ids(user_obj, exclude_product_ids=reviewed_ids)
    rest_ids = list(
        Product.objects.exclude(id__in=reviewed_ids).exclude(id__in=sought_ids)
        .order_by('-created_at').values_list('id', flat=True)
    )
    ordered_ids = sought_ids + rest_ids

    start = page_number * page_size
    page_ids = ordered_ids[start:start + page_size]
    products_by_id = {p.id: p for p in Product.objects.filter(id__in=page_ids)}
    items = [products_by_id[pid] for pid in page_ids if pid in products_by_id]
    seekers_by_product = get_seekers_by_product(user_obj, page_ids)
    asked_product_ids = set(
        SeekRequest.objects.filter(user=user_obj, matched_product_id__in=page_ids, status='open')
        .values_list('matched_product_id', flat=True)
    )

    def _seeker_fields(product):
        seekers = seekers_by_product.get(product.id, [])
        if not seekers:
            return {'seeking_name': None, 'seeking_count': 0}
        first = seekers[0]
        name = (first.first_name or '').strip() or first.user_name
        return {'seeking_name': name, 'seeking_count': len(seekers)}

    return JsonResponse({
        'products': [
            {
                'id': p.id,
                'product_title': p.product_title,
                'already_asked': p.id in asked_product_ids,
                'product_photo': p.product_photo.url if p.product_photo and hasattr(p.product_photo, 'url') else '',
                'product_link': p.product_link,
                **_seeker_fields(p),
            }
            for p in items
        ],
        'has_more': len(ordered_ids) > start + page_size,
    }, status=200)


# -----------------------------------------------------------
# REVIEWS CRUD
# -----------------------------------------------------------
@csrf_exempt
@api_view(['GET', 'POST', 'PUT', 'DELETE'])
@firebase_user_required
def reviews_view(request, user_info=None, user_obj=None, review_id=None):
    """
    Handles:
    - GET /reviews/ → List reviews (mine by default, or ?user_id= someone else's)
    - POST /reviews/ → Submit a review (finds-or-creates the shared Product, upserts the Review)
    - GET /reviews/<id>/ → Retrieve a single review
    - PUT /reviews/<id>/ → Update rating/review_text (product fields are read-only here — shared data)
    - DELETE /reviews/<id>/ → Delete a review (the shared Product row is left in place)
    """
    user = user_obj

    # -------------------- LIST MY / A USER'S REVIEWS --------------------
    if request.method == 'GET' and review_id is None:
        search = request.GET.get('search', '')
        page = int(request.GET.get('page_number', 0)) + 1
        per_page = int(request.GET.get('page_size', 20))

        target_user_id = request.GET.get('user_id')
        list_owner = user
        if target_user_id and str(target_user_id) != str(user.id):
            try:
                list_owner = User.objects.get(id=target_user_id)
            except User.DoesNotExist:
                return JsonResponse({'error': 'User not found'}, status=404)
            if not can_user_view_profile_content(user, list_owner):
                return JsonResponse({'error': 'This account is private'}, status=403)

        qs = Review.objects.filter(user=list_owner).select_related('user', 'product')
        if not can_see_use_marks(user, list_owner):
            # Their "I use this" marks are only for their followers.
            qs = qs.filter(rating__isnull=False)
        if search:
            qs = qs.filter(
                Q(product__product_title__icontains=search)
                | Q(product__product_description__icontains=search)
            )

        paginator = Paginator(qs.order_by('-created_at'), per_page)

        if page > paginator.num_pages or page < 1:
            reviews_page = []
        else:
            reviews_page = paginator.get_page(page)

        data = [_review_dict(r) for r in reviews_page]

        return JsonResponse({
            'products': data,
            'page': page,
            'total_pages': paginator.num_pages,
            'total_products': paginator.count
        }, status=200)

    # -------------------- SUBMIT A REVIEW --------------------
    elif request.method == 'POST' and review_id is None:
        try:
            data = json.loads(request.body.decode('utf-8'))
        except json.JSONDecodeError:
            return HttpResponseBadRequest(
                json.dumps({'error': 'Invalid JSON'}),
                content_type='application/json'
            )

        rating = data.get('rating')
        if rating in (None, ''):
            return HttpResponseBadRequest(
                json.dumps({'error': 'rating is required'}),
                content_type='application/json'
            )
        try:
            rating = float(rating)
        except (ValueError, TypeError):
            return HttpResponseBadRequest(
                json.dumps({'error': 'rating must be a number'}),
                content_type='application/json'
            )

        review_text = (data.get('review_text') or '').strip()
        referral_info = (data.get('referral_info') or '').strip()

        # When the product is already known (e.g. the product detail page's
        # inline "Add Review" form), skip the whole source/find-or-create
        # resolution below — it's built for *discovering* a product from
        # search/link/Amazon fields, and can't reliably re-find a product
        # that has no link at all.
        product_id = data.get('product_id')
        if product_id:
            try:
                product = Product.objects.get(id=product_id)
            except Product.DoesNotExist:
                return JsonResponse({'error': 'Product not found'}, status=404)
            is_new_review = not Review.objects.filter(user=user, product=product, rating__isnull=False).exists()
            review, _created = Review.objects.update_or_create(
                user=user, product=product,
                defaults={'rating': rating, 'review_text': review_text, 'referral_info': referral_info},
            )
            # An "I use this" mark turned into a review counts as new.
            if is_new_review:
                notify_review_added(review)
            resolve_seeks_for_review(review)
            return JsonResponse(
                {'message': 'Review saved successfully', 'product': _review_dict(review)},
                status=201,
            )

        source = (data.get('source') or 'other').strip()

        if source == 'amazon':
            external_id = (data.get('external_id') or '').strip()
            if not external_id:
                return HttpResponseBadRequest(
                    json.dumps({'error': 'external_id is required for source=amazon'}),
                    content_type='application/json'
                )
            try:
                normalized = amazon_product_details(external_id)
            except requests.RequestException as e:
                return JsonResponse({'error': f'Failed to fetch product details: {e}'}, status=502)
            if not normalized:
                return JsonResponse({'error': 'Product details not found'}, status=404)
        elif source == 'flipkart':
            external_id = (data.get('external_id') or '').strip()
            if not external_id:
                return HttpResponseBadRequest(
                    json.dumps({'error': 'external_id is required for source=flipkart'}),
                    content_type='application/json'
                )
            try:
                normalized = flipkart_product_details(external_id)
            except requests.RequestException as e:
                return JsonResponse({'error': f'Failed to fetch product details: {e}'}, status=502)
            if not normalized:
                return JsonResponse({'error': 'Product details not found'}, status=404)
        else:
            title = (data.get('title') or '').strip()
            if not title:
                return HttpResponseBadRequest(
                    json.dumps({'error': 'title is required'}),
                    content_type='application/json'
                )
            normalized = {
                'source': 'other',
                'external_id': '',
                'title': title,
                'description': (data.get('description') or '').strip(),
                'category': '',
                'image': (data.get('image') or '').strip(),
                'link': (data.get('link') or '').strip(),
            }

        product = find_or_create_product(normalized)
        is_new_review = not Review.objects.filter(user=user, product=product, rating__isnull=False).exists()
        review, _created = Review.objects.update_or_create(
            user=user,
            product=product,
            defaults={'rating': rating, 'review_text': review_text, 'referral_info': referral_info},
        )
        if is_new_review:
            notify_review_added(review)
        resolve_seeks_for_review(review)
        return JsonResponse(
            {'message': 'Review saved successfully', 'product': _review_dict(review)},
            status=201,
        )

    # -------------------- RETRIEVE / UPDATE / DELETE --------------------
    elif review_id:

        # Retrieve
        if request.method == 'GET':
            try:
                review = Review.objects.select_related('user', 'product').get(id=review_id)
            except Review.DoesNotExist:
                return JsonResponse({'error': 'Review not found'}, status=404)

            if not can_user_view_review(user_obj, review):
                return JsonResponse({'error': 'Review not found'}, status=404)

            response_dict = _review_dict(review)
            response_dict['selfOwned'] = review.user == user

            owner_full = f"{review.user.first_name or ''}".strip()
            response_dict['owner_id'] = review.user.id
            response_dict['owner_name'] = owner_full if owner_full else review.user.user_name
            response_dict['owner_user_name'] = review.user.user_name
            return JsonResponse(response_dict, status=200)

        try:
            review = Review.objects.select_related('product').get(id=review_id, user=user)
        except Review.DoesNotExist:
            return JsonResponse({'error': 'Review not found'}, status=404)

        # Update — rating/review_text only; product fields are shared, read-only here.
        if request.method == 'PUT':
            try:
                data = json.loads(request.body.decode('utf-8'))
            except json.JSONDecodeError:
                return HttpResponseBadRequest(json.dumps({'error': 'Invalid JSON'}), content_type='application/json')

            if data.get('rating') not in (None, ''):
                try:
                    review.rating = float(data.get('rating'))
                except (ValueError, TypeError):
                    return HttpResponseBadRequest(json.dumps({'error': 'rating must be a number'}), content_type='application/json')

            if data.get('review_text') is not None:
                review.review_text = (data.get('review_text') or '').strip()

            if data.get('referral_info') is not None:
                review.referral_info = (data.get('referral_info') or '').strip()

            review.save()
            resolve_seeks_for_review(review)
            return JsonResponse({'message': 'Review updated successfully', 'product': _review_dict(review)}, status=200)

        # Delete
        elif request.method == 'DELETE':
            review.delete()
            return JsonResponse({'message': 'Review deleted successfully'}, status=200)

        else:
            return HttpResponseNotAllowed(['GET', 'PUT', 'DELETE'])


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def toggle_review_like_view(request, user_info=None, user_obj=None, review_id=None):
    """POST /reviews/<id>/like/ → like it if not already, unlike if already liked."""
    try:
        review = Review.objects.select_related('user').get(id=review_id)
    except Review.DoesNotExist:
        return JsonResponse({'error': 'Review not found'}, status=404)

    if not can_user_view_review(user_obj, review):
        return JsonResponse({'error': 'Review not found'}, status=404)

    liked, like_count = toggle_like(user_obj, review)
    return JsonResponse({'liked': liked, 'like_count': like_count}, status=200)


@csrf_exempt
@firebase_user_required
def review_likes_view(request, user_info=None, user_obj=None, review_id=None):
    """GET /reviews/<id>/likes/ → who has liked this review, most recent first."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        review = Review.objects.select_related('user').get(id=review_id)
    except Review.DoesNotExist:
        return JsonResponse({'error': 'Review not found'}, status=404)

    if not can_user_view_review(user_obj, review):
        return JsonResponse({'error': 'Review not found'}, status=404)

    likers = [like.user for like in review.likes.select_related('user').order_by('-created_at')]
    return JsonResponse({'users': [_public_user_dict(u, user_obj) for u in likers]}, status=200)

    return HttpResponseNotAllowed(['GET', 'POST'])


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def feedback_view(request, user_info=None, user_obj=None):
    """POST /feedback/ → Submit in-app feedback from a logged-in user."""
    try:
        data = json.loads(request.body.decode('utf-8'))
    except json.JSONDecodeError:
        return HttpResponseBadRequest(
            json.dumps({'error': 'Invalid JSON'}),
            content_type='application/json'
        )

    message = (data.get('message') or '').strip()
    if not message:
        return HttpResponseBadRequest(
            json.dumps({'error': 'message is required'}),
            content_type='application/json'
        )

    Feedback.objects.create(user=user_obj, message=message)
    return JsonResponse({'message': 'Feedback submitted'}, status=201)


_REPORTABLE_MODELS = {'review': Review, 'seek_request': SeekRequest, 'user': User}


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def report_content_view(request, user_info=None, user_obj=None):
    """POST /report/ → Flag a review, seek request, or user for moderation review."""
    try:
        data = json.loads(request.body.decode('utf-8'))
    except json.JSONDecodeError:
        return HttpResponseBadRequest(
            json.dumps({'error': 'Invalid JSON'}),
            content_type='application/json'
        )

    content_type = (data.get('content_type') or '').strip()
    model = _REPORTABLE_MODELS.get(content_type)
    if model is None:
        return HttpResponseBadRequest(
            json.dumps({'error': f'content_type must be one of {list(_REPORTABLE_MODELS)}'}),
            content_type='application/json'
        )

    object_id = data.get('object_id')
    try:
        object_id = int(object_id)
    except (TypeError, ValueError):
        return HttpResponseBadRequest(
            json.dumps({'error': 'object_id is required'}),
            content_type='application/json'
        )

    if not model.objects.filter(id=object_id).exists():
        return JsonResponse({'error': f'{content_type} not found'}, status=404)

    Report.objects.create(
        reporter=user_obj,
        content_type=content_type,
        object_id=object_id,
        reason=(data.get('reason') or '').strip(),
    )
    return JsonResponse({'message': 'Report submitted'}, status=201)


@csrf_exempt
@firebase_user_required
def product_reviews_view(request, user_info=None, user_obj=None, product_id=None):
    """
    GET /products/<id>/reviews/ → all reviews for a shared product, grouped
    by the viewer's relationship to each reviewer: their own review (if any),
    people they follow, second-degree connections (a friend of a friend —
    paired with the connecting follow), everyone else visible, and a
    private_reviewers roster (private accounts who reviewed this but the
    viewer doesn't follow — name/avatar only, no rating/text, plus a follow
    affordance).
    """
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        product = Product.objects.get(id=product_id)
    except Product.DoesNotExist:
        return JsonResponse({'error': 'Product not found'}, status=404)

    your_review, following_reviews, second_degree, public_reviews, private_others = get_product_reviews_grouped(
        user_obj, product
    )

    return JsonResponse({
        'product': {
            'id': product.id,
            'product_title': product.product_title,
            'product_description': product.product_description,
            'category': product.category,
            'product_link': product.product_link,
            'product_photo': product.product_photo.url if product.product_photo and hasattr(product.product_photo, 'url') else '',
            'average_rating': product.average_rating,
            'review_count': product.review_count,
        },
        'already_asked_for_review': SeekRequest.objects.filter(
            user=user_obj, matched_product=product, status='open',
        ).exists(),
        # People you follow who are asking (you last, if you are too), named;
        # everyone else asking, only counted.
        'seeking_reviewers': [_public_user_dict(u, user_obj) for u in get_product_seekers(user_obj, product)],
        'community_seekers_count': get_product_community_seeker_count(user_obj, product),
        'your_review': _review_summary_dict(your_review, user_obj) if your_review else None,
        'following': [_review_summary_dict(r, user_obj) for r in following_reviews],
        'second_degree': [
            {
                **_review_summary_dict(review, user_obj),
                'via_user_id': via.id,
                'via_user_name': via.user_name,
                'via_user_display_name': (via.first_name or '').strip() or via.user_name,
            }
            for review, via in second_degree
        ],
        'public': [_review_summary_dict(r, user_obj) for r in public_reviews],
        'private_reviewers': [_public_user_dict(u, user_obj) for u in private_others],
    }, status=200)


def _ai_summary_json(summary):
    return {
        'community_summary': summary['community_summary'],
        'community_generated_at': (
            summary['community_generated_at'].isoformat() if summary['community_generated_at'] else None
        ),
        'community_refresh_available': summary['community_refresh_available'],
        'internet_summary': summary['internet_summary'],  # {overall_rating, expert_verdict, ecommerce_ratings, pros, cons}
        'internet_generated_at': (
            summary['internet_generated_at'].isoformat() if summary['internet_generated_at'] else None
        ),
        'internet_refresh_available': summary['internet_refresh_available'],
    }


@firebase_user_required
def product_ai_summary_view(request, user_info=None, user_obj=None, product_id=None):
    """GET /products/<id>/ai-summary/ → the Product Detail page's AI Summary
    tab: a CircleFinds community summary and a structured internet-review
    summary (both OpenAI-backed, cached per-product — see
    core/healper.py's `get_product_ai_summary` for exactly when each one
    actually calls OpenAI vs. serves what's cached).
    """
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        product = Product.objects.get(id=product_id)
    except Product.DoesNotExist:
        return JsonResponse({'error': 'Product not found'}, status=404)

    return JsonResponse(_ai_summary_json(get_product_ai_summary(product)), status=200)


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def product_ai_summary_refresh_view(request, user_info=None, user_obj=None, product_id=None):
    """POST /products/<id>/ai-summary/refresh/ {"target": "community"|"internet"}
    → the AI Summary card's manual refresh button. Regenerates just that
    half unconditionally (unlike the GET view's silent, staleness-gated
    auto-refresh) and returns the same shape GET does."""
    target = (request.data.get('target') or '').strip()
    if target not in ('community', 'internet'):
        return HttpResponseBadRequest(
            json.dumps({'error': "target must be 'community' or 'internet'"}), content_type='application/json'
        )

    try:
        product = Product.objects.get(id=product_id)
    except Product.DoesNotExist:
        return JsonResponse({'error': 'Product not found'}, status=404)

    return JsonResponse(_ai_summary_json(force_refresh_product_ai_summary(product, target)), status=200)


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def toggle_product_ask_view(request, user_info=None, user_obj=None, product_id=None):
    """POST /products/<id>/ask-review/ → toggles the caller's 'Ask Review'
    request for this exact product."""
    try:
        product = Product.objects.get(id=product_id)
    except Product.DoesNotExist:
        return JsonResponse({'error': 'Product not found'}, status=404)

    asked = toggle_product_ask(user_obj, product)
    return JsonResponse({'asked': asked}, status=200)


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def update_product_details_view(request, user_info=None, user_obj=None, product_id=None):
    """POST /products/<id>/details/ (multipart) → corrects a product's
    'title' and/or 'photo' (an uploaded file), for when the details fetched
    from a pasted link came out wrong. Products are shared, so this is only
    allowed while nobody else has reviewed (or marked) the product."""
    try:
        product = Product.objects.get(id=product_id)
    except Product.DoesNotExist:
        return JsonResponse({'error': 'Product not found'}, status=404)
    if Review.objects.filter(product=product).exclude(user=user_obj).exists():
        return JsonResponse(
            {'error': "Others have already reviewed this product, so its details can't be changed."},
            status=403,
        )

    title = (request.POST.get('title') or '').strip()
    photo = request.FILES.get('photo')
    if not title and not photo:
        return HttpResponseBadRequest(
            json.dumps({'error': 'title or photo is required'}),
            content_type='application/json',
        )
    if title:
        product.product_title = title
    if photo:
        ext = os.path.splitext(photo.name)[1] or '.jpg'
        product.product_photo.save(f"{uuid.uuid4().hex}{ext}", photo, save=False)
    product.save()
    return JsonResponse({
        'title': product.product_title,
        'photo': product.product_photo.url if product.product_photo else '',
    }, status=200)


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def toggle_product_use_view(request, user_info=None, user_obj=None, product_id=None):
    """POST /products/<id>/use/ → toggles the caller's "I use this" mark on
    this product (see toggle_product_use)."""
    try:
        product = Product.objects.get(id=product_id)
    except Product.DoesNotExist:
        return JsonResponse({'error': 'Product not found'}, status=404)

    uses = toggle_product_use(user_obj, product)
    return JsonResponse({'uses': uses}, status=200)


@csrf_exempt
@firebase_user_required
def search_products(request, user_info=None, user_obj=None):
    """GET /search/?q=&page_number=&page_size= → 3-section search results
    (following / public / amazon fallback), see Search & Seek design."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    q = request.GET.get('q', '').strip()
    page_number = int(request.GET.get('page_number', 0))
    page_size = int(request.GET.get('page_size', 20))
    start = page_number * page_size
    amazon_page = max(1, int(request.GET.get('amazon_page', 1)))

    if amazon_page > 1:
        # Later pages of the same search only paginate the Amazon fallback —
        # page 1 already established there were no local results.
        following_items = []
        public_items = []
        has_local_results = False
    else:
        following_qs, community_qs = get_search_sections(user_obj, q)
        # Products the viewer's circle reviewed show in the following
        # section only, never again under the community one.
        community_qs = community_qs.exclude(
            product_id__in=following_qs.values('product_id'),
        )
        if request.GET.get('group') == 'product':
            # One card per product (current app); older builds get one
            # entry per review below.
            product_ids = [
                r['product_id'] for r in
                following_qs.order_by().values('product_id')
                .annotate(latest=Max('created_at'))
                .order_by('-latest')[start:start + page_size]
            ]
            following_items = _friend_product_cards(
                user_obj, following_qs.filter(product_id__in=product_ids),
            )
        else:
            following_items = [_review_dict(r) for r in following_qs.order_by('-created_at')[start:start + page_size]]

        # The community bucket is aggregated per product (a review count,
        # not any single reviewer's identity) — this is what lets private
        # accounts' reviews count here too without exposing who they are.
        community_counts = (
            community_qs.values('product_id')
            .annotate(review_count=Count('id', distinct=True), latest=Max('created_at'))
            .order_by('-review_count', '-latest')
        )
        community_page = list(community_counts[start:start + page_size])
        products_by_id = {
            p.id: p for p in Product.objects.filter(id__in=[r['product_id'] for r in community_page])
        }
        public_items = [
            _product_card_dict(products_by_id[row['product_id']], row['review_count'])
            for row in community_page
            if row['product_id'] in products_by_id
        ]
        has_local_results = bool(following_items or public_items)

    # Amazon fallback results and the seek row are always populated when
    # there's a query — even with local results, the searcher may still
    # want more/fresher opinions or a wider set of products to ask about.
    amazon_fallback = None
    seek_id = None
    if q:
        try:
            amazon_fallback = amazon_search_products(q, page=amazon_page)
        except requests.RequestException:
            amazon_fallback = []
        if amazon_page == 1:
            seek = log_or_touch_seek(user_obj, q, has_local_results)
            seek_id = seek.id

    return JsonResponse({
        'query': q,
        'following': following_items,
        'public': public_items,
        'amazon_fallback': amazon_fallback,
        'has_local_results': has_local_results,
        'seek_id': seek_id,
    }, status=200)


@csrf_exempt
@firebase_user_required
def product_suggestions_view(request, user_info=None, user_obj=None):
    """GET /products/suggest/?q= → up to 8 autocomplete strings for the search box,
    sourced globally (no privacy filtering — these are query terms, not review content)."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    q = request.GET.get('q', '').strip()
    if len(q) < 2:
        return JsonResponse({'suggestions': []}, status=200)

    return JsonResponse({'suggestions': get_product_suggestions(q)}, status=200)


@csrf_exempt
@firebase_user_required
def amazon_product_detail_view(request, user_info=None, user_obj=None, asin=None):
    """GET /products/amazon-detail/<asin>/ → Amazon fallback detail page."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        detail = amazon_product_details(asin)
    except requests.RequestException as e:
        return JsonResponse({'error': f'Amazon lookup failed: {e}'}, status=502)

    if not detail:
        return JsonResponse({'error': 'not_found'}, status=404)
    return JsonResponse({'product': detail}, status=200)


@csrf_exempt
@firebase_user_required
def following_seeks_view(request, user_info=None, user_obj=None):
    """GET /seeks/following/?page_number=&page_size= → open no-local-result
    seeks from followed accounts, a page at a time (Home's carousel asks
    for 5, the Seek Requests page pages through 20 at a time). Asks for the
    same thing are combined into one, naming the most recent asker with
    `other_seekers_count` more, and `viewer_asked` saying whether the
    caller is asking too."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        page_number = max(0, int(request.GET.get('page_number', 0)))
        page_size = max(1, min(int(request.GET.get('page_size', 20)), 30))
    except (TypeError, ValueError):
        page_number, page_size = 0, 20

    # One extra tells us whether another page follows.
    groups = get_grouped_seeks_for_followers(
        user_obj, limit=page_size + 1, offset=page_number * page_size,
    )
    return JsonResponse({
        'seeks': [
            {
                **_seek_dict(group['seek']),
                'other_seekers_count': group['other_seekers'],
                'viewer_asked': group['viewer_asked'],
            }
            for group in groups[:page_size]
        ],
        'has_more': len(groups) > page_size,
    }, status=200)


@csrf_exempt
@firebase_user_required
def common_seeks_view(request, user_info=None, user_obj=None):
    """GET /seeks/common/?limit= → global pool of popular seek query texts,
    not scoped to the viewer's follow graph. Used by onboarding surfaces
    (the 'which products are you looking for' pill picker, and the
    Add-Review picker's fallback) where a brand-new user has no follows
    yet to draw seeks from."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        limit = max(1, min(int(request.GET.get('limit', 30)), 60))
    except (TypeError, ValueError):
        limit = 30
    return JsonResponse({'seeks': get_common_seek_pool(limit=limit)}, status=200)


@csrf_exempt
@firebase_user_required
def my_seeks_view(request, user_info=None, user_obj=None):
    """GET /seeks/mine/ → the caller's own open seek requests they've asked followers about."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    seeks = (SeekRequest.objects
        .filter(user=user_obj, asked_publicly=True, status='open')
        .select_related('matched_product')
        .order_by('-last_seen_at'))
    return JsonResponse({'seeks': [
        {
            'id': s.id, 'query_text': s.query_text, 'created_at': s.created_at.isoformat(),
            **_matched_product_fields(s),
        }
        for s in seeks
    ]}, status=200)


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def create_seek_view(request, user_info=None, user_obj=None):
    """POST /seeks/ → voluntarily create a seek request directly (not via a
    search that came up empty), and immediately mark it asked — typing it
    here is itself the consent to show followers who's asking."""
    try:
        data = json.loads(request.body.decode('utf-8'))
    except json.JSONDecodeError:
        return HttpResponseBadRequest(json.dumps({'error': 'Invalid JSON'}), content_type='application/json')

    query_text = (data.get('query_text') or '').strip()
    if not query_text:
        return HttpResponseBadRequest(json.dumps({'error': 'query_text is required'}), content_type='application/json')

    matched_product = None
    matched_product_id = data.get('matched_product_id')
    if matched_product_id:
        matched_product = Product.objects.filter(id=matched_product_id).first()

    seek = log_or_touch_seek(user_obj, query_text, has_local_results=False, matched_product=matched_product)
    if bool(data.get('added_during_onboarding')):
        seek.added_during_onboarding = True
        seek.save(update_fields=['added_during_onboarding'])
    mark_seek_asked(seek)
    return JsonResponse({'seek': _seek_dict(seek)}, status=201)


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def ask_seek_view(request, user_info=None, user_obj=None, seek_id=None):
    """POST /seeks/<id>/ask/ → consent step: attach the user's identity to the seek."""
    seek = get_object_or_404(SeekRequest, id=seek_id, user=user_obj)
    mark_seek_asked(seek)
    return JsonResponse({'asked_publicly': True, 'asked_at': seek.asked_at.isoformat()}, status=200)


@csrf_exempt
@api_view(['PATCH', 'DELETE'])
@firebase_user_required
def seek_detail_view(request, user_info=None, user_obj=None, seek_id=None):
    """PATCH /seeks/<id>/ {"query_text"} → reword your own seek. A product
    ask reworded is about something else now, so it loses the product.
    DELETE /seeks/<id>/ → dismiss/cancel your own seek."""
    seek = get_object_or_404(SeekRequest, id=seek_id, user=user_obj)
    if request.method == 'PATCH':
        query_text = (request.data.get('query_text') or '').strip()[:255]
        if not query_text:
            return JsonResponse({'error': 'query_text is required'}, status=400)
        normalized = query_text.lower()
        if normalized != seek.normalized_query:
            if (SeekRequest.objects.filter(user=user_obj, normalized_query=normalized, status='open')
                    .exclude(id=seek.id).exists()):
                return JsonResponse({'error': "You're already asking about this."}, status=409)
            seek.matched_product = None
        seek.query_text = query_text
        seek.normalized_query = normalized
        seek.save(update_fields=['query_text', 'normalized_query', 'matched_product'])
        return JsonResponse({'seek': _seek_dict(seek)}, status=200)

    seek.status = 'dismissed'
    seek.save(update_fields=['status'])
    return JsonResponse({'message': 'Seek dismissed'}, status=200)


@csrf_exempt
@firebase_user_required
def feed(request, user_info=None, user_obj=None):
    qs = get_feed_queryset(user_obj).order_by('-created_at')
    page_number = int(request.GET.get('page_number', 0))
    page_size = int(request.GET.get('page_size', 20))
    if request.GET.get('group') == 'product':
        # One card per product (current app); older builds get one entry
        # per review below.
        product_rows = (
            get_feed_queryset(user_obj).order_by()
            .values('product_id').annotate(latest=Max('created_at'))
            .order_by('-latest')
        )
        total = product_rows.count()
        start = page_number * page_size
        product_ids = [r['product_id'] for r in product_rows[start:start + page_size]]
        products = _friend_product_cards(
            user_obj, get_feed_queryset(user_obj).filter(product_id__in=product_ids),
        )
        control_data = {'page_size': page_size, 'current_page': page_number, 'max_page': (total + page_size - 1) // page_size}
        return JsonResponse({'control_data': control_data, 'products': products})
    total = qs.count()
    start = (page_number)*page_size
    items = qs[start:start+page_size]
    products = [_review_dict(i) for i in items]
    control_data = {'page_size': page_size, 'current_page': page_number, 'max_page': (total+page_size-1)//page_size}
    return JsonResponse({'control_data': control_data, 'products': products})


@csrf_exempt
@firebase_user_required
def community_feed_view(request, user_info=None, user_obj=None):
    """GET /feed/community/?page_number=&page_size= → paginated "from the
    community" filler for the home feed, below the viewer's own following
    feed. Aggregated per product (a review count, not any single reviewer's
    identity) from everyone the viewer doesn't follow and isn't blocked by
    — public and private accounts alike — excluding products the viewer
    or anyone they follow has reviewed (those are in the following feed).
    Most-recently-reviewed first."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        page_number = max(0, int(request.GET.get('page_number', 0)))
        page_size = max(1, min(int(request.GET.get('page_size', 20)), 60))
    except (TypeError, ValueError):
        page_number, page_size = 0, 20

    following_ids = get_following_ids(user_obj)
    blocked_ids = get_blocked_user_ids(user_obj)
    # Products the viewer or anyone they follow reviewed already show in
    # the following feed above — don't repeat them down here. Only real
    # reviews count, here and below: a bare "I use this" mark lists nothing.
    reviewed = Review.objects.filter(rating__isnull=False)
    reviewed_ids = list(
        reviewed.filter(Q(user=user_obj) | Q(user_id__in=following_ids))
        .values_list('product_id', flat=True).distinct()
    )

    community_qs = (
        reviewed
        .exclude(user_id__in=following_ids)
        .exclude(user_id=user_obj.id)
        .exclude(user_id__in=blocked_ids)
        .exclude(product_id__in=reviewed_ids)
    )

    start = page_number * page_size
    community_counts = (
        community_qs.values('product_id')
        .annotate(review_count=Count('id', distinct=True), latest=Max('created_at'))
        .order_by('-latest', '-review_count')
    )
    community_page = list(community_counts[start:start + page_size])
    products_by_id = {
        p.id: p for p in Product.objects.filter(id__in=[r['product_id'] for r in community_page])
    }
    items = [
        _product_card_dict(products_by_id[row['product_id']], row['review_count'])
        for row in community_page
        if row['product_id'] in products_by_id
    ]
    return JsonResponse({
        'products': items,
        'has_more': community_counts.count() > start + page_size,
    }, status=200)


# --- Guest (logged-out) endpoints ------------------------------------------
# Read-only, no token. Separate from the logged-in views above so those stay
# untouched (and older app builds unaffected). Only public accounts' reviews
# are read; see the guest section of core/healper.py.

PUBLIC_MAX_PAGES = 3
PUBLIC_FEED_CACHE_SECONDS = 300


def _public_page_params(request):
    try:
        page_number = max(0, int(request.GET.get('page_number', 0)))
        page_size = max(1, min(int(request.GET.get('page_size', 20)), 30))
    except (TypeError, ValueError):
        page_number, page_size = 0, 20
    return page_number, page_size


def _public_product_page(rows, page_number, page_size):
    """Product cards for one page of `get_public_product_rows` output,
    stopping for good after PUBLIC_MAX_PAGES — guests see the rest after
    logging in."""
    if page_number >= PUBLIC_MAX_PAGES:
        return {'products': [], 'has_more': False}
    start = page_number * page_size
    page = list(rows[start:start + page_size])
    products_by_id = {
        p.id: p for p in Product.objects.filter(id__in=[r['product_id'] for r in page])
    }
    items = [
        _product_card_dict(products_by_id[row['product_id']], row['review_count'])
        for row in page
        if row['product_id'] in products_by_id
    ]
    has_more = page_number + 1 < PUBLIC_MAX_PAGES and rows.count() > start + page_size
    return {'products': items, 'has_more': has_more}


@csrf_exempt
@public_rate_limit()
def public_feed_view(request):
    """GET /public/feed/?page_number=&page_size= → the logged-out Home grid:
    products reviewed by public accounts, most reviewed first. Cached
    briefly since every guest sees the same thing."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    page_number, page_size = _public_page_params(request)
    cache_key = f'public-feed:{page_number}:{page_size}'
    payload = cache.get(cache_key)
    if payload is None:
        rows = get_public_product_rows(get_public_reviews_queryset())
        payload = _public_product_page(rows, page_number, page_size)
        cache.set(cache_key, payload, PUBLIC_FEED_CACHE_SECONDS)
    return JsonResponse(payload, status=200)


@csrf_exempt
@public_rate_limit()
def public_search_view(request):
    """GET /public/search/?q= → logged-out search: CircleFinds products
    reviewed by public accounts only. No Amazon fallback and no seek is
    logged — both need a user."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    q = request.GET.get('q', '').strip()
    if not q:
        return JsonResponse({'query': q, 'products': [], 'has_more': False}, status=200)
    page_number, page_size = _public_page_params(request)
    rows = get_public_product_rows(get_public_search_queryset(q))
    return JsonResponse({'query': q, **_public_product_page(rows, page_number, page_size)}, status=200)


@csrf_exempt
@public_rate_limit()
def public_product_view(request, product_id=None):
    """GET /public/products/<id>/ → the logged-out Product Detail preview:
    the product, its overall rating/count, the newest few public-account
    reviews (first name + photo only — no user id or username), and how
    many more are locked behind login."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        product = Product.objects.get(id=product_id)
    except Product.DoesNotExist:
        return JsonResponse({'error': 'Product not found'}, status=404)

    shown, total = get_public_product_preview_reviews(product)
    reviews = [
        {
            'id': review.id,
            'rating': review.rating,
            'review_text': review.review_text,
            'created_at': review.created_at.isoformat(),
            'owner_name': (review.user.first_name or '').strip() or review.user.user_name,
            'owner_profile_photo': review.user.profile_photo.url if review.user.profile_photo and hasattr(review.user.profile_photo, 'url') else '',
            'like_count': review.likes.count(),
        }
        for review in shown
    ]
    return JsonResponse({
        'product': {
            'id': product.id,
            'product_title': product.product_title,
            'product_description': product.product_description,
            'category': product.category,
            'product_link': product.product_link,
            'product_photo': product.product_photo.url if product.product_photo and hasattr(product.product_photo, 'url') else '',
            'average_rating': product.average_rating,
            'review_count': product.review_count or total,
        },
        'reviews': reviews,
        'locked_count': max(0, total - len(reviews)),
    }, status=200)


@csrf_exempt
@public_rate_limit()
def public_product_ai_summary_view(request, product_id=None):
    """GET /public/products/<id>/ai-summary/ → the same shape as the
    logged-in AI summary, but only what's already stored (empty if none
    yet): never calls OpenAI. The app limits guests to 3 products."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        product = Product.objects.get(id=product_id)
    except Product.DoesNotExist:
        return JsonResponse({'error': 'Product not found'}, status=404)

    return JsonResponse(_ai_summary_json(get_cached_product_ai_summary(product)), status=200)


# Types app builds before push notifications know how to show. Older
# builds would render anything else as "asked for a review on", so they
# only get these; newer builds pass ?v=2. 'ask_answered' replaced
# 'review_added' for followers who'd asked, so older builds still get it,
# shown as the 'review_added' it would have been.
LEGACY_NOTIFICATION_TYPES = ('review_added', 'ask_posted', 'ask_answered')
LEGACY_TYPE_ALIASES = {'ask_answered': 'review_added'}


def _is_legacy_client(request):
    return request.GET.get('v') != '2'


def _visible_notifications(request, user_obj):
    qs = Notification.objects.filter(recipient=user_obj)
    if _is_legacy_client(request):
        qs = qs.filter(type__in=LEGACY_NOTIFICATION_TYPES)
    return qs


def _notification_dict(n, legacy=False):
    actor = n.actor
    actor_full_name = f"{actor.first_name or ''} {actor.last_name or ''}".strip()
    data = {
        'id': n.id,
        'type': LEGACY_TYPE_ALIASES.get(n.type, n.type) if legacy else n.type,
        'created_at': n.created_at.isoformat(),
        'read': n.read_at is not None,
        'actor_id': actor.id,
        'actor_user_name': actor.user_name,
        'actor_name': actor_full_name if actor_full_name else actor.user_name,
        'actor_profile_photo': actor.profile_photo.url if actor.profile_photo and hasattr(actor.profile_photo, 'url') else '',
    }

    product = None
    if n.review_id:
        product = n.review.product
    if n.seek_request_id:
        data['query_text'] = n.seek_request.query_text
        product = product or n.seek_request.matched_product

    if product:
        data.update({
            'product_id': product.id,
            'product_title': product.product_title,
            'product_photo': product.product_photo.url if product.product_photo and hasattr(product.product_photo, 'url') else '',
        })
    else:
        data.update({'product_id': None, 'product_title': None, 'product_photo': None})

    return data


@csrf_exempt
@firebase_user_required
def notifications_view(request, user_info=None, user_obj=None):
    """GET /notifications/?page_number=&page_size=&v=2 → the viewer's own
    notifications, newest first, paginated the same way as feed()."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    try:
        page_number = max(0, int(request.GET.get('page_number', 0)))
        page_size = max(1, min(int(request.GET.get('page_size', 20)), 60))
    except (TypeError, ValueError):
        page_number, page_size = 0, 20

    qs = (
        _visible_notifications(request, user_obj)
        .select_related('actor', 'review__product', 'seek_request__matched_product')
    )
    total = qs.count()
    start = page_number * page_size
    items = qs[start:start + page_size]
    control_data = {
        'page_size': page_size,
        'current_page': page_number,
        'max_page': (total + page_size - 1) // page_size,
    }
    return JsonResponse({
        'control_data': control_data,
        'notifications': [_notification_dict(n, legacy=_is_legacy_client(request)) for n in items],
    }, status=200)


@firebase_user_required
def notifications_unread_count_view(request, user_info=None, user_obj=None):
    """GET /notifications/unread-count/ → badge count for the Home bell icon."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])
    count = _visible_notifications(request, user_obj).filter(read_at__isnull=True).count()
    return JsonResponse({'count': count}, status=200)


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def notifications_mark_read_view(request, user_info=None, user_obj=None):
    """POST /notifications/mark-read/ → marks every unread notification for
    the viewer as read (called once the notifications page finishes
    loading, clearing the Home badge). Read rows never get a push."""
    marked = Notification.objects.filter(
        recipient=user_obj, read_at__isnull=True,
    ).update(read_at=timezone.now())
    return JsonResponse({'marked': marked}, status=200)


NOTIFICATION_SETTING_FIELDS = ('answers_and_requests', 'likes_and_followers', 'friends_asks')


@csrf_exempt
@api_view(['GET', 'PUT'])
@firebase_user_required
def notification_settings_view(request, user_info=None, user_obj=None):
    """GET/PUT /notifications/settings/ → the three push switches, one per
    tier. PUT takes any subset of them."""
    prefs = NotificationSettings.for_user(user_obj)
    if request.method == 'PUT':
        changed = []
        for field in NOTIFICATION_SETTING_FIELDS:
            if field in request.data:
                setattr(prefs, field, str(request.data[field]).lower() in ('1', 'true', 'yes'))
                changed.append(field)
        if changed:
            prefs.save(update_fields=changed)
    return JsonResponse({field: getattr(prefs, field) for field in NOTIFICATION_SETTING_FIELDS}, status=200)


@csrf_exempt
@api_view(['POST'])
@firebase_user_required
def notification_push_opened_view(request, user_info=None, user_obj=None):
    """POST /notifications/push-opened/ {"log_id"} → the user tapped a push."""
    try:
        log_id = int(request.data.get('log_id'))
    except (TypeError, ValueError):
        return JsonResponse({'error': 'log_id is required'}, status=400)
    return JsonResponse({'ok': mark_push_opened(user_obj, log_id)}, status=200)


@csrf_exempt
@api_view(['POST', 'DELETE'])
@firebase_user_required
def device_token_view(request, user_info=None, user_obj=None):
    """POST /devices/ {"token", "platform", "utc_offset_minutes"} → registers
    this install for pushes (sent on every launch, which also keeps the
    time zone current). DELETE /devices/ {"token"} → on logout."""
    token = (request.data.get('token') or '').strip()
    if not token:
        return JsonResponse({'error': 'token is required'}, status=400)

    if request.method == 'DELETE':
        DeviceToken.objects.filter(user=user_obj, token=token).delete()
        return JsonResponse({'message': 'Device removed'}, status=200)

    platform = (request.data.get('platform') or '').strip().lower()
    if platform not in ('ios', 'android'):
        platform = ''
    DeviceToken.objects.update_or_create(token=token, defaults={'user': user_obj, 'platform': platform})

    offset = request.data.get('utc_offset_minutes')
    try:
        offset = int(offset)
    except (TypeError, ValueError):
        offset = None
    if offset is not None and -14 * 60 <= offset <= 14 * 60:
        prefs = NotificationSettings.for_user(user_obj)
        if prefs.utc_offset_minutes != offset:
            prefs.utc_offset_minutes = offset
            prefs.save(update_fields=['utc_offset_minutes'])
    return JsonResponse({'message': 'Device registered'}, status=200)


@csrf_exempt
@admin_api_required
def run_push_jobs_view(request):
    """POST /helper/run-push-jobs/ → one push scheduler tick, for an
    external timer if the in-process ticker (wsgi.py) is ever off."""
    if request.method != 'POST':
        return HttpResponseNotAllowed(['POST'])
    sent = run_push_jobs()
    return JsonResponse({'ran': sent is not None, 'sent': sent or 0}, status=200)


@csrf_exempt
@admin_api_required
def backfill_product_descriptions_view(request):
    if request.method not in ['GET', 'POST']:
        return HttpResponseNotAllowed(['GET', 'POST'])

    limit_raw = request.GET.get('limit') or request.POST.get('limit') or '100'
    try:
        limit = max(1, int(limit_raw))
    except (TypeError, ValueError):
        limit = 100

    products = Product.objects.filter(
        Q(product_description__isnull=True) | Q(product_description=''),
    ).exclude(product_link='').order_by('id')[:limit]

    scanned = 0
    updated = 0
    skipped = 0
    failed = []

    for product in products:
        scanned += 1
        try:
            og_details = get_link_metadata(product.product_link) or {}
            description = (og_details.get('description') or '').strip()

            if not description:
                skipped += 1
                continue

            product.product_description = description
            product.save(update_fields=['product_description', 'last_updated_at'])
            updated += 1
        except Exception as exc:
            failed.append({
                'product_id': product.id,
                'product_link': product.product_link,
                'error': str(exc),
            })

    return JsonResponse({
        'message': 'Product description backfill completed',
        'limit': limit,
        'scanned': scanned,
        'updated': updated,
        'skipped': skipped,
        'failed_count': len(failed),
        'failed': failed,
    }, status=200)


@csrf_exempt
@admin_api_required
def backfill_product_ratings_view(request):
    """Recomputes average_rating/review_count for every product. Reviews
    keep these current on their own; this is for products whose reviews
    predate the columns (or to repair them)."""
    if request.method not in ['GET', 'POST']:
        return HttpResponseNotAllowed(['GET', 'POST'])

    products = list(
        Product.objects.annotate(
            computed_average=Avg('reviews__rating'),
            computed_count=Count('reviews'),
        )
    )
    changed = []
    for product in products:
        if (product.average_rating, product.review_count) != (
            product.computed_average, product.computed_count,
        ):
            product.average_rating = product.computed_average
            product.review_count = product.computed_count
            changed.append(product)
    Product.objects.bulk_update(changed, ['average_rating', 'review_count'], batch_size=500)

    return JsonResponse({
        'message': 'Product rating backfill completed',
        'scanned': len(products),
        'updated': len(changed),
        'with_reviews': sum(1 for p in products if p.computed_count),
    }, status=200)


@csrf_exempt
@admin_api_required
def export_data_view(request):
    """Dumps the whole database (all core tables + admin accounts) as one
    JSON file, ids included, for loading into another database via
    import_data_view."""
    if request.method != 'GET':
        return HttpResponseNotAllowed(['GET'])

    payload = export_data()
    filename = f"circlefinds-export-{timezone.now():%Y%m%d-%H%M%S}.json"
    response = JsonResponse(payload, encoder=ExportJSONEncoder, json_dumps_params={'indent': 2})
    response['Content-Disposition'] = f'attachment; filename="{filename}"'
    return response


@csrf_exempt
@admin_api_required
def import_data_view(request):
    """Loads an export_data_view file. Send it as multipart field `file`
    (no size limit) or as the raw JSON body (capped by
    DATA_UPLOAD_MAX_MEMORY_SIZE). Pass ?replace=true to wipe a target
    that already has data."""
    if request.method != 'POST':
        return HttpResponseNotAllowed(['POST'])

    try:
        upload = request.FILES.get('file')
        payload = json.load(upload) if upload else json.loads(request.body)
    except RequestDataTooBig:
        return JsonResponse({'error': 'Body too large; upload it as multipart field "file"'}, status=413)
    except (ValueError, UnicodeDecodeError):
        return JsonResponse({'error': 'Invalid JSON'}, status=400)

    replace = request.GET.get('replace', '').lower() == 'true'
    try:
        result = import_data(payload, replace=replace)
    except DataImportError as e:
        return JsonResponse({'error': str(e)}, status=400)

    return JsonResponse({'message': 'Import completed', **result}, status=200)


@csrf_exempt
@admin_api_required
def backfill_product_images_view(request):
    if request.method not in ['GET', 'POST']:
        return HttpResponseNotAllowed(['GET', 'POST'])

    params = request.GET if request.method == 'GET' else request.POST
    mode = (params.get('mode') or 'empty').strip().lower()
    product_id = params.get('product_id')
    limit_raw = params.get('limit', '100')

    try:
        limit = max(1, int(limit_raw))
    except (TypeError, ValueError):
        limit = 100

    if product_id:
        qs = Product.objects.filter(id=product_id)
        effective_mode = 'specific'
    else:
        qs = Product.objects.exclude(product_link='')
        if mode == 'all':
            effective_mode = 'all'
        else:
            effective_mode = 'empty'
            qs = qs.filter(Q(product_photo='') | Q(product_photo__isnull=True))

        qs = qs.order_by('id')[:limit]

    products = list(qs)

    scanned = 0
    updated = 0
    skipped = 0
    failed = []

    for product in products:
        scanned += 1
        try:
            og_details = get_link_metadata(product.product_link) or {}
            og_image_url = (og_details.get('image') or '').strip()

            if not og_image_url:
                skipped += 1
                continue

            resp = requests.get(og_image_url, timeout=20)
            resp.raise_for_status()
            ext = os.path.splitext(og_image_url)[1] or '.jpg'
            filename = f"{uuid.uuid4().hex}{ext}"
            product.product_photo = ContentFile(resp.content, name=filename)
            product.save(update_fields=['product_photo', 'last_updated_at'])
            updated += 1
        except Exception as exc:
            failed.append({
                'product_id': product.id,
                'product_link': product.product_link,
                'error': str(exc),
            })

    return JsonResponse({
        'message': 'Product image backfill completed',
        'mode': effective_mode,
        'product_id': product_id,
        'limit': limit,
        'scanned': scanned,
        'updated': updated,
        'skipped': skipped,
        'failed_count': len(failed),
        'failed': failed,
    }, status=200)


@staff_member_required
def customer_retention_dashboard_view(request):
    """GET /admin/retention/ → standalone (non-Django-admin) HTML page of
    per-user retention signals: when they joined, and the last time each of
    add-a-review / search / ask-for-a-review happened. Gated by
    @staff_member_required — the same login session as /admin/, so anyone
    not already signed in there gets redirected to the admin login page
    first, same as any Django admin page."""
    users = (
        User.objects.all()
        .annotate(
            last_review_at=Max('reviews__created_at'),
            last_search_at=Max('seek_requests__last_seen_at'),
            last_asked_at=Max('seek_requests__asked_at', filter=Q(seek_requests__asked_publicly=True)),
        )
        .order_by('-created_at')
    )
    return render(request, 'customer_retention.html', {'users': users})


# Admin console sections: (title, note, AppConfig fields). Every editable
# AppConfig field belongs to exactly one section — see AdminConsoleForm.
ADMIN_CONSOLE_SECTIONS = [
    ('Push notifications', 'Paused pushes still show in the app\'s notification list. Nothing queues up while '
     'paused, so resuming never sends a backlog.', [
        'push_enabled', 'push_tier1_enabled', 'push_tier2_enabled', 'push_tier3_enabled',
    ]),
    ('Push timing and limits', 'Hours are 0–23 in each user\'s own time zone.', [
        'quiet_hours_start', 'quiet_hours_end', 'evening_push_hour', 'push_daily_cap_tier23',
        'like_pushes_per_day', 'like_merge_hours', 'digest_skips_before_weekly', 'can_help_per_friend_days',
        'notification_prompt_cooldown_days',
    ]),
    ('Onboarding and home', '', [
        'min_follows_to_continue_onboarding', 'min_following_for_home_suggestions_below_feed',
        'min_app_opens_before_contacts_prompt', 'min_following_before_contacts_prompt',
    ]),
    ('AI summary', '', ['ai_summary_internet_refresh_days', 'ai_summary_community_refresh_days']),
    ('Forced update', 'Raise only after that build is live on both stores — older builds get blocked.', [
        'min_supported_build_ios', 'min_supported_build_android',
    ]),
]

ADMIN_CONSOLE_LABELS = {
    'push_enabled': ('All push notifications', 'Master switch.'),
    'push_tier1_enabled': ('Tier 1 — answers and requests', 'Ask answered, follow requests, request accepted.'),
    'push_tier2_enabled': ('Tier 2 — likes and followers', ''),
    'push_tier3_enabled': ("Tier 3 — friends' asks", 'Daily digest, and "you\'ve reviewed it".'),
    'quiet_hours_start': ('Quiet hours start', 'Everything is held from this hour…'),
    'quiet_hours_end': ('Quiet hours end', '…until this hour. Same value as start turns quiet hours off.'),
    'evening_push_hour': ('Evening hour', "When the friends' asks digest and new-followers batch go out."),
    'push_daily_cap_tier23': ('Tier 2 + 3 pushes per day', 'Per user. Tier 1 is never capped.'),
    'like_pushes_per_day': ('Like pushes per day', ''),
    'like_merge_hours': ('Like merge window (hours)', 'Later likes on a review merge into one push.'),
    'digest_skips_before_weekly': ('Unopened digests before weekly', ''),
    'can_help_per_friend_days': ('"You\'ve reviewed it" — days per friend', ''),
    'notification_prompt_cooldown_days': ('Re-ask for permission after (days)', 'After a user says No in the app.'),
}


class AdminConsoleForm(forms.ModelForm):
    class Meta:
        model = AppConfig
        exclude = []

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        for name, field in self.fields.items():
            label, help_text = ADMIN_CONSOLE_LABELS.get(name, (None, None))
            if label:
                field.label = label
            if help_text:
                field.help_text = help_text
        for name in ('quiet_hours_start', 'quiet_hours_end', 'evening_push_hour'):
            self.fields[name].max_value = 23
            self.fields[name].widget.attrs['max'] = 23
            self.fields[name].validators.append(MaxValueValidator(23))


@staff_member_required
def admin_console_view(request):
    """GET/POST /admin/console/ → one page for every AppConfig setting,
    push notification controls first, plus push stats and a test send.
    Same staff login as /admin/."""
    from .models import PushLog

    config = AppConfig.load()
    form = AdminConsoleForm(instance=config)
    message = ''
    if request.method == 'POST' and request.POST.get('action') == 'test_push':
        target = User.objects.filter(user_name__iexact=(request.POST.get('user_name') or '').strip()).first()
        if target is None:
            message = 'No user with that username.'
        else:
            sent, why_not = send_test_push(
                target, (request.POST.get('body') or '').strip() or 'Test notification from CircleFinds',
            )
            message = f'Test push sent to {target.user_name}.' if sent else f'Not sent to {target.user_name}: {why_not}.'
    elif request.method == 'POST':
        form = AdminConsoleForm(request.POST, instance=config)
        if form.is_valid():
            form.save()
            return redirect(f"{request.path}?saved=1")
    if request.GET.get('saved'):
        message = 'Settings saved.'

    day_ago = timezone.now() - timedelta(hours=24)
    stats = {
        'sent_24h': PushLog.objects.filter(sent_at__gte=day_ago, tier__gt=0).count(),
        'opened_24h': PushLog.objects.filter(sent_at__gte=day_ago, opened_at__isnull=False).count(),
        'pending': Notification.objects.filter(push_state='pending').count(),
        'devices': DeviceToken.objects.count(),
        'users_with_devices': DeviceToken.objects.values('user_id').distinct().count(),
    }
    by_kind = (PushLog.objects.filter(sent_at__gte=day_ago, tier__gt=0)
        .values('kind').annotate(count=Count('id')).order_by('-count'))
    sections = [
        {'title': title, 'note': note, 'fields': [form[name] for name in names]}
        for title, note, names in ADMIN_CONSOLE_SECTIONS
    ]
    return render(request, 'admin_console.html', {
        'form': form,
        'sections': sections,
        'config': config,
        'stats': stats,
        'by_kind': by_kind,
        'recent': PushLog.objects.select_related('user').order_by('-sent_at')[:25],
        'message': message,
    })
