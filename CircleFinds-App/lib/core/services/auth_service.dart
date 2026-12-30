import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

class AuthService {
  ConfirmationResult? _webConfirmation;
  String? _verificationId;
  bool _phoneAuthConfigured = false;

  /// Captured from Android's SMS Retriever auto-verification
  /// (verificationCompleted) — held until the user taps Submit rather than
  /// signed in with immediately, so auto-reading a code never also
  /// auto-submits it (see verifySmsCode).
  PhoneAuthCredential? _autoRetrievedCredential;

  /// Set by VerifyOtpPage while it's on screen, so verificationCompleted can
  /// visibly populate the OTP field with what Android's SMS Retriever
  /// auto-read — sign-in itself still waits for the user to tap Submit.
  void Function(String smsCode)? onAutoRetrievedCode;

  /// True when Firebase already has a signed-in phone user for this OTP flow.
  bool get isPhoneSignInComplete =>
      FirebaseAuth.instance.currentUser != null;

  Future<void> initializeFirebase() async {
    // Firebase is initialized in main() before runApp — just configure phone auth.
    await _configurePhoneAuth();
  }

  Future<void> _configurePhoneAuth() async {
    if (kIsWeb || _phoneAuthConfigured) return;
    try {
      // Never force the browser reCAPTCHA flow (Android). Use Play Integrity / silent verify.
      await FirebaseAuth.instance.setSettings(
        forceRecaptchaFlow: false,
      );
      // Preload in-app reCAPTCHA when Firebase falls back (avoids extra browser hops).
      await FirebaseAuth.instance.initializeRecaptchaConfig();
    } catch (_) {
      // Ignore platform-specific auth settings errors.
    }
    _phoneAuthConfigured = true;
  }

  String _friendlyPhoneError(FirebaseAuthException error) {
    // The friendly text below hides which Firebase error it was.
    debugPrint('Phone auth failed: ${error.code}: ${error.message}');
    final message = error.message ?? 'Unable to send OTP';
    final normalized = message.toLowerCase();

    if (normalized.contains('missing a valid app identifier') ||
        normalized.contains('play integrity') ||
        normalized.contains('recaptcha')) {
      return 'Phone sign-in could not verify this app build. A reCAPTCHA fallback is enabled, but Firebase may still need this Android debug signing key registered.';
    }

    if (normalized.contains('too-many-requests') ||
        normalized.contains('unusual activity') ||
        normalized.contains('blocked all requests from this device')) {
      return 'Google has temporarily blocked OTP requests from this device due to repeated attempts. Please wait a while before retrying, or use a Firebase test phone number for development.';
    }

    if (normalized.contains('invalid-phone-number')) {
      return 'Please enter a valid phone number with the selected country code.';
    }

    if (normalized.contains('apns') ||
        normalized.contains('app verification') ||
        normalized.contains('notification') ||
        normalized.contains('token has not been set yet')) {
      return 'iOS could not start phone verification right now. Please keep the app open, check internet, and try again. If it still fails, enable Push Notifications capability and APNs key/certificate for Firebase Phone Auth.';
    }

    if (error.code == 'session-expired' ||
        normalized.contains('sms code has expired') ||
        normalized.contains('expired')) {
      return 'This code has expired. Tap Resend OTP to get a new code and try again.';
    }

    if (error.code == 'invalid-verification-code') {
      return 'Invalid code. Please check the SMS and try again, or tap Resend OTP.';
    }

    return message;
  }

  Future<String?> currentToken({bool forceRefresh = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    return user?.getIdToken(forceRefresh);
  }

  Future<void> beginPhoneAuth({
    required String phoneNumber,
    required VoidCallback onCodeSent,
    required void Function(String message) onError,
  }) async {
    await initializeFirebase();

    if (kIsWeb) {
      try {
        _webConfirmation =
            await FirebaseAuth.instance.signInWithPhoneNumber(phoneNumber);
        onCodeSent();
      } on FirebaseAuthException catch (e) {
        onError(_friendlyPhoneError(e));
      }
      return;
    }

    _verificationId = null;
    _autoRetrievedCredential = null;
    final completer = Completer<void>();

    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: phoneNumber,
        timeout: const Duration(seconds: 60),
        verificationCompleted: (credential) async {
          // Deliberately does NOT sign in here. On some Android devices the
          // SMS Retriever fires this with enough delay that silently
          // completing sign-in out from under the user (while they're still
          // looking at the OTP field) reads as a confusing random jump to
          // the next screen. Populate the field and hold the credential —
          // verifySmsCode uses it once the user actually taps Submit.
          _autoRetrievedCredential = credential;
          final autoReadCode = credential.smsCode;
          if (autoReadCode != null && autoReadCode.isNotEmpty) {
            onAutoRetrievedCode?.call(autoReadCode);
          }
          if (!completer.isCompleted) completer.complete();
        },
        verificationFailed: (e) {
          onError(_friendlyPhoneError(e));
          if (!completer.isCompleted) completer.complete();
        },
        codeSent: (verificationId, _) {
          _verificationId = verificationId;
          onCodeSent();
          if (!completer.isCompleted) completer.complete();
        },
        codeAutoRetrievalTimeout: (_) {},
      );
    } on FirebaseAuthException catch (e) {
      onError(_friendlyPhoneError(e));
      if (!completer.isCompleted) completer.complete();
    } catch (e) {
      onError('Unable to start phone verification. Please try again.');
      if (!completer.isCompleted) completer.complete();
    }

    return completer.future.timeout(
      const Duration(seconds: 45),
      onTimeout: () {
        if (!completer.isCompleted) completer.complete();
        onError(
          'OTP request is taking too long. Please check your network and try again.',
        );
      },
    );
  }

  Future<String?> verifySmsCode(String smsCode) async {
    await initializeFirebase();

    if (smsCode.trim().isEmpty) {
      throw Exception('Please enter a valid OTP.');
    }

    try {
      UserCredential credential;
      if (kIsWeb) {
        final confirmation = _webConfirmation;
        if (confirmation == null) {
          throw Exception('OTP session expired. Please request a new OTP.');
        }
        credential = await confirmation.confirm(smsCode.trim());
      } else {
        // The code in the field may just be what Android's SMS Retriever
        // auto-read (never auto-submitted — see verificationCompleted) —
        // use that exact credential rather than re-deriving one, since a
        // fresh PhoneAuthProvider.credential needs a verificationId that
        // auto-retrieval may never have produced. Only when the field still
        // matches what was read, though — if the user edited it (correcting
        // a misread digit, or pasting a freshly resent code), respect what
        // they actually typed instead of a stale auto-read credential.
        final autoCredential = _autoRetrievedCredential;
        if (autoCredential != null && autoCredential.smsCode == smsCode.trim()) {
          credential = await FirebaseAuth.instance.signInWithCredential(autoCredential);
          _autoRetrievedCredential = null;
          _verificationId = null;
        } else {
          final verificationId = _verificationId;
          if (verificationId == null || verificationId.isEmpty) {
            throw Exception('OTP session expired. Please tap Resend OTP and try again.');
          }

          final authCredential = PhoneAuthProvider.credential(
            verificationId: verificationId,
            smsCode: smsCode.trim(),
          );
          credential = await FirebaseAuth.instance.signInWithCredential(
            authCredential,
          );
          _verificationId = null;
        }
      }

      return credential.user?.getIdToken(true);
    } on FirebaseAuthException catch (e) {
      throw Exception(_friendlyPhoneError(e));
    } catch (e) {
      rethrow;
    }
  }

  Future<void> signOut() => FirebaseAuth.instance.signOut();
}
