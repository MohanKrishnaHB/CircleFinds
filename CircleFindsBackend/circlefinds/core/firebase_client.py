"""
Helper to initialize firebase-admin and verify phone/OTP token from FlutterFlow/Firebase.
"""
import os
import json
import firebase_admin
from firebase_admin import auth, credentials
from django.conf import settings

_firebase_app = None

def init_firebase():
    global _firebase_app
    if _firebase_app:
        return _firebase_app
    # prefer env JSON string first
    cred_path = settings.FIREBASE_SERVICE_ACCOUNT
    if os.path.exists(cred_path):
        cred = credentials.Certificate(cred_path)
    elif settings.FIREBASE_CREDENTIALS:
        cred_json = json.loads(settings.FIREBASE_CREDENTIALS)
        cred = credentials.Certificate(cred_json)
    else:
        raise RuntimeError('Firebase credentials not found. Put service account at %s or set FIREBASE_CREDENTIALS env var' % cred_path)
    _firebase_app = firebase_admin.initialize_app(cred)
    return _firebase_app

def verify_firebase_token(id_token):
    init_firebase()
    try:
        decoded = auth.verify_id_token(id_token)
        return decoded
    except Exception as e:
        raise
