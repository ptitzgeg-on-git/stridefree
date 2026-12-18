// How a program is shown: speeds as colours, the step in progress with the time
// left before the next change, and a profile that scrolls under a fixed cursor.
import 'dart:math';

import 'package:flutter/material.dart';

import 'l10n.dart';
import 'models.dart';
import 'state.dart';

const _speedScale = [
  (2.0, Color(0xFF64B5F6)),
  (4.5, Color(0xFF3FE0C5)),
  (6.0, Color(0xFFB6F35C)),
  (8.0, Color(0xFFFFD54F)),
  (10.0, Color(0xFFFF9457)),
  (12.0, Color(0xFFFF5E6C)),
];

/// The same scale, dark enough to be read on white.
const _inkScale = [
  (2.0, Color(0xFF1F6FC4)),
  (4.5, Color(0xFF00796B)),
  (6.0, Color(0xFF3D7D00)),
  (8.0, Color(0xFF9A6700)),
  (10.0, Color(0xFFC44500)),
  (12.0, Color(0xFFC91F37)),
];

/// Dark text on the bright colours above.
const onSpeedColor = Color(0xFF10150E);

/// Blue for a stroll, green for a brisk walk, then yellow to red when running.
Color speedColor(double kmh) => _on(_speedScale, kmh);

/// [speedColor] for text and icons drawn on the background of the app.
Color speedInk(BuildContext context, double kmh) =>
    Theme.of(context).brightness == Brightness.light
    ? _on(_inkScale, kmh)
    : speedColor(kmh);

Color _on(List<(double, Color)> scale, double kmh) {
  for (var i = 1; i < scale.length; i++) {
    final (from, a) = scale[i - 1];
    final (to, b) = scale[i];
    if (kmh <= to) {
      return Color.lerp(a, b, ((kmh - from) / (to - from)).clamp(0.0, 1.0))!;
    }
  }
  return scale.last.$2;
}

/// "8 × (0:30 at 8, 1:30 at 5.5)" instead of 16 lines.
List<(int, List<Segment>)> groupSegments(List<Segment> s) {
  bool same(Segment a, Segment b) =>
      a.speed == b.speed &&
      a.incline == b.incline &&
      a.durationSec == b.durationSec;
  final out = <(int, List<Segment>)>[];
  var i = 0;
  while (i < s.length) {
    var reps = 1;
    while (i + 2 * reps + 1 < s.length &&
        same(s[i], s[i + 2 * reps]) &&
        same(s[i + 1], s[i + 2 * reps + 1])) {
      reps++;
    }
    if (reps > 1) {
      out.add((reps, [s[i], s[i + 1]]));
      i += 2 * reps;
    } else {
      out.add((1, [s[i]]));
      i++;
    }
  }
  return out;
}

/// The steps of a program in words.
class ProgramSteps extends StatelessWidget {
  final WorkoutProgram program;
  final double Function(Segment) speedOf;
  const ProgramSteps({super.key, required this.program, required this.speedOf});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget step(Segment s) {
      final v = speedOf(s);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: speedColor(v).withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: v.toStringAsFixed(1),
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: speedInk(context, v),
                ),
              ),
              TextSpan(
                text:
                    ' km/h${s.incline > 0 ? ' · ${s.incline.round()} %' : ''}'
                    '  ${fmtDuration(s.durationSec)}',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (reps, steps) in groupSegments(program.segments))
          if (reps == 1)
            step(steps.single)
          else
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                border: Border.all(color: cs.outlineVariant),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    ' $reps × ',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  for (final s in steps) step(s),
                ],
              ),
            ),
      ],
    );
  }
}

/// What to expect next. The last [soon] seconds before a change take over the
/// whole card, in the colour of the coming speed.
class PhasePanel extends StatelessWidget {
  final WorkoutController wc;

  /// Phone lying on the console: one row instead of two.
  final bool wide;
  const PhasePanel({super.key, required this.wc, required this.wide});

