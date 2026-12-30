import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/theme/app_theme.dart';
import '../../core/avatars/avatars.dart';

/// What the profile photo picker currently shows: a photo from the gallery,
/// one of the bundled avatars, or (nothing chosen) the existing photo.
class ProfilePhotoChoice {
  const ProfilePhotoChoice.none() : photo = null, avatar = null;
  const ProfilePhotoChoice.photo(XFile this.photo) : avatar = null;
  const ProfilePhotoChoice.avatar(String this.avatar) : photo = null;

  final XFile? photo;
  final String? avatar;

  /// The file to upload on save, or null to leave the photo as it is.
  Future<XFile?> toUpload() async {
    if (photo != null) return photo;
    if (avatar != null) return Avatars.toPng(avatar!);
    return null;
  }
}

/// The round profile photo on Register / Update Profile. Tap it to pick a
/// photo from the gallery; the small shuffle button swaps in a random
/// avatar instead.
class ProfilePhotoPicker extends StatelessWidget {
  const ProfilePhotoPicker({
    super.key,
    required this.choice,
    required this.onChanged,
    this.existingPhotoUrl = '',
  });

  final ProfilePhotoChoice choice;
  final ValueChanged<ProfilePhotoChoice> onChanged;

  /// Shown while nothing new has been chosen.
  final String existingPhotoUrl;

  static const double _size = 96;

  Future<void> _pickFromGallery() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked != null) onChanged(ProfilePhotoChoice.photo(picked));
  }

  Widget _image() {
    final photo = choice.photo;
    if (photo != null) {
      return Image.file(File(photo.path), fit: BoxFit.cover);
    }
    final avatar = choice.avatar;
    if (avatar != null) {
      return SvgPicture.asset(Avatars.assetPath(avatar), fit: BoxFit.cover);
    }
    if (existingPhotoUrl.isNotEmpty) {
      return Image.network(existingPhotoUrl, fit: BoxFit.cover);
    }
    return ColoredBox(
      color: AppTheme.secondaryBackground,
      child: Icon(Icons.person_outline, size: 40, color: AppTheme.primary),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SizedBox(
          width: _size + 8,
          height: _size + 8,
          child: Stack(
            children: [
              Center(
                child: GestureDetector(
                  onTap: _pickFromGallery,
                  child: ClipOval(
                    child: SizedBox(
                      width: _size,
                      height: _size,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        child: KeyedSubtree(
                          key: ValueKey(choice.photo?.path ?? choice.avatar ?? existingPhotoUrl),
                          child: _image(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: Material(
                  color: AppTheme.surface,
                  shape: CircleBorder(side: BorderSide(color: AppTheme.separator)),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => onChanged(ProfilePhotoChoice.avatar(Avatars.random(except: choice.avatar))),
                    child: Padding(
                      padding: EdgeInsets.all(7),
                      child: Icon(
                        Icons.shuffle_rounded,
                        size: 18,
                        color: AppTheme.primaryText,
                        semanticLabel: 'Random avatar',
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Tap the photo to pick your own, or shuffle for a random avatar',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText),
        ),
      ],
    );
  }
}
