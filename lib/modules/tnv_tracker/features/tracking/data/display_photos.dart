import 'dart:typed_data';

/// Store a pending set as one atomic cache entry. Legacy entries are raw JPEGs.
class DisplayPhotos {
  static const _magic = 0x544e5631;
  static Uint8List pack(List<Uint8List> images) {
    if (images.length == 1) return images.single;
    final header =
        ByteData(8 + 4 * images.length)
          ..setUint32(0, _magic)
          ..setUint32(4, images.length);
    for (var i = 0; i < images.length; i++) {
      header.setUint32(8 + 4 * i, images[i].length);
    }
    final bytes = BytesBuilder(copy: false)..add(header.buffer.asUint8List());
    images.forEach(bytes.add);
    return bytes.takeBytes();
  }

  static List<Uint8List> unpack(Uint8List bytes) {
    final header = ByteData.sublistView(bytes);
    if (bytes.length < 8 || header.getUint32(0) != _magic) return [bytes];
    final count = header.getUint32(4);
    if (count < 2 || count > 10)
      throw const FormatException('Invalid photo count');
    var offset = 8 + 4 * count;
    return List.generate(count, (i) {
      final start = offset;
      offset += header.getUint32(8 + 4 * i);
      return Uint8List.sublistView(bytes, start, offset);
    });
  }
}
