import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

final _cache = <String, Color?>{};

/// The already-read background color for [key], without waiting: lets a
/// photo scrolled back into view paint its tile right away. Null if it
/// hasn't been read yet (or the photo has no plain background).
Color? cachedImageBackgroundColor(String key) => _cache[key];

/// The photo's own background color, read from its four corners, so it can
/// sit on a tile of the same color. Null when the corners don't agree (a
/// busy photo with no plain background) or are transparent — callers fall
/// back to white. Cached per [key] (the photo's URL).
Future<Color?> imageBackgroundColor(String key, ImageProvider provider) {
  if (_cache.containsKey(key)) return Future.value(_cache[key]);
  final completer = Completer<Color?>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) async {
      stream.removeListener(listener);
      final color = await _cornerColor(info.image);
      _cache[key] = color;
      completer.complete(color);
    },
    onError: (_, _) {
      stream.removeListener(listener);
      completer.complete(null);
    },
  );
  stream.addListener(listener);
  return completer.future;
}

Future<Color?> _cornerColor(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) return null;
  final w = image.width, h = image.height;
  // A couple of pixels in from each corner, past any anti-aliased edge.
  final inset = (w < 8 || h < 8) ? 0 : 2;
  final corners = [
    (inset, inset),
    (w - 1 - inset, inset),
    (inset, h - 1 - inset),
    (w - 1 - inset, h - 1 - inset),
  ].map((p) {
    final i = (p.$2 * w + p.$1) * 4;
    return [data.getUint8(i), data.getUint8(i + 1), data.getUint8(i + 2), data.getUint8(i + 3)];
  }).toList();

  if (corners.any((c) => c[3] < 230)) return null;
  for (var ch = 0; ch < 3; ch++) {
    final values = corners.map((c) => c[ch]);
    if (values.reduce((a, b) => a > b ? a : b) - values.reduce((a, b) => a < b ? a : b) > 24) {
      return null;
    }
  }
  int avg(int ch) => corners.map((c) => c[ch]).reduce((a, b) => a + b) ~/ corners.length;
  return Color.fromARGB(255, avg(0), avg(1), avg(2));
}
