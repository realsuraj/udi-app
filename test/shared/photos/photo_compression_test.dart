import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as images;
import 'package:promoter_kiosk/shared/photos/photo_compression.dart';

void main() {
  test('detailed portrait photos fit both upload budgets', () async {
    final random = Random(22);
    final original = images.Image(width: 1100, height: 1540);
    for (final pixel in original) {
      pixel.setRgb(
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
      );
    }
    final input = images.encodeJpg(original, quality: 95);
    for (final preset in PhotoCompression.values) {
      final bytes = await preset.compress(input);
      final decoded = images.decodeJpg(bytes)!;
      expect(bytes.length, lessThanOrEqualTo(preset.targetBytes));
      expect(bytes.length, lessThan(input.length));
      expect(decoded.height, lessThanOrEqualTo(preset.maxSide));
      expect(decoded.width / decoded.height, closeTo(1100 / 1540, 0.002));
    }
  });
}
