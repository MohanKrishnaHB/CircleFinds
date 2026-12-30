import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/app.dart';
import '../../app/theme/app_theme.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/guest_quota.dart';
import '../../core/state/session_controller.dart';
import 'register_page.dart';
import '../../shared/utils/toast.dart';

class CountryOption {
  final String name;
  final String dialCode;
  final String flag;

  const CountryOption({
    required this.name,
    required this.dialCode,
    required this.flag,
  });
}

const _countryOptions = [
  CountryOption(name: 'India', dialCode: '+91', flag: '🇮🇳'),
  CountryOption(name: 'United States', dialCode: '+1', flag: '🇺🇸'),
  CountryOption(name: 'United Kingdom', dialCode: '+44', flag: '🇬🇧'),
  CountryOption(name: 'Canada', dialCode: '+1', flag: '🇨🇦'),
  CountryOption(name: 'Australia', dialCode: '+61', flag: '🇦🇺'),
  CountryOption(name: 'United Arab Emirates', dialCode: '+971', flag: '🇦🇪'),
  CountryOption(name: 'Singapore', dialCode: '+65', flag: '🇸🇬'),
  CountryOption(name: 'Germany', dialCode: '+49', flag: '🇩🇪'),
  CountryOption(name: 'France', dialCode: '+33', flag: '🇫🇷'),
  CountryOption(name: 'Netherlands', dialCode: '+31', flag: '🇳🇱'),
  CountryOption(name: 'Saudi Arabia', dialCode: '+966', flag: '🇸🇦'),
  CountryOption(name: 'South Africa', dialCode: '+27', flag: '🇿🇦'),
];

/// Slides the phone-OTP login up over whatever the guest was looking at.
/// Swipe down, tap outside or ✕ to close it. [title] names what logging in
/// unlocks ("Log in to add your review").
///
/// Resolves true only when an existing, fully onboarded account signed in
/// and the sheet closed back onto the same page — the caller can then run
/// the action that needed login. New accounts (and ones mid-onboarding)
/// are sent on to Register/onboarding instead, replacing the whole stack.
Future<bool> showLoginSheet(BuildContext context, {required String title}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _LoginSheet(title: title),
  );
  return result == true;
}

class _LoginSheet extends StatefulWidget {
  const _LoginSheet({required this.title});

  final String title;

  @override
  State<_LoginSheet> createState() => _LoginSheetState();
}

class _LoginSheetState extends State<_LoginSheet> {
  final _formKey = GlobalKey<FormState>();
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();
  String _countryCode = '+91';
  DateTime? _lastOtpAttemptAt;
  bool _loading = false;
  String? _error;

  // Set once a code has been sent — switches the sheet to the OTP step.
  String? _otpPhoneNumber;
  bool _finishing = false;
  StreamSubscription<User?>? _authSubscription;
  late final AuthService _authService;

  CountryOption get _selectedCountry => _countryOptions.firstWhere(
        (country) => country.dialCode == _countryCode,
        orElse: () => _countryOptions.first,
      );

  @override
  void initState() {
    super.initState();
    _authService = context.read<SessionController>().authService;
  }

