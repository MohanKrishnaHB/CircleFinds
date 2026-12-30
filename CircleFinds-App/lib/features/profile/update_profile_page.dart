import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/avatars/avatars.dart';
import '../../core/state/session_controller.dart';
import '../../shared/widgets/profile_photo_picker.dart';
import '../../shared/utils/toast.dart';

class UpdateProfilePage extends StatefulWidget {
  const UpdateProfilePage({super.key});

  @override
  State<UpdateProfilePage> createState() => _UpdateProfilePageState();
}

class _UpdateProfilePageState extends State<UpdateProfilePage> {
  late final TextEditingController _firstName;
  late final TextEditingController _lastName;
  late final TextEditingController _phoneNumber;
  late final TextEditingController _dateOfBirth;
  String _gender = 'M';
  late ProfilePhotoChoice _photoChoice;
  bool _isPrivate = false;

  @override
  void initState() {
    super.initState();
    final user = context.read<SessionController>().user;
    _firstName = TextEditingController(text: user?.firstName ?? '');
    _lastName = TextEditingController(text: user?.lastName ?? '');
    // The backend never stores a real phone number (only a one-way hash, for
    // uniqueness checks) — Firebase Auth is the actual source of truth for it.
    _phoneNumber = TextEditingController(text: FirebaseAuth.instance.currentUser?.phoneNumber ?? '');
    _dateOfBirth = TextEditingController(text: user?.dateOfBirth ?? '');
    _gender = user?.gender.isNotEmpty == true ? user!.gender : 'M';
    _isPrivate = user?.isPrivate ?? false;
    // No photo yet: start on a random avatar. Otherwise keep theirs until
    // they pick or shuffle.
    _photoChoice = (user?.profilePhoto ?? '').isEmpty
        ? ProfilePhotoChoice.avatar(Avatars.random())
        : const ProfilePhotoChoice.none();
  }

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _phoneNumber.dispose();
    _dateOfBirth.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    FocusScope.of(context).unfocus();
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(now.year - 18, now.month, now.day),
      firstDate: DateTime(1950),
      lastDate: now,
    );
    if (picked != null) {
      _dateOfBirth.text =
          '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SessionController>();

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Scaffold(
        appBar: AppBar(title: const Text('Update Profile')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ProfilePhotoPicker(
                choice: _photoChoice,
                existingPhotoUrl: session.user?.profilePhoto ?? '',
                onChanged: (choice) => setState(() => _photoChoice = choice),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _phoneNumber,
                enabled: false,
                decoration: const InputDecoration(labelText: 'Phone number'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _firstName,
                decoration: const InputDecoration(labelText: 'First name'),
                textCapitalization: TextCapitalization.words,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _lastName,
                decoration: const InputDecoration(labelText: 'Last name'),
                textCapitalization: TextCapitalization.words,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _dateOfBirth,
                readOnly: true,
                onTap: _pickDate,
                decoration: const InputDecoration(
                  labelText: 'Date of birth',
                  hintText: 'YYYY-MM-DD',
                  suffixIcon: Icon(Icons.calendar_today_outlined),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _gender,
                dropdownColor: AppTheme.surface,
                style: TextStyle(color: AppTheme.primaryText),
                decoration: const InputDecoration(labelText: 'Gender'),
                items: [
                  DropdownMenuItem(value: 'M', child: Text('Male', style: TextStyle(color: AppTheme.primaryText))),
                  DropdownMenuItem(value: 'F', child: Text('Female', style: TextStyle(color: AppTheme.primaryText))),
                  DropdownMenuItem(value: 'O', child: Text('Other', style: TextStyle(color: AppTheme.primaryText))),
                ],
                onChanged: (value) => setState(() => _gender = value ?? 'M'),
              ),
              const SizedBox(height: 16),
              Card(
                elevation: 0,
                color: AppTheme.secondaryBackground,
                child: SwitchListTile(
                  secondary: const Icon(Icons.lock_outline),
                  title: const Text('Private account'),
                  subtitle: const Text(
                    'When on, only people you approve can see your finds.',
                  ),
                  value: _isPrivate,
                  onChanged: (value) => setState(() => _isPrivate = value),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: session.isBusy
                      ? null
                      : () async {
                          FocusScope.of(context).unfocus();
                          final success = await session.updateUser(
                            fields: {
                              'first_name': _firstName.text.trim(),
                              'last_name': _lastName.text.trim(),
                              'gender': _gender,
                              'date_of_birth': _dateOfBirth.text.trim(),
                              'is_private': _isPrivate.toString(),
                            },
                            profilePhoto: await _photoChoice.toUpload(),
                          );
                          if (!context.mounted) return;
                          if (success) {
                            ScaffoldMessenger.of(context).showToast('Profile updated');
                            Navigator.pop(context);
                          } else {
                            ScaffoldMessenger.of(context).showErrorToast(session.lastErrorMessage.isNotEmpty
                                ? session.lastErrorMessage
                                : 'Profile update failed');
                          }
                        },
                  child: Text(session.isBusy ? 'Saving...' : 'Save Changes'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
