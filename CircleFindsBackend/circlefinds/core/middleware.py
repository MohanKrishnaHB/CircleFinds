"""
Middleware to parse Authorization: Bearer <firebase-id-token> OR our own JWT
It will set request.firebase_user to the decoded firebase token if available
and request.user_obj to a User object (db) if exists.
"""
from django.utils.deprecation import MiddlewareMixin
from django.conf import settings
from .firebase_client import verify_firebase_token
from .models import User
import jwt

class FirebaseAuthMiddleware(MiddlewareMixin):
    def process_request(self, request):
        auth_header = request.META.get('HTTP_AUTHORIZATION', '')
        request.firebase_user = None
        request.user_obj = None
        if not auth_header:
            return
        parts = auth_header.split()
        if len(parts) != 2:
            return
        token = parts[1]
        # try firebase token first
        try:
            decoded = verify_firebase_token(token)
            request.firebase_user = decoded
            # decoded may contain phone_number
            phone_number = decoded.get('phone_number') or decoded.get('phone')
            if phone_number:
                # find user by phone
                # phone_number stored as digits only maybe - store with country code too (kept simple)
                # try to match by trailing digits
                try:
                    user = User.objects.filter(phone_number__endswith=phone_number[-8:]).first()
                    if user:
                        request.user_obj = user
                except Exception:
                    pass
            return
        except Exception:
            pass
        # fallback: try our own JWT
        try:
            payload = jwt.decode(token, settings.JWT_SECRET, algorithms=[settings.JWT_ALGORITHM])
            # payload should contain user_pk
            user_pk = payload.get('user_pk')
            if user_pk:
                try:
                    request.user_obj = User.objects.get(pk=user_pk)
                except User.DoesNotExist:
                    request.user_obj = None
        except Exception:
            return
