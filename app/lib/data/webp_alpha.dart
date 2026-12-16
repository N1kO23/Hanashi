import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// [bytes], if they are a WebP, with each compressed alpha plane (ALPH
/// chunk) stored uncompressed instead; otherwise [bytes] themselves.
///
/// The `image` package (4.13.1) misreads some compressed planes: those
/// whose colour indexing packs several pixels into one and that also use
/// another transform or a colour cache. cwebp makes such planes for many
/// pictures with soft edges, such as stickers and emojis. The package then
/// throws ("Too few elements"), or for a short picture takes rows of the
/// plane from the wrong place: it steps through the packed rows by the
/// picture's width (`VP8L._extractAlphaRows`). It reads the same plane right
/// as a lossless picture of its own, and a stored plane right too, so this
/// unpacks each plane that way first. Remove it once the package reads them
/// itself (attachments_test checks).
///
/// Of an animation, only the first frame's planes if [firstFrame], for when
/// only that frame is decoded.
Uint8List withStoredWebPAlpha(Uint8List bytes, {bool firstFrame = false}) {
  if (bytes.length < 12 || _tag(bytes, 0) != 'RIFF' || _tag(bytes, 8) != 'WEBP') return bytes;
  // Anything after the RIFF's own size is not part of it.
  final end = min(bytes.length, 8 + ByteData.sublistView(bytes, 4, 8).getUint32(0, Endian.little));
  final rewrite = _Rewrite(bytes, allFrames: !firstFrame);
  try {
    final chunks = rewrite.chunks(12, end, frames: true);
    if (!rewrite.changed) return bytes;
    return (BytesBuilder(copy: false)
          ..add(Uint8List.sublistView(bytes, 0, 4))
          ..add(_u32(4 + chunks.length))
          ..add(Uint8List.sublistView(bytes, 8, 12))
          ..add(chunks))
        .takeBytes();
  } on _Unreadable {
    return bytes;
  } on img.ImageException {
    return bytes;
  }
}

/// How an ALPH chunk's first byte says its plane is compressed: losslessly.
const _lossless = 1;

class _Unreadable implements Exception {
  const _Unreadable();
}

class _Rewrite {
  _Rewrite(this.bytes, {required this.allFrames});

  final Uint8List bytes;

  /// Whether to store the planes of every animation frame, not only the
  /// first's.
  final bool allFrames;

  /// Whether any plane was stored.
  var changed = false;

  var _sawFrame = false;

  /// The chunks from [start] to [end], each compressed plane among them
  /// stored; with the chunks of each animation frame in them if [frames].
  Uint8List chunks(int start, int end, {required bool frames}) {
    final found = <({int at, int size})>[];
    for (var at = start; end - at >= 8;) {
      final size = ByteData.sublistView(bytes, at + 4, at + 8).getUint32(0, Endian.little);
      if (size > end - at - 8) throw const _Unreadable();
      found.add((at: at, size: size));
      at += 8 + size + (size & 1);
    }
    // A plane is as large as its picture, which the VP8 chunk's key frame
    // says.
    final vp8 = found.where((c) => _tag(bytes, c.at) == 'VP8 ').firstOrNull;
    final picture = vp8 == null ? null : _keyFrameSize(vp8.at + 8, vp8.size);
    final out = BytesBuilder(copy: false);
    for (final (:at, :size) in found) {
      final tag = _tag(bytes, at);
      var payload = Uint8List.sublistView(bytes, at + 8, at + 8 + size);
      if (tag == 'ALPH' && picture != null && size > 1 && payload[0] & 3 == _lossless) {
        payload = _stored(payload, picture.width, picture.height);
        changed = true;
      } else if (tag == 'ANMF' && frames && size >= 16 && (allFrames || !_sawFrame)) {
        _sawFrame = true;
        // Where the frame goes and for how long, then its own chunks.
        payload =
            (BytesBuilder(copy: false)
                  ..add(Uint8List.sublistView(payload, 0, 16))
                  ..add(chunks(at + 8 + 16, at + 8 + size, frames: false)))
                .takeBytes();
      }
      out
        ..add(Uint8List.sublistView(bytes, at, at + 4))
        ..add(_u32(payload.length))
        ..add(payload);
      if (payload.length.isOdd) out.addByte(0);
    }
    return out.takeBytes();
  }

  /// The size of the VP8 bitstream at [at]: after a key frame's three-byte
  /// tag and its start code, 14 bits each of width and height.
  ({int width, int height})? _keyFrameSize(int at, int size) {
    if (size < 10 || bytes[at] & 1 != 0 || bytes[at + 3] != 0x9d || bytes[at + 4] != 0x01 || bytes[at + 5] != 0x2a) {
      return null;
    }
    final read = ByteData.sublistView(bytes, at + 6, at + 10);
    final width = read.getUint16(0, Endian.little) & 0x3fff;
    final height = read.getUint16(2, Endian.little) & 0x3fff;
    return width == 0 || height == 0 ? null : (width: width, height: height);
  }

  /// [alph], an ALPH chunk's payload compressed losslessly, stored instead:
  /// the same first byte (filtering, preprocessing) but for the compression,
  /// then a byte a pixel.
  Uint8List _stored(Uint8List alph, int width, int height) {
    // The plane is a lossless (VP8L) bitstream without its header, the plane
    // in its green. With one (the signature, the size in 14 bits each, no
    // alpha, version 0), it is a picture of its own.
    final stream = 5 + alph.length - 1;
    final file = BytesBuilder(copy: false)
      ..add('RIFF'.codeUnits)
      ..add(_u32(12 + stream + (stream & 1)))
      ..add('WEBPVP8L'.codeUnits)
      ..add(_u32(stream))
      ..addByte(0x2f)
      ..add(_u32((width - 1) | (height - 1) << 14))
      ..add(Uint8List.sublistView(alph, 1));
    if (stream.isOdd) file.addByte(0);
    final plane = img.WebPDecoder().decode(file.takeBytes());
    if (plane == null ||
        plane.width != width ||
        plane.height != height ||
        plane.numChannels != 4 ||
        plane.format != img.Format.uint8) {
      throw const _Unreadable();
    }
    final rgba = plane.toUint8List();
    final stored = Uint8List(1 + width * height)..[0] = alph[0] & ~3;
    for (var i = 0; i < width * height; i++) {
      stored[1 + i] = rgba[4 * i + 1];
    }
    return stored;
  }
}

String _tag(Uint8List bytes, int at) => String.fromCharCodes(bytes, at, at + 4);

Uint8List _u32(int value) => Uint8List(4)..buffer.asByteData().setUint32(0, value, Endian.little);