  @override
  void dispose() {
    _authService.onAutoRetrievedCode = null;
    _authSubscription?.cancel();
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  String _cleanPhoneNumber(String value) {
    final digits = value.replaceAll(RegExp(r'[^0-9]'), '');
    return digits.replaceFirst(RegExp(r'^0+'), '');
  }

  Future<void> _showCountryPicker() async {
    final selected = await showModalBottomSheet<CountryOption>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        String search = '';

        return StatefulBuilder(
          builder: (context, setModalState) {
            final filtered = _countryOptions.where((country) {
              final query = search.toLowerCase().trim();
              return country.name.toLowerCase().contains(query) ||
                  country.dialCode.contains(query);
            }).toList();

            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                12,
                20,
                20 + MediaQuery.of(context).viewInsets.bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 48,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTheme.separator,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Select country code',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: AppTheme.primaryText,
                        ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    onChanged: (value) => setModalState(() => search = value),
                    style: const TextStyle(fontSize: 14),
                    decoration: const InputDecoration(
                      hintText: 'Search country or code',
                      hintStyle: TextStyle(fontSize: 14),
                      contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      prefixIcon: Icon(Icons.search_rounded, size: 20),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 360,
                    child: ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, index) {
                        final country = filtered[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Text(
                            country.flag,
                            style: const TextStyle(fontSize: 22),
                          ),
                          title: Text(
                            country.name,
                            style: TextStyle(color: AppTheme.primaryText),
                          ),
                          subtitle: Text(
                            country.dialCode,
                            style: TextStyle(color: AppTheme.secondaryText),
                          ),
                          trailing: country.dialCode == _countryCode
                              ? const Icon(
                                  Icons.check_circle,
                                  color: AppTheme.primary,
                                )
                              : null,
                          onTap: () => Navigator.pop(sheetContext, country),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (selected != null && mounted) {
      setState(() => _countryCode = selected.dialCode);
    }
  }

  Future<void> _sendCode() async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;

    final now = DateTime.now();
    if (_lastOtpAttemptAt != null &&
        now.difference(_lastOtpAttemptAt!) < const Duration(seconds: 30)) {
      final remaining = 30 - now.difference(_lastOtpAttemptAt!).inSeconds;
      setState(() => _error = 'Please wait ${remaining}s before requesting another code.');
      return;
    }

    _lastOtpAttemptAt = now;
    setState(() {
      _loading = true;
      _error = null;
    });
    final fullPhone = '$_countryCode${_cleanPhoneNumber(_phoneController.text)}';
    var receivedError = false;
    try {
      await _authService.beginPhoneAuth(
        phoneNumber: fullPhone,
        onCodeSent: () {
          if (!mounted || _otpPhoneNumber != null) return;
          if (_authService.isPhoneSignInComplete) return;
          _showOtpStep(fullPhone);
        },
        onError: (message) {
          if (!mounted) return;
          receivedError = true;
          setState(() => _error = message);
        },
      );
      if (!mounted) return;
      // Android can verify instantly without an SMS code.
      final token = await _authService.currentToken(forceRefresh: true);
      if (!mounted) return;
      if (token != null && token.isNotEmpty) {
        await _completeSignIn(phoneNumber: fullPhone);
      } else if (_otpPhoneNumber == null && !receivedError) {
        _showOtpStep(fullPhone);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showOtpStep(String phoneNumber) {
    setState(() {
      _otpPhoneNumber = phoneNumber;
      _error = null;
    });
    _authService.onAutoRetrievedCode = (code) {
      if (!mounted) return;
      setState(() => _otpController.text = code);
    };
    _authSubscription ??= FirebaseAuth.instance.authStateChanges().listen((user) {
      if (user != null && mounted && !_finishing) {
        _completeSignIn(phoneNumber: phoneNumber);
      }
    });
  }

  void _changeNumber() {
    _authService.onAutoRetrievedCode = null;
    _authSubscription?.cancel();
    _authSubscription = null;
    setState(() {
      _otpPhoneNumber = null;
      _otpController.clear();
      _error = null;
    });
  }

  Future<void> _resendCode() async {
    final phoneNumber = _otpPhoneNumber;
    if (phoneNumber == null) return;
    FocusScope.of(context).unfocus();
    await _authService.beginPhoneAuth(
      phoneNumber: phoneNumber,
      onCodeSent: () {
        if (!mounted) return;
        setState(() => _error = 'We sent a new code.');
      },
      onError: (message) {
        if (!mounted) return;
        setState(() => _error = message);
      },
    );
  }

  Future<void> _verifyCode() async {
    FocusScope.of(context).unfocus();
    final code = _otpController.text.trim();
    if (code.isEmpty && !_authService.isPhoneSignInComplete) return;
    await _completeSignIn(
      phoneNumber: _otpPhoneNumber ?? '',
      smsCode: code.isEmpty ? null : code,
    );
  }

  /// Verifies (if a code was typed), then hands off by account state —
  /// see [showLoginSheet].
  Future<void> _completeSignIn({required String phoneNumber, String? smsCode}) async {
    if (_finishing) return;
    final session = context.read<SessionController>();
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    final sheetNavigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    setState(() {
      _finishing = true;
      _error = null;
    });
    try {
      final String token;
      if (smsCode != null && smsCode.isNotEmpty) {
        final verifiedToken = await _authService.verifySmsCode(smsCode);
        if (verifiedToken == null || verifiedToken.isEmpty) {
          throw Exception('That code didn\'t work. Check it and try again.');
        }
        token = await _authService.currentToken(forceRefresh: true) ?? verifiedToken;
      } else {
        final existing = await _authService.currentToken(forceRefresh: true);
        if (existing == null || existing.isEmpty) {
          throw Exception('That code didn\'t work. Check it and try again.');
        }
        token = existing;
      }

      Map<String, dynamic>? selfUser;
      for (var attempt = 0; attempt < 3; attempt++) {
        selfUser = await session.apiService.getSelfUser(token);
        if (selfUser != null) break;
        await Future.delayed(Duration(milliseconds: 400 * (attempt + 1)));
      }
      await GuestQuota.clearAll();
      if (!mounted) return;

      if (selfUser == null) {
        session.prepareRegistration(token);
        rootNavigator.pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (_) => RegisterPage(
              countryCode: _countryCode,
              phoneNumber: phoneNumber,
            ),
          ),
          (_) => false,
        );
        return;
      }

      await session.signInExistingUser(token: token, userJson: selfUser);
      if (!mounted) return;
      messenger.showToast('Logged in. Welcome back!');
      final step = onboardingStepFor(session);
      if (step != null) {
        rootNavigator.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => step),
          (_) => false,
        );
        return;
      }
      sheetNavigator.pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _finishing = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final onOtpStep = _otpPhoneNumber != null;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Spacer(),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTheme.separator,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: IconButton(
                        visualDensity: VisualDensity.compact,
                        style: IconButton.styleFrom(backgroundColor: AppTheme.fill),
                        icon: const Icon(Icons.close_rounded, size: 18),
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(context, false),
                      ),
                    ),
                  ),
                ],
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: onOtpStep
                      ? _buildOtpStep(textTheme)
                      : _buildPhoneStep(textTheme),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildErrorText() {
    final error = _error;
    if (error == null || error.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Text(
        error,
        style: const TextStyle(color: AppTheme.error, fontSize: 13),
      ),
    );
  }

  Widget _buildPhoneStep(TextTheme textTheme) {
    final selectedCountry = _selectedCountry;
    return Form(
      key: _formKey,
      child: Column(
        key: const ValueKey('phone'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.title, style: textTheme.headlineMedium?.copyWith(fontSize: 22)),
          const SizedBox(height: 6),
          Text(
            "We'll text you a verification code. No password needed.",
            style: textTheme.bodyMedium?.copyWith(color: AppTheme.secondaryText),
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: _showCountryPicker,
                // Sized to its contents rather than a fixed width, so a
                // longer code ("+971") or a larger system font never wraps
                // it onto a second line on narrow phones.
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 15),
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppTheme.separator),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        selectedCountry.flag,
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(fontSize: 18),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        selectedCountry.dialCode,
                        maxLines: 1,
                        softWrap: false,
                        style: textTheme.titleMedium?.copyWith(
                          color: AppTheme.primaryText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppTheme.primaryText),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _phoneController,
                  autofocus: true,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(hintText: 'Phone number'),
                  onFieldSubmitted: (_) => _sendCode(),
                  validator: (value) => _cleanPhoneNumber(value ?? '').length < 8
                      ? 'Enter a valid phone number'
                      : null,
                ),
              ),
            ],
          ),
          _buildErrorText(),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            onPressed: _loading || _finishing ? null : _sendCode,
            child: Text(_loading || _finishing ? 'Sending...' : 'Send code'),
          ),
        ],
      ),
    );
  }

  Widget _buildOtpStep(TextTheme textTheme) {
    return Column(
      key: const ValueKey('otp'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: _finishing ? null : _changeNumber,
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 14),
            label: const Text('Change number'),
          ),
        ),
        const SizedBox(height: 4),
        Text('Enter the code', style: textTheme.headlineMedium?.copyWith(fontSize: 22)),
        const SizedBox(height: 6),
        Text(
          'Sent to $_otpPhoneNumber',
          style: textTheme.bodyMedium?.copyWith(color: AppTheme.secondaryText),
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _otpController,
          enabled: !_finishing,
          autofocus: true,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          style: textTheme.titleLarge?.copyWith(letterSpacing: 8),
          decoration: const InputDecoration(hintText: '- - - - - -'),
          onSubmitted: (_) => _verifyCode(),
        ),
        _buildErrorText(),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: _finishing ? null : _resendCode,
            child: const Text('Resend code'),
          ),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
          onPressed: _finishing ? null : _verifyCode,
          child: Text(_finishing ? 'Verifying...' : 'Verify'),
        ),
      ],
    );
  }
}
