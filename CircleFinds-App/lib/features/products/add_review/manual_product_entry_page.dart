import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/models/product_item.dart';
import '../../../core/state/session_controller.dart';
import '../product_detail_page.dart';
import '../../../shared/utils/fade_through.dart';
import '../../../shared/utils/open_link.dart';
import '../../../shared/utils/toast.dart';

enum ManualEntryReason { linkFailed, notFound }

/// Fallback page for the Add-Review flow when a product can't be resolved
/// automatically — either a pasted link didn't yield usable details, or the
/// user couldn't find what they were looking for in search. Collects name,
/// link, and photo (all required) to create the product, then hands off to
/// ProductDetailPage's inline review form.
class ManualProductEntryPage extends StatefulWidget {
  const ManualProductEntryPage({
    super.key,
    this.prefilledLink,
    required this.reason,
    this.onboarding = false,
  });

  final String? prefilledLink;
  final ManualEntryReason reason;
  final bool onboarding;

  @override
  State<ManualProductEntryPage> createState() => _ManualProductEntryPageState();
}

class _ManualProductEntryPageState extends State<ManualProductEntryPage> {
  final _nameCtrl = TextEditingController();
  final _linkCtrl = TextEditingController();
  final _imageCtrl = TextEditingController();
  bool _uploadingImage = false;
  bool _submitting = false;

  Timer? _linkDebounce;
  bool _fetchingLinkPreview = false;
  String? _previewTitle;
  String? _previewImage;

  @override
  void initState() {
    super.initState();
    if (widget.prefilledLink != null) _linkCtrl.text = widget.prefilledLink!;
    _nameCtrl.addListener(_onFieldsChanged);
    _imageCtrl.addListener(_onFieldsChanged);
    _linkCtrl.addListener(_onLinkChanged);
    _scheduleLinkLookup();
  }

  @override
  void dispose() {
    _linkDebounce?.cancel();
    _nameCtrl.dispose();
    _linkCtrl.dispose();
    _imageCtrl.dispose();
    super.dispose();
  }

  void _onFieldsChanged() => setState(() {});

  void _onLinkChanged() {
    setState(() {});
    _scheduleLinkLookup();
  }

  /// Debounced background lookup — pasting/typing a link tries to fetch the
  /// product name and image so the user can accept them with one tap instead
  /// of typing everything by hand.
  void _scheduleLinkLookup() {
    _linkDebounce?.cancel();
    final link = _linkCtrl.text.trim();
    final looksLikeUrl = link.startsWith('http://') || link.startsWith('https://');
    if (!looksLikeUrl) {
      setState(() {
        _fetchingLinkPreview = false;
        _previewTitle = null;
        _previewImage = null;
      });
      return;
    }
    _linkDebounce = Timer(const Duration(milliseconds: 700), () => _lookupLink(link));
  }

  Future<void> _lookupLink(String link) async {
    if (!mounted) return;
    setState(() => _fetchingLinkPreview = true);
    final session = context.read<SessionController>();
    final result = await session.apiService.searchProductByUrl(session.token, link);
    // The link may have changed again while this was in flight — ignore a
    // stale response rather than overwriting whatever the user typed since.
    if (!mounted || _linkCtrl.text.trim() != link) return;
    setState(() {
      _fetchingLinkPreview = false;
      final product = result.isDetailed ? result.detailedProduct : null;
      _previewTitle = (product != null && product.title.isNotEmpty) ? product.title : null;
      _previewImage = (product != null && product.image.isNotEmpty) ? product.image : null;
    });
  }

  void _useLinkPreview() {
    setState(() {
      if (_previewTitle != null) _nameCtrl.text = _previewTitle!;
      if (_previewImage != null) _imageCtrl.text = _previewImage!;
      _previewTitle = null;
      _previewImage = null;
    });
  }

  Widget _fallbackImage({double iconSize = 26}) => Container(
        color: AppTheme.surface,
        child: Center(
          child: Icon(Icons.shopping_bag_outlined, color: AppTheme.tertiary, size: iconSize),
        ),
      );

