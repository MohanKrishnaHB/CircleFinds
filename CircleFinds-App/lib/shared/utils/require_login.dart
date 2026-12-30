import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/state/session_controller.dart';
import '../../features/auth/login_sheet.dart';

/// Runs [then] straight away for a logged-in user. A guest gets the login
/// sheet titled [title] first, and [then] runs only if they sign in to an
/// existing account and land back on this page (see showLoginSheet).
Future<void> requireLogin(
  BuildContext context, {
  required String title,
  FutureOr<void> Function()? then,
}) async {
  final session = context.read<SessionController>();
  if (!session.isGuest) {
    await then?.call();
    return;
  }
  final loggedIn = await showLoginSheet(context, title: title);
  if (loggedIn && context.mounted) await then?.call();
}
