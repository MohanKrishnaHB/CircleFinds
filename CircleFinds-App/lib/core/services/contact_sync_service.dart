import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

import '../models/public_user.dart';
import '../state/session_controller.dart';

/// Shared by every "sync contacts" entry point in the app (onboarding, Home,
/// Search, Profile > Permissions) so the permission/hash/upload flow and its
/// copy live in exactly one place.
///
/// Privacy: phone numbers are hashed on-device (same MD5 scheme the backend
/// already uses for its own users' `phone_number_hash`) and only the hashes
/// are ever sent — a contact's raw number never leaves the phone.
class ContactSyncService {
  const ContactSyncService();

  static const String rationaleMessage =
      "We'll use your contacts to suggest friends and the products they "
      "recommend. The contacts are synced to our servers securely.";

  Future<ph.PermissionStatus> status() => ph.Permission.contacts.status;

  /// Full flow: OS permission prompt directly (no in-app pop-up first — only
  /// once permission has already been denied do we show anything of our own,
  /// a Settings-redirect since iOS/Android won't show the OS prompt again)
  /// -> read + hash contacts -> upload -> matched users. Returns null if the
  /// user declines or nothing was found; never throws on missing permission.
  Future<List<PublicUser>?> requestAndSync(
    BuildContext context,
    SessionController session,
  ) async {
    final current = await ph.Permission.contacts.status;

    if (current.isPermanentlyDenied || current.isRestricted) {
      if (context.mounted) await _showSettingsDialog(context);
      return null;
    }

    if (!current.isGranted) {
      final result = await ph.Permission.contacts.request();
      if (!result.isGranted) return null;
    }

    return _readHashAndSync(session);
  }

  Future<List<PublicUser>> _readHashAndSync(SessionController session) async {
    final contacts = await FlutterContacts.getAll(properties: {ContactProperty.phone});
    final viewerCountryCode =
        session.user?.countryCode.isNotEmpty == true ? session.user!.countryCode : '91';

    final hashes = <String>{};
    for (final contact in contacts) {
      for (final phone in contact.phones) {
        final hash = hashForNumber(phone.number, viewerCountryCode);
        if (hash != null) hashes.add(hash);
      }
    }
    if (hashes.isEmpty) return [];
    return session.apiService.syncContacts(session.token, hashes.toList());
  }

  /// Normalizes a raw contact number to the same E.164-ish string the
  /// backend hashes at registration (from Firebase's verified phone number),
  /// then hashes it the same way (`core.healper.hash_value`: plain MD5 hex
  /// digest). Exposed (not private) so a test can assert this stays byte-
  /// for-byte compatible with the backend — a silent formatting drift here
  /// would break every contact match without any error to notice.
  @visibleForTesting
  String? hashForNumber(String raw, String viewerCountryCode) {
    final normalized = normalizeForHash(raw, viewerCountryCode);
    if (normalized == null) return null;
    return md5.convert(utf8.encode(normalized)).toString();
  }

  /// Strips everything but digits/leading "+"; if there's no country code
  /// already, prepends the viewer's own — matching how the backend's own
  /// `phone_number_hash` is derived from a Firebase E.164 number, so the
  /// hash actually lines up with a real account's.
  @visibleForTesting
  String? normalizeForHash(String raw, String viewerCountryCode) {
    final digitsAndPlus = raw.replaceAll(RegExp(r'[^\d+]'), '');
    if (digitsAndPlus.isEmpty) return null;

    final String withCountry;
    if (digitsAndPlus.startsWith('+')) {
      withCountry = digitsAndPlus;
    } else {
      withCountry = '+$viewerCountryCode$digitsAndPlus';
    }

    final digitCount = withCountry.replaceAll('+', '').length;
    if (digitCount < 8 || digitCount > 15) return null;
    return withCountry;
  }

  Future<void> _showSettingsDialog(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Contacts access needed'),
        content: const Text(
          "You've turned off contacts access for CircleFinds. Go to Settings "
          "to allow it, then come back and tap Find again.",
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              ph.openAppSettings();
            },
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
  }

  void showHelpDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Why we ask for contacts'),
        content: const Text(rationaleMessage),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Got it')),
        ],
      ),
    );
  }
}