  InputDecoration _fieldDecoration(String label) => InputDecoration(
        labelText: label,
        filled: true,
        fillColor: AppTheme.primaryBackground,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppTheme.secondaryBackground),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppTheme.secondaryBackground),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppTheme.primary, width: 1.5),
        ),
      );

  Future<void> _pickAndUploadImage() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (picked == null || !mounted) return;

    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _uploadingImage = true);
    final url = await session.apiService.uploadProductPhoto(session.token, picked);
    if (!mounted) return;
    setState(() => _uploadingImage = false);

    if (url == null) {
      messenger.showErrorToast('Photo upload failed. Try again.');
      return;
    }
    setState(() => _imageCtrl.text = url);
  }

  Future<void> _submit() async {
    final title = _nameCtrl.text.trim();
    final link = _linkCtrl.text.trim();
    final image = _imageCtrl.text.trim();
    final messenger = ScaffoldMessenger.of(context);
    if (title.isEmpty) {
      messenger.showErrorToast('Please enter the product name');
      return;
    }
    if (link.isEmpty) {
      messenger.showErrorToast('Please enter the product link');
      return;
    }
    if (image.isEmpty) {
      messenger.showErrorToast('Please add a product image');
      return;
    }

    setState(() => _submitting = true);
    final session = context.read<SessionController>();
    final productId = await session.apiService.resolveProduct(
      session.token,
      source: 'other',
      title: title,
      image: _imageCtrl.text.trim(),
      link: _linkCtrl.text.trim(),
    );

    if (!mounted) return;
    setState(() => _submitting = false);

    if (productId == null) {
      messenger.showErrorToast('Could not add this product. Try again.');
      return;
    }

    Navigator.of(context).push(
      FadeThroughRoute(
        builder: (context) => ProductDetailPage(
          product: ProductItem(
            id: '$productId',
            productId: '$productId',
            title: title,
            link: _linkCtrl.text.trim(),
            photo: _imageCtrl.text.trim(),
            rating: 0,
            review: '',
            ownerId: 0,
            ownerUserName: '',
            profileLink: '',
          ),
          openAddReviewForm: true,
          onboarding: widget.onboarding,
          finishToHomeOnSubmit: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bannerText = widget.reason == ManualEntryReason.linkFailed
        ? "We couldn't get the product details from that link — please add it yourself."
        : "Couldn't find it? Add the product details yourself.";
    final imageUrl = _imageCtrl.text.trim();
    final canSubmit = !_submitting &&
        _nameCtrl.text.trim().isNotEmpty &&
        _linkCtrl.text.trim().isNotEmpty &&
        imageUrl.isNotEmpty;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      behavior: HitTestBehavior.opaque,
      child: Scaffold(
        appBar: AppBar(title: const Text('Add Product')),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bannerText,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: AppTheme.secondaryText,
                      ),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _linkCtrl,
                  keyboardType: TextInputType.url,
                  decoration: _fieldDecoration('Product link'),
                ),
                if (_linkCtrl.text.trim().isNotEmpty)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => openExternalLink(_linkCtrl.text),
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                      ),
                      child: const Text('Visit link'),
                    ),
                  ),
                if (_fetchingLinkPreview)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Looking up product details…',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: AppTheme.secondaryText,
                              ),
                        ),
                      ],
                    ),
                  )
                else if (_previewTitle != null || _previewImage != null)
                  Container(
                    margin: const EdgeInsets.only(top: 10),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.secondaryBackground),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        if (_previewImage != null) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: CachedNetworkImage(
                              imageUrl: _previewImage!,
                              width: 44,
                              height: 44,
                              fit: BoxFit.contain,
                              errorWidget: (context, error, stackTrace) =>
                                  _fallbackImage(iconSize: 18),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Text(
                            _previewTitle ?? 'We found a product image for this link',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: _useLinkPreview,
                          style: TextButton.styleFrom(
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          ),
                          child: const Text('Use this'),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 14),
                TextField(
                  controller: _nameCtrl,
                  minLines: 1,
                  maxLines: 2,
                  decoration: _fieldDecoration('Product name'),
                ),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: _uploadingImage ? null : _pickAndUploadImage,
                      child: Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.secondaryBackground),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(9),
                          child: _uploadingImage
                              ? const Center(
                                  child: SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  ),
                                )
                              : (imageUrl.isNotEmpty
                                  ? CachedNetworkImage(
                                      imageUrl: imageUrl,
                                      fit: BoxFit.contain,
                                      errorWidget: (context, error, stackTrace) => _fallbackImage(),
                                    )
                                  : Center(
                                      child: Icon(
                                        Icons.add_a_photo_outlined,
                                        color: AppTheme.secondaryText,
                                        size: 24,
                                      ),
                                    )),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Product image',
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: AppTheme.secondaryText,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                          const SizedBox(height: 4),
                          GestureDetector(
                            onTap: _uploadingImage ? null : _pickAndUploadImage,
                            child: Text(
                              imageUrl.isEmpty ? 'Tap to upload a photo' : 'Tap to change photo',
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: AppTheme.secondaryText,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: canSubmit ? _submit : null,
                    child: Text(_submitting ? 'Adding...' : 'Continue'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
