// Exports the launcher icons from lib/logo.dart (not run with the tests):
//   flutter test test/icon_export.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stride_free/logo.dart';

Future<void> export(String path, int px, LogoPainter painter) async {
  final rec = ui.PictureRecorder();
  painter.paint(Canvas(rec), Size.square(px.toDouble()));
  final image = await rec.endRecording().toImage(px, px);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  File(path).writeAsBytesSync(png!.buffer.asUint8List());
}

void main() {
  testWidgets('icons', (tester) async {
    await tester.runAsync(() async {
      const full = LogoPainter(scale: 0.86);
      const adaptive = LogoPainter(background: false, scale: 0.58);
      await export('assets/icon/icon-1024.png', 1024, full);
      await export('store/play/icon-512.png', 512, full);
      const sizes = {
        'mdpi': 48,
        'hdpi': 72,
        'xhdpi': 96,
        'xxhdpi': 144,
        'xxxhdpi': 192,
      };
      for (final MapEntry(key: dpi, value: px) in sizes.entries) {
        final dir = 'android/app/src/main/res/mipmap-$dpi';
        await export('$dir/ic_launcher.png', px, full);
        await export(
          '$dir/ic_launcher_foreground.png',
          px * 108 ~/ 48,
          adaptive,
        );
      }
    });
  });
}
