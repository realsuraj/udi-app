import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as images;

enum PhotoCompression {
  punchIn(960, 160 * 1024, 60),
  display(1280, 250 * 1024, 72);

  const PhotoCompression(this.maxSide, this.targetBytes, this.quality);
  final int maxSide, targetBytes, quality;

  Future<Uint8List> compress(Uint8List bytes) =>
      compute(_encode, (this, bytes), debugLabel: 'Compress $name photo');

  static Uint8List _encode((PhotoCompression, Uint8List) input) {
    final (settings, bytes) = input;
    final decoder = images.findDecoderForData(bytes);
    final info = decoder?.startDecode(bytes);
    if (info == null || info.width * info.height > 25000000) {
      throw const FormatException('Choose a valid photo up to 25 megapixels.');
    }
    final decoded = decoder!.decodeFrame(0);
    if (decoded == null) throw const FormatException('Cannot read photo.');
    var image =
        images.bakeOrientation(decoded)
          ..exif = images.ExifData()
          ..iccProfile = null
          ..textData = null;
    var side = settings.maxSide;
    var quality = settings.quality;
    while (true) {
      if (image.width > side || image.height > side) {
        image = images.copyResize(
          image,
          width: image.width >= image.height ? side : null,
          height: image.height > image.width ? side : null,
          interpolation: images.Interpolation.average,
        );
      }
      final jpeg = images.encodeJpg(
        image,
        quality: quality,
        chroma: images.JpegChroma.yuv420,
      );
      if (jpeg.length <= settings.targetBytes) return jpeg;
      if (side <= 320) throw const FormatException('Could not compress photo.');
      side = side * 4 ~/ 5;
      quality = (quality - 5).clamp(50, settings.quality);
    }
  }
}
