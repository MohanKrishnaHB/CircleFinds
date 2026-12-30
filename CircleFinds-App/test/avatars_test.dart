import 'dart:io';

import 'package:circle_finds_v2/core/avatars/avatar_catalog.dart';
import 'package:circle_finds_v2/core/avatars/avatars.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every catalog entry has its SVG asset', () {
    expect(avatarAssetNames, isNotEmpty);
    for (final name in avatarAssetNames) {
      expect(File(Avatars.assetPath(name)).existsSync(), isTrue, reason: name);
    }
  });

  test('random never repeats the avatar it is shuffling away from', () {
    for (var i = 0; i < 50; i++) {
      final first = Avatars.random();
      expect(Avatars.random(except: first), isNot(first));
    }
  });

  test('renders an avatar to a PNG for upload', () async {
    final file = await Avatars.toPng(avatarAssetNames.first, size: 64);
    final bytes = await file.readAsBytes();
    expect(bytes.sublist(1, 4), 'PNG'.codeUnits);
    expect(file.name, endsWith('.png'));
  });
}