  static const soon = 10;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = wc.program!, seg = wc.currentSegment;
    if (seg == null) return const SizedBox.shrink();
    final next = wc.nextSegment;
    final left = wc.segmentRemaining;
    final now = wc.effectiveSpeed(seg);
    final then = next == null ? 0.0 : wc.effectiveSpeed(next);
    final alert = left <= soon && left > 0 && wc.state == RunState.running;
    final color = speedColor(alert && next != null ? then : now);
    final ink = alert ? onSpeedColor : cs.onSurface;
    final dim = alert ? ink.withValues(alpha: 0.75) : cs.onSurfaceVariant;

    final String caption;
    if (next == null) {
      caption = l10n.phaseLast;
    } else if (!alert || then == now) {
      caption = l10n.phaseNext;
    } else {
      caption = then > now ? l10n.phaseFaster : l10n.phaseSlower;
    }

    // While it counts down, each second pops.
    final clock = TweenAnimationBuilder<double>(
      key: ValueKey(alert ? left : -1),
      tween: Tween(begin: alert ? 1.25 : 1, end: 1),
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOut,
      builder: (_, scale, child) => Transform.scale(
        scale: scale,
        alignment: Alignment.centerLeft,
        child: child,
      ),
      child: Text(
        alert ? '$left' : fmtDuration(left),
        style: TextStyle(
          fontSize: alert ? 72 : 56,
          height: 1,
          fontWeight: FontWeight.w900,
          color: alert ? ink : speedInk(context, now),
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );

    final coming = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          caption,
          style: TextStyle(
            fontSize: alert ? 18 : 14,
            fontWeight: FontWeight.w800,
            color: dim,
          ),
        ),
        if (next != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                then > now
                    ? Icons.trending_up_rounded
                    : then < now
                    ? Icons.trending_down_rounded
                    : Icons.trending_flat_rounded,
                size: 34,
                color: alert ? ink : speedInk(context, then),
              ),
              const SizedBox(width: 6),
              Text(
                then.toStringAsFixed(1),
                style: TextStyle(
                  fontSize: 40,
                  height: 1.05,
                  fontWeight: FontWeight.w900,
                  color: alert ? ink : speedInk(context, then),
                ),
              ),
              Text(' km/h', style: TextStyle(color: dim)),
            ],
          ),
        if (next != null && next.incline != seg.incline)
          Text(
            '${next.incline.round()} %',
            style: TextStyle(fontWeight: FontWeight.w700, color: dim),
          ),
      ],
    );

    final head = SizedBox(
      height: 76,
      child: Row(
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: clock,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: coming,
            ),
          ),
        ],
      ),
    );

    final timeline = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ProgramTimeline(wc: wc, height: wide ? 48 : 84, dark: alert),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.segmentProgress(wc.segmentIndex + 1, p.segments.length),
                maxLines: 1,
                style: TextStyle(color: dim),
              ),
            ),
            Text(
              l10n.timeLeft(fmtDuration(max(0, p.totalSec - wc.elapsed))),
              style: TextStyle(color: dim),
            ),
          ],
        ),
      ],
    );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: alert ? color : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(22),
      ),
      child: wide
          ? Row(
              children: [
                Expanded(child: head),
                const SizedBox(width: 24),
                Expanded(child: timeline),
              ],
            )
          : Column(children: [head, const SizedBox(height: 8), timeline]),
    );
  }
}

/// About four minutes of the program, sliding under a fixed cursor.
class ProgramTimeline extends StatelessWidget {
  final WorkoutController wc;
  final double height;
  final bool dark; // drawn on a bright card
  const ProgramTimeline({
    super.key,
    required this.wc,
    required this.height,
    this.dark = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = wc.program!;
    final running = wc.state == RunState.running;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: wc.elapsed.toDouble()),
        duration: Duration(milliseconds: running ? 1000 : 0),
        builder: (_, at, _) => CustomPaint(
          size: Size(double.infinity, height),
          painter: _TimelinePainter(
            p,
            [for (final s in p.segments) wc.effectiveSpeed(s)],
            at,
            dark ? onSpeedColor : null,
            Theme.of(context).colorScheme.onSurface,
            DefaultTextStyle.of(context).style,
          ),
        ),
      ),
    );
  }
}

