import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/app_theme.dart';
import '../../core/config/app_config.dart';
import '../../core/avatars/avatars.dart';
import '../../core/state/session_controller.dart';
import '../../shared/widgets/profile_photo_picker.dart';
import '../home/app_shell.dart';
import 'follow_suggestions_page.dart';
import '../../shared/utils/toast.dart';

class RegisterPage extends StatefulWidget {
  const RegisterPage({
    super.key,
    this.countryCode = '+91',
    this.phoneNumber = '',
  });

  final String countryCode;
  final String phoneNumber;

  @override
  State<RegisterPage> createState() => _RegisterPageState();
}

enum _UsernameStatus { idle, checking, available, unavailable }

class _RegisterPageState extends State<RegisterPage> {
  final _formKey = GlobalKey<FormState>();
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _username = TextEditingController();
  final _usernameFocusNode = FocusNode();
  Timer? _debounce;

  // Starts on a random avatar; tap for a gallery photo, shuffle for another.
  ProfilePhotoChoice _photoChoice = ProfilePhotoChoice.avatar(Avatars.random());
  _UsernameStatus _status = _UsernameStatus.idle;
  String _statusMessage = '';
  bool _isSubmitting = false;
  bool _isPrivate = false;
  bool _termsAccepted = false;

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _username.dispose();
    _usernameFocusNode.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  String _trimNameEdges(String value) {
    return value
        .replaceFirst(RegExp(r'^\s+'), '')
        .replaceFirst(RegExp(r'\s+$'), '');
  }

  String? _validateFirstName(String? value) {
    if (value == null) return 'First name is required';
    final trimmed = _trimNameEdges(value);
    if (trimmed.isEmpty) return 'First name is required';
    if (trimmed.length < 2) return 'First name must be at least 2 characters';
    if (RegExp(r'^\d+$').hasMatch(trimmed)) {
      return 'First name cannot be numbers only';
    }
    return null;
  }

  String get _countryCodeDigits =>
      widget.countryCode.replaceAll(RegExp(r'[^\d]'), '');

  String _suggestUsername(String name) {
    final sanitized = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (sanitized.isEmpty) return '';
    final trimmed = sanitized.length > 20 ? sanitized.substring(0, 20) : sanitized;
    return RegExp(r'^[a-z]').hasMatch(trimmed) ? trimmed : 'user$trimmed';
  }

