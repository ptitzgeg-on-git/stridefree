// The Xeno_Fitness mark: a leaning X running on its belt (the underscore).
// The launcher icons are exported from this painter by test/icon_export.dart.
import 'package:flutter/material.dart';

const brandLime = Color(0xFFB6F35C);
const brandTeal = Color(0xFF3FE0C5);
const brandDark = Color(0xFF10150E);

class XenoLogo extends StatelessWidget {
  final double size;
  const XenoLogo({super.key, this.size = 40});

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * 0.24),
    child: CustomPaint(size: Size.square(size), painter: const LogoPainter()),
  );
}

class LogoPainter extends CustomPainter {
  final bool background, mark;

  /// 1 fills the icon; Android's adaptive icons need a smaller mark.
  final double scale;
  const LogoPainter({this.background = true, this.mark = true, this.scale = 1});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (background) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(0.2, -0.3),
            radius: 1.1,
            colors: [Color(0xFF26331C), brandDark],
          ).createShader(rect),
      );
    }
    if (!mark) return;
    canvas.saveLayer(rect, Paint());
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.width / 100 * scale);
    canvas.translate(-50, -50);

    Paint stroke(double w, Color a, Color b) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..shader = LinearGradient(
        colors: [a, b],
      ).createShader(const Rect.fromLTWH(20, 15, 62, 70));

    // Back stroke, then a gap, then the front one leaning forward.
    canvas.drawLine(
      const Offset(41, 22),
      const Offset(64, 64),
      stroke(12, brandTeal, brandTeal),
    );
    canvas.drawLine(
      const Offset(76, 22),
      const Offset(34, 64),
      stroke(19, Colors.black, Colors.black)..blendMode = BlendMode.clear,
    );
    canvas.drawLine(
      const Offset(76, 22),
      const Offset(34, 64),
      stroke(12, brandLime, brandLime),
    );
    // Speed lines
    canvas.drawLine(
      const Offset(17, 31),
      const Offset(31, 31),
      stroke(5, brandLime, brandLime),
    );
    canvas.drawLine(
      const Offset(21, 44),
      const Offset(36, 44),
      stroke(5, brandTeal, brandTeal),
    );
    // The belt
    canvas.drawLine(
      const Offset(22, 82),
      const Offset(78, 82),
      stroke(7, brandTeal, brandLime),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(LogoPainter old) => false;
}
