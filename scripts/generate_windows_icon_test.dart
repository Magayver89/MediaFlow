import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/widgets/brand_mark.dart';

const _sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256];
const _target = 'windows/runner/resources/app_icon.ico';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('gera o ICO multirresolução a partir do SVG aprovado', () async {
    final source = await File(mediaFlowLogoAsset).readAsString();
    final logo = await vg.loadPicture(SvgStringLoader(source), null);
    final frames = <Uint8List>[];

    try {
      expect(logo.size.width, greaterThan(0));
      expect(logo.size.height, logo.size.width);
      for (final size in _sizes) {
        frames.add(await _rasterize(logo, size));
      }
    } finally {
      logo.picture.dispose();
    }

    final file = File(_target);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(_encodeIcon(frames), flush: true);
  });
}

Future<Uint8List> _rasterize(PictureInfo logo, int size) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..scale(size / logo.size.width);
  canvas.drawPicture(logo.picture);
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(size, size);
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

Uint8List _encodeIcon(List<Uint8List> frames) {
  const little = Endian.little;
  const headerSize = 6;
  const entrySize = 16;
  final directory = ByteData(headerSize + entrySize * frames.length)
    ..setUint16(2, 1, little)
    ..setUint16(4, frames.length, little);

  var offset = directory.lengthInBytes;
  for (var index = 0; index < frames.length; index++) {
    final entry = headerSize + entrySize * index;
    final size = _sizes[index] == 256 ? 0 : _sizes[index];
    final frame = frames[index];
    directory
      ..setUint8(entry, size)
      ..setUint8(entry + 1, size)
      ..setUint16(entry + 4, 1, little)
      ..setUint16(entry + 6, 32, little)
      ..setUint32(entry + 8, frame.length, little)
      ..setUint32(entry + 12, offset, little);
    offset += frame.length;
  }

  final icon = BytesBuilder(copy: false)..add(directory.buffer.asUint8List());
  for (final frame in frames) {
    icon.add(frame);
  }
  return icon.takeBytes();
}
