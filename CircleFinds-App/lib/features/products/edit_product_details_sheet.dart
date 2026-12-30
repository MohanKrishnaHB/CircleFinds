import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/state/session_controller.dart';
import '../../shared/utils/toast.dart';

/// The corrected name and photo URL after a successful save.
typedef ProductDetails = ({String title, String photo});

/// Bottom sheet for correcting a product's name and photo when what was
/// fetched from a pasted link came out wrong. Saves to the backend and
/// resolves to the updated details, or null if nothing was saved.
Future<ProductDetails?> showEditProductDetailsSheet(
  BuildContext context, {
  required int productId,
  required String title,
  required String photo,
}) {
  return showModalBottomSheet<ProductDetails>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _EditProductDetailsSheet(productId: productId, title: title, photo: photo),
  );
}

class _EditProductDetailsSheet extends StatefulWidget {
  const _EditProductDetailsSheet({required this.productId, required this.title, required this.photo});

  final int productId;
  final String title;
  final String photo;

  @override
  State<_EditProductDetailsSheet> createState() => _EditProductDetailsSheetState();
}

class _EditProductDetailsSheetState extends State<_EditProductDetailsSheet> {
  late final _titleController = TextEditingController(text: widget.title);
  XFile? _newPhoto;
  bool _saving = false;

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (picked != null && mounted) setState(() => _newPhoto = picked);
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    if (title.isEmpty || _saving) return;
    final titleChanged = title != widget.title.trim();
    if (!titleChanged && _newPhoto == null) {
      Navigator.pop(context);
      return;
    }
    setState(() => _saving = true);
    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    final saved = await session.apiService.updateProductDetails(
      session.token,
      widget.productId,
      title: titleChanged ? title : null,
      photo: _newPhoto,
    );
    if (!mounted) return;
    if (saved == null) {
      setState(() => _saving = false);
      final reason = session.apiService.lastErrorMessage;
      messenger.showErrorToast(reason.isNotEmpty ? reason : 'Could not update the details');
      return;
    }
    messenger.showToast('Product details updated. Thanks!');
    Navigator.pop(context, saved);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final newPhoto = _newPhoto;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Edit product details',
            style: textTheme.titleLarge?.copyWith(color: AppTheme.primaryText, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 72,
                  height: 72,
                  color: Colors.white,
                  child: newPhoto != null
                      ? FutureBuilder(
                          future: newPhoto.readAsBytes(),
                          builder: (_, snap) => snap.hasData
                              ? Image.memory(snap.data!, fit: BoxFit.contain)
                              : const SizedBox.shrink(),
                        )
                      : widget.photo.isNotEmpty
                      ? CachedNetworkImage(imageUrl: widget.photo, fit: BoxFit.contain)
                      : Icon(Icons.image_outlined, color: AppTheme.separator),
                ),
              ),
              const SizedBox(width: 14),
              OutlinedButton.icon(
                onPressed: _saving ? null : _pickPhoto,
                icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: const Text('Change photo'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _titleController,
            minLines: 1,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Product name'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 20),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            onPressed: _saving || _titleController.text.trim().isEmpty ? null : _save,
            child: Text(_saving ? 'Saving...' : 'Save'),
          ),
        ],
      ),
    );
  }
}