  String? _formatError(String value) {
    if (value.isEmpty) return 'Username is required';
    if (value.length < 3) return 'Must be at least 3 characters';
    if (value.length > 30) return 'Must be 30 characters or fewer';
    if (!RegExp(r'^[a-zA-Z]').hasMatch(value)) return 'Must start with a letter';
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(value)) {
      return 'Only letters, numbers, underscores, and hyphens allowed';
    }
    return null;
  }

  void _scheduleCheck(String value) {
    _debounce?.cancel();
    final formatError = _formatError(value);
    if (formatError != null) {
      setState(() {
        _status = _UsernameStatus.idle;
        _statusMessage = '';
      });
      return;
    }
    setState(() {
      _status = _UsernameStatus.checking;
      _statusMessage = '';
    });
    _debounce = Timer(const Duration(milliseconds: 450), () => _checkAvailability(value));
  }

  Future<void> _checkAvailability(String value) async {
    final session = context.read<SessionController>();
    final result = await session.apiService.checkUsernameAvailable(session.token, value);
    if (!mounted || _username.text != value) return;
    setState(() {
      _status = result.available ? _UsernameStatus.available : _UsernameStatus.unavailable;
      _statusMessage = result.reason;
    });
  }

  Future<void> _goBackToPhoneEntry() async {
    final session = context.read<SessionController>();
    await session.signOut();
    if (!mounted) return;
    // As the root gate's own page, the gate now shows the guest Home by
    // itself. Pushed here by the login sheet, there's nothing under this
    // page, so put a fresh guest shell in its place and reopen login.
    if (ModalRoute.of(context)?.settings.name == Navigator.defaultRouteName) return;
    session.requestLoginPrompt();
    Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => AppShell(key: AppShell.shellKey)),
      (_) => false,
    );
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    final username = _username.text.trim();
    final formatError = _formatError(username);
    if (formatError != null || _status != _UsernameStatus.available) {
      setState(() {
        _status = _UsernameStatus.unavailable;
        _statusMessage = formatError ?? (_statusMessage.isNotEmpty
            ? _statusMessage
            : 'Please choose an available username');
      });
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _isSubmitting = true);
    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    final success = await session.registerUser(
      fields: {
        'country_code': _countryCodeDigits,
        'user_name': username,
        'first_name': _trimNameEdges(_firstName.text),
        'last_name': _trimNameEdges(_lastName.text),
        'is_private': _isPrivate.toString(),
        'terms_accepted': _termsAccepted.toString(),
      },
      profilePhoto: await _photoChoice.toUpload(),
    );

    if (!mounted) return;
    if (success) {
      messenger.showToast('Account created');
      navigator.pushReplacement(
        MaterialPageRoute(builder: (context) => const FollowSuggestionsPage()),
      );
    } else {
      setState(() => _isSubmitting = false);
      messenger.showErrorToast(session.lastErrorMessage.isNotEmpty
          ? session.lastErrorMessage
          : 'Something went wrong. Please try again.');
    }
  }

  Widget _buildStatusLine() {
    switch (_status) {
      case _UsernameStatus.idle:
        final error = _username.text.isEmpty ? null : _formatError(_username.text);
        if (error == null) return const SizedBox.shrink();
        return Text(error, style: const TextStyle(color: AppTheme.error));
      case _UsernameStatus.checking:
        return const Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 8),
            Text('Checking availability...'),
          ],
        );
      case _UsernameStatus.available:
        return const Row(
          children: [
            Icon(Icons.check_circle, color: AppTheme.success, size: 18),
            SizedBox(width: 6),
            Text('Username is available', style: TextStyle(color: AppTheme.success)),
          ],
        );
      case _UsernameStatus.unavailable:
        return Text(
          _statusMessage.isNotEmpty ? _statusMessage : 'Username is not available',
          style: const TextStyle(color: AppTheme.error),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SessionController>();
    final canSubmit = _status == _UsernameStatus.available &&
        !session.isBusy &&
        !_isSubmitting &&
        _termsAccepted;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Complete Your Profile'),
          leading: IconButton(
            icon: const BackButtonIcon(),
            onPressed: session.isBusy || _isSubmitting ? null : _goBackToPhoneEntry,
          ),
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.phoneNumber.isNotEmpty) ...[
                    Text(
                      widget.phoneNumber,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: AppTheme.secondaryText,
                          ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  ProfilePhotoPicker(
                    choice: _photoChoice,
                    onChanged: (choice) => setState(() => _photoChoice = choice),
                  ),
                  const SizedBox(height: 20),
                  TextFormField(
                    controller: _firstName,
                    decoration: const InputDecoration(labelText: 'First name'),
                    textCapitalization: TextCapitalization.words,
                    validator: _validateFirstName,
                    onChanged: (value) {
                      // Keep the username in sync with the first name as
                      // the user types, but only while they haven't started
                      // editing the username field themselves — once
                      // they've tapped into it, their choice takes over.
                      if (!_usernameFocusNode.hasFocus) {
                        _username.text = _suggestUsername(value);
                        _scheduleCheck(_username.text);
                      }
                    },
                  ),
                  const SizedBox(height: 20),
                  TextFormField(
                    controller: _lastName,
                    decoration: const InputDecoration(labelText: 'Last name (optional)'),
                    textCapitalization: TextCapitalization.words,
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _username,
                    focusNode: _usernameFocusNode,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'Username'),
                    onChanged: _scheduleCheck,
                  ),
                  const SizedBox(height: 8),
                  _buildStatusLine(),
                  const SizedBox(height: 20),
                  Card(
                    elevation: 0,
                    color: AppTheme.secondaryBackground,
                    child: SwitchListTile(
                      secondary: const Icon(Icons.lock_outline),
                      title: const Text('Private account'),
                      subtitle: const Text(
                        'When on, only followers you approve can see your reviews.',
                      ),
                      value: _isPrivate,
                      onChanged: (value) => setState(() => _isPrivate = value),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Checkbox(
                        value: _termsAccepted,
                        onChanged: (value) => setState(() => _termsAccepted = value ?? false),
                      ),
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _termsAccepted = !_termsAccepted),
                          child: Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: Text.rich(
                              TextSpan(
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: AppTheme.secondaryText,
                                    ),
                                children: [
                                  const TextSpan(text: 'I agree to CircleFinds '),
                                  TextSpan(
                                    text: 'Terms & Conditions',
                                    style: const TextStyle(
                                      color: AppTheme.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    recognizer: TapGestureRecognizer()
                                      ..onTap = () => launchUrl(
                                            Uri.parse('${AppConfig.websiteUrl}/terms/'),
                                            mode: LaunchMode.externalApplication,
                                          ),
                                  ),
                                  const TextSpan(text: ' and '),
                                  TextSpan(
                                    text: 'Privacy Policy',
                                    style: const TextStyle(
                                      color: AppTheme.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    recognizer: TapGestureRecognizer()
                                      ..onTap = () => launchUrl(
                                            Uri.parse('${AppConfig.websiteUrl}/privacy/'),
                                            mode: LaunchMode.externalApplication,
                                          ),
                                  ),
                                  const TextSpan(text: '.'),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: canSubmit ? _submit : null,
                    child: Text(_isSubmitting ? 'Saving...' : 'Complete Registration'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