class _TimelinePainter extends CustomPainter {
  final WorkoutProgram p;
  final List<double> speeds;
  final double at;
  final Color? mono;
  final Color cursor;
  final TextStyle text;
  _TimelinePainter(
    this.p,
    this.speeds,
    this.at,
    this.mono,
    this.cursor,
    this.text,
  );

  static const _window = 240.0, _cursorAt = 0.2;

  @override
  void paint(Canvas canvas, Size size) {
    final pps = size.width / _window, cx = size.width * _cursorAt;
    final top = speeds.fold(1.0, max);
    var t = 0.0;
    for (var i = 0; i < speeds.length; i++) {
      final d = p.segments[i].durationSec.toDouble(), v = speeds[i];
      final x0 = cx + (t - at) * pps, x1 = x0 + d * pps;
      final current = at >= t && at < t + d;
      final past = at >= t + d;
      t += d;
      if (x1 < 0 || x0 > size.width) continue;
      final h = size.height * (0.3 + 0.7 * v / top);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(x0 + 1, size.height - h, x1 - 1, size.height),
          const Radius.circular(6),
        ),
        Paint()
          ..color = (mono ?? speedColor(v)).withValues(
            alpha: past
                ? 0.2
                : current
                ? 1
                : 0.55,
          ),
      );
      // Label in the visible part of the bar, if there is room.
      final from = max(x0, current ? cx : 0.0), to = min(x1, size.width);
      final tp = TextPainter(
        textDirection: TextDirection.ltr,
        text: TextSpan(
          text: v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1),
          style: text.copyWith(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: mono == null ? onSpeedColor : Colors.white,
          ),
        ),
      )..layout();
      if (!past && to - from > tp.width + 8) {
        tp.paint(
          canvas,
          Offset((from + to - tp.width) / 2, size.height - tp.height - 2),
        );
      }
      tp.dispose();
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(cx - 1.5, 0, 3, size.height),
        const Radius.circular(2),
      ),
      Paint()..color = mono == null ? cursor : Colors.white,
    );
  }

  @override
  bool shouldRepaint(_TimelinePainter old) => true;
}

/// Stripes running at the speed of the belt.
class BeltStripes extends StatefulWidget {
  final double speed;
  final Color color;
  const BeltStripes({super.key, required this.speed, required this.color});

  @override
  State<BeltStripes> createState() => _BeltStripesState();
}

class _BeltStripesState extends State<BeltStripes>
    with SingleTickerProviderStateMixin {
  late final _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..addListener(_move);
  final _offset = ValueNotifier<double>(0);
  Duration? _last;

  void _move() {
    final now = _ctrl.lastElapsedDuration;
    final last = _last;
    _last = now;
    if (now == null || last == null || now < last) return;
    final dt = (now - last).inMicroseconds / 1e6;
    _offset.value = (_offset.value + dt * widget.speed * 12) % 24;
  }

  void _update() {
    final move =
        widget.speed >= 0.5 && !MediaQuery.disableAnimationsOf(context);
    if (move && !_ctrl.isAnimating) {
      _last = null;
      _ctrl.repeat();
    } else if (!move && _ctrl.isAnimating) {
      _ctrl.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(BeltStripes old) {
    super.didUpdateWidget(old);
    _update();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(4),
    child: CustomPaint(
      size: const Size(double.infinity, 8),
      painter: _StripesPainter(_offset, widget.color),
    ),
  );
}

class _StripesPainter extends CustomPainter {
  final ValueNotifier<double> offset;
  final Color color;
  _StripesPainter(this.offset, this.color) : super(repaint: offset);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = color.withValues(alpha: 0.22),
    );
    final paint = Paint()..color = color;
    for (var x = -offset.value; x < size.width + 24; x += 24) {
      canvas.drawPath(
        Path()
          ..moveTo(x, size.height)
          ..lineTo(x + 8, 0)
          ..lineTo(x + 18, 0)
          ..lineTo(x + 10, size.height)
          ..close(),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_StripesPainter old) => old.color != color;
}
