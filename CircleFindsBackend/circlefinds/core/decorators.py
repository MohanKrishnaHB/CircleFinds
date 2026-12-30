import json
from functools import wraps
from django.conf import settings
from django.core.cache import cache
from django.http import HttpResponseForbidden, HttpResponseBadRequest, JsonResponse
from .firebase_client import verify_firebase_token  # your existing function
from .models import User


def _get_firebase_user_info(request):
    """
    Shared helper:
    - Extracts token from Authorization header
    - Verifies via Firebase Admin SDK
    - Returns user_info dict or HttpResponse
    """
    auth_header = request.META.get('HTTP_AUTHORIZATION', '')
    token = None

    if auth_header and auth_header.startswith('Bearer '):
        token = auth_header.split(' ')[1]

    if not token:
        return HttpResponseBadRequest(
            json.dumps({'error': 'token required'}),
            content_type='application/json',
            status=401
        )

    try:
        user_info = verify_firebase_token(token)
    except Exception as e:
        print("Firebase token verification failed:", e)
        return HttpResponseForbidden(
            json.dumps({'error': 'Invalid token'}),
            content_type='application/json',
            status=401
        )

    return user_info


def firebase_auth_required(view_func):
    """
    Decorator:
    - Validates Firebase token
    - Attaches user_info to request and kwargs
    """

    @wraps(view_func)
    def wrapper(request, *args, **kwargs):
        user_info = _get_firebase_user_info(request)
        if isinstance(user_info, (HttpResponseBadRequest, HttpResponseForbidden)):
            return user_info

        request.user_info = user_info
        kwargs['user_info'] = user_info

        return view_func(request, *args, **kwargs)

    return wrapper


def firebase_user_required(view_func):
    """
    Decorator:
    - Validates Firebase token
    - Fetches corresponding User object
    - Passes both user_info and user_obj to view
    """

    @wraps(view_func)
    def wrapper(request, *args, **kwargs):
        user_info = _get_firebase_user_info(request)
        if isinstance(user_info, (HttpResponseBadRequest, HttpResponseForbidden)):
            return user_info

        if not user_info.get('user_id'):
            return HttpResponseBadRequest(
                json.dumps({'error': 'Invalid token or missing user_id'}),
                content_type='application/json'
            )

        try:
            user = User.objects.get(user_id=user_info.get('user_id'))
        except User.DoesNotExist:
            return HttpResponseBadRequest(
                json.dumps({'error': 'User not found'}),
                content_type='application/json'
            )

        request.user_info = user_info
        request.user_obj = user
        kwargs['user_info'] = user_info
        kwargs['user_obj'] = user

        return view_func(request, *args, **kwargs)

    return wrapper


def admin_api_required(view_func):
    """
    Protects ops-only helper endpoints with a shared secret sent via X-Admin-Key.
    Endpoints are disabled when ADMIN_HELPER_API_KEY is not configured.
    """

    @wraps(view_func)
    def wrapper(request, *args, **kwargs):
        expected = getattr(settings, 'ADMIN_HELPER_API_KEY', '')
        if not expected:
            return JsonResponse({'error': 'Helper endpoints are disabled'}, status=403)

        provided = request.headers.get('X-Admin-Key', '')
        if provided != expected:
            return JsonResponse({'error': 'Unauthorized'}, status=401)

        return view_func(request, *args, **kwargs)

    return wrapper


def public_rate_limit(limit=60, window_seconds=60):
    """
    Per-IP fixed-window throttle for the logged-out /public/ endpoints,
    which have no token to tie abuse to. Returns 429 once an IP has made
    `limit` requests within the current window. Uses the default cache, so
    the count is per cache backend (per worker with LocMemCache).
    """

    def decorator(view_func):
        @wraps(view_func)
        def wrapper(request, *args, **kwargs):
            forwarded = request.META.get('HTTP_X_FORWARDED_FOR', '')
            ip = forwarded.split(',')[0].strip() or request.META.get('REMOTE_ADDR', '')
            key = f'public-rate-limit:{ip}'
            cache.add(key, 0, window_seconds)
            try:
                count = cache.incr(key)
            except ValueError:
                # Window expired between add() and incr() — start a new one.
                cache.set(key, 1, window_seconds)
                count = 1
            if count > limit:
                return JsonResponse({'error': 'Too many requests'}, status=429)
            return view_func(request, *args, **kwargs)

        return wrapper

    return decorator
