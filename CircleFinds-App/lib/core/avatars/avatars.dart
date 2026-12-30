import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';

import 'avatar_catalog.dart';

/// The bundled Star Animals avatars people can use as a profile picture.
class Avatars {
  const Avatars._();

  static final _random = Random();

  static String assetPath(String name) => 'assets/avatars/$name.svg';

  /// A random avatar name, never [except] (so "shuffle" always changes it).
  static String random({String? except}) {
    while (true) {
      final name = avatarAssetNames[_random.nextInt(avatarAssetNames.length)];
      if (name != except || avatarAssetNames.length == 1) return name;
    }
  }

  /// [name] drawn as a [size]-px PNG, ready to upload like a picked photo.
  static Future<XFile> toPng(String name, {int size = 512}) async {
    final info = await vg.loadPicture(SvgAssetLoader(assetPath(name)), null);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.scale(size / info.size.width, size / info.size.height);
    canvas.drawPicture(info.picture);
    info.picture.dispose();
    final image = await recorder.endRecording().toImage(size, size);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    // A real file, not XFile.fromData: on device that drops the name, and
    // the upload sends the file under its name.
    final file = File('${Directory.systemTemp.path}/avatar_$name.png');
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    return XFile(file.path, mimeType: 'image/png');
  }
}
