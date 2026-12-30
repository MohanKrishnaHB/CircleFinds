import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../utils/image_background_color.dart';
import 'skeleton.dart';

/// A product photo filling its box: the whole photo, fitted inside with a
/// little padding, on a fill of the photo's own background color (read from
/// its corners) — so a white-background product shot blends into a soft
/// white tile instead of showing hard edges, and an off-white or colored
/// one gets a matching tile. White when the photo has no plain background.
/// Round the corners by clipping it.
class ProductPhoto extends StatefulWidget {
  const ProductPhoto({
    super.key,
    required this.url,
    required this.fallback,
    this.padding = const EdgeInsets.all(8),
  });

  final String url;
  final Widget fallback;
  final EdgeInsetsGeometry padding;

  @override
  State<ProductPhoto> createState() => _ProductPhotoState();
}

class _ProductPhotoState extends State<ProductPhoto> {
  late Color _background = _cachedOrWhite();

  Color _cachedOrWhite() => cachedImageBackgroundColor(widget.url) ?? Colors.white;

  @override
  void initState() {
    super.initState();
    _readBackground();
  }

  @override
  void didUpdateWidget(ProductPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _background = _cachedOrWhite();
      _readBackground();
    }
  }

  Future<void> _readBackground() async {
    final url = widget.url;
    if (url.isEmpty) return;
    final color = await imageBackgroundColor(url, CachedNetworkImageProvider(url));
    if (!mounted || url != widget.url) return;
    final next = color ?? Colors.white;
    if (next != _background) setState(() => _background = next);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.url.isEmpty) return widget.fallback;
    // The padded, colored tile only once a photo has actually loaded — a
    // link with no usable image shows the fallback edge to edge, exactly
    // like having no link at all, rather than inside a white frame.
    return CachedNetworkImage(
      imageUrl: widget.url,
      imageBuilder: (context, image) => AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        color: _background,
        padding: widget.padding,
        child: Image(
          image: image,
          width: double.infinity,
          height: double.infinity,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
        ),
      ),
      // A pulsing skeleton block while the photo downloads.
      placeholder: (context, url) => const Skeleton(
        child: Bone(width: double.infinity, height: double.infinity, radius: 0),
      ),
      errorWidget: (context, error, stackTrace) => widget.fallback,
    );
  }
}
