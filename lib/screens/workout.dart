// Active workout screen.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../models.dart';
import '../state.dart';
import '../widgets.dart';
import 'history.dart';

Future<void> startWorkout(
  BuildContext context, {
  WorkoutProgram? program,
  Goal goal = Goal.none,
}) async {
  final wc = context.read<WorkoutController>();
  if (!context.read<DeviceManager>().connected) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(l10n.connectTreadmillFirstTurnDemo)));
    return;
  }
  await wc.begin(program: program, goal: goal);
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => const WorkoutScreen(),
    ),
  );
}

class WorkoutScreen extends StatefulWidget {
  const WorkoutScreen({super.key});

  @override
  State<WorkoutScreen> createState() => _WorkoutScreenState();
}

class _WorkoutScreenState extends State<WorkoutScreen> {
  bool _leaving = false;

  Future<void> _confirmStop(BuildContext context) async {
    final wc = context.read<WorkoutController>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l10n.finishWorkout),
        content: Text(l10n.finishWorkoutBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(l10n.keepGoing),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(l10n.finish),
          ),
        ],
      ),
    );
    if (ok == true) wc.finish();
  }

  @override
  Widget build(BuildContext context) {
    final wc = context.watch<WorkoutController>();
    final dev = context.watch<DeviceManager>();
    final settings = context.watch<SettingsStore>();
    final cs = Theme.of(context).colorScheme;

    // Go to the summary when the workout ends
    if (wc.state == RunState.idle) {
      if (_leaving) return const Scaffold();
      _leaving = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final s = wc.lastFinished;
        if (s != null) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => SessionDetailScreen(session: s, isSummary: true),
            ),
          );
        } else {
          Navigator.of(context).maybePop();
        }
      });
      return const Scaffold();
    }

    if (wc.state == RunState.countdown) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(wc.title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 16),
              Text(
                '${wc.countdown}',
                style: TextStyle(
                  fontSize: 160,
                  fontWeight: FontWeight.w900,
                  color: cs.primary,
                ),
              ),
              TextButton(onPressed: wc.finish, child: Text(l10n.cancel)),
            ],
          ),
        ),
      );
    }

    if (wc.state == RunState.starting) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(wc.title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 24),
              const CircularProgressIndicator(),
              const SizedBox(height: 24),
              Text(
                l10n.starting,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.w900,
                  color: cs.primary,
                ),
              ),
              const SizedBox(height: 8),
              TextButton(onPressed: wc.finish, child: Text(l10n.cancel)),
            ],
          ),
        ),
      );
    }

    final hr = wc.hr;
    final zone = settings.hrZone(hr);
    final paused = wc.state == RunState.paused;
    final seg = wc.currentSegment;
    final next = wc.nextSegment;
    final remainingTotal = wc.program != null
        ? wc.program!.totalSec - wc.elapsed
        : (wc.goal.type == GoalType.time
              ? (wc.goal.value * 60).round() - wc.elapsed
              : null);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmStop(context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(wc.title),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => _confirmStop(context),
          ),
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, c) {
              final wide = c.maxWidth > 700;
              final metrics = _Metrics(wc: wc, hr: hr, zone: zone);
              final controls = _Controls(wc: wc);
              final board = _Board(
                wc: wc,
                paused: paused,
                timeLeft: remainingTotal,
                wide: wide,
              );
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  // ---- progress ----
                  if (wc.program != null) ...[
                    ProgramChart(
                      program: wc.program!,
                      elapsedSec: wc.elapsed,
                      height: 56,
                    ),
                    const SizedBox(height: 8),
                    if (seg != null)
                      Row(
                        children: [
                          Text(
                            l10n.segmentProgress(
                              wc.segmentIndex + 1,
                              wc.program!.segments.length,
                            ),
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                          const Spacer(),
                          Text(
                            next != null
                                ? l10n.nextSegment(
                                    next.speed.toStringAsFixed(1),
                                    next.incline.round(),
                                    fmtDuration(wc.segmentRemaining),
                                  )
                                : l10n.lastSegment(
                                    fmtDuration(wc.segmentRemaining),
                                  ),
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: wc.segmentRemaining <= 5
                                  ? cs.tertiary
                                  : cs.onSurface,
                            ),
                          ),
                        ],
                      ),
                  ] else if (wc.progress != null) ...[
                    LinearProgressIndicator(
                      value: wc.progress,
                      minHeight: 10,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.goalProgress(
                        wc.goal.label,
                        (wc.progress! * 100).round(),
                      ),
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ],
                  const SizedBox(height: 12),

                  if (wc.pausedByDisconnect || dev.reconnecting)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            dev.reconnecting
                                ? Icons.bluetooth_searching
                                : Icons.bluetooth_disabled,
                            color: cs.onErrorContainer,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              dev.reconnecting
                                  ? l10n.treadmillConnectionLostWorkoutPaused
                                  : dev.connected
                                  ? l10n.connectionRestoredHelp
                                  : l10n.reconnectFailedHelp,
                              style: TextStyle(color: cs.onErrorContainer),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (!wc.pausedByDisconnect &&
                      dev.treadmill != null &&
                      (!dev.treadmill!.controllable || wc.beltNotMoving))
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.tertiaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            color: cs.onTertiaryContainer,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              !dev.treadmill!.controllable
                                  ? l10n.treadmillNoCommandsHelp
                                  : l10n.beltNotMovingHelp,
                              style: TextStyle(color: cs.onTertiaryContainer),
                            ),
                          ),
                        ],
                      ),
                    ),
                  // Ask once on the first workout: if the treadmill also counts down, skip the double wait.
                  if (settings.appCountdown == null &&
                      wc.state == RunState.running)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                      decoration: BoxDecoration(
                        color: cs.secondaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            l10n.countdownPrompt,
                            style: TextStyle(color: cs.onSecondaryContainer),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                onPressed: () => settings.setAppCountdown(true),
                                child: Text(l10n.keep),
                              ),
                              TextButton(
                                onPressed: () =>
                                    settings.setAppCountdown(false),
                                child: Text(l10n.turnOffCountdown),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  if (wc.pausedByBelt ||
                      wc.coolingDown ||
                      (wc.rampGoal != null && !paused))
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.secondaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        wc.pausedByBelt
                            ? l10n.beltStoppedHelp
                            : wc.coolingDown
                            ? l10n.coolingDownHelp
                            : l10n.gentleResumeHelp(
                                wc.rampGoal!.toStringAsFixed(1),
                              ),
                        style: TextStyle(
                          fontSize: 16,
                          color: cs.onSecondaryContainer,
                        ),
                      ),
                    ),
                  board,
                  const SizedBox(height: 12),
                  controls,
                  const SizedBox(height: 16),
                  metrics,
                ],
              );
            },
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 60,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: paused
                            ? cs.primary
                            : cs.secondaryContainer,
                        foregroundColor: paused
                            ? cs.onPrimary
                            : cs.onSecondaryContainer,
                      ),
                      icon: Icon(
                        paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                        size: 30,
                      ),
                      label: Text(
                        paused ? l10n.resume : l10n.pause,
                        style: const TextStyle(fontSize: 18),
                      ),
                      onPressed: () async {
                        final ok = await wc.togglePause();
                        if (!ok && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(l10n.treadmillNotConnectedHelp),
                            ),
                          );
                        }
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  height: 60,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.errorContainer,
                      foregroundColor: cs.onErrorContainer,
                    ),
                    icon: const Icon(Icons.stop_rounded, size: 30),
                    label: Text(
                      l10n.finish,
                      style: const TextStyle(fontSize: 18),
                    ),
                    onPressed: () => _confirmStop(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Gym-style display: what you want to read at a glance while walking.
class _Board extends StatelessWidget {
  final WorkoutController wc;
  final bool paused;
  final int? timeLeft;

  /// Phone lying on the console: speed beside the rest, so that all of it fits.
  final bool wide;
  const _Board({
    required this.wc,
    required this.paused,
    this.timeLeft,
    required this.wide,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget row(Widget a, Widget b) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: a),
        const SizedBox(width: 12),
        Expanded(child: b),
      ],
    );
    final speed = _Hero(
      label: l10n.speedHero,
      value: wc.speed.toStringAsFixed(1),
      size: 130,
      sub: l10n.speedTarget(wc.targetSpeed.toStringAsFixed(1)),
      color: cs.primary,
    );
    final others = Column(
      children: [
        row(
          _Hero(
            label: l10n.steps.toUpperCase(),
            value: fmtSteps(wc.steps.round(), estimated: wc.stepsEstimated),
          ),
          _Hero(
            label: l10n.calories.toUpperCase(),
            value: wc.kcal.toStringAsFixed(0),
          ),
        ),
        const SizedBox(height: 12),
        row(
          _Hero(
            label: paused ? l10n.paused : l10n.timeHero,
            value: fmtDuration(wc.elapsed),
            sub: timeLeft != null
                ? l10n.timeLeft(fmtDuration(timeLeft!.clamp(0, 99999)))
                : null,
            color: paused ? cs.tertiary : null,
          ),
          _Hero(
            label: '${l10n.distance.toUpperCase()} km',
            value: (wc.distanceM / 1000).toStringAsFixed(2),
          ),
        ),
      ],
    );
    if (wide) {
      return Row(
        children: [
          Expanded(flex: 2, child: speed),
          const SizedBox(width: 16),
          Expanded(flex: 3, child: others),
        ],
      );
    }
    return Column(children: [speed, const SizedBox(height: 12), others]);
  }
}

class _Hero extends StatelessWidget {
  final String label, value;
  final String? sub;
  final Color? color;
  final double size;
  const _Hero({
    required this.label,
    required this.value,
    this.sub,
    this.color,
    this.size = 58,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(
            letterSpacing: 1.5,
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: color ?? cs.onSurfaceVariant,
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: TextStyle(
              fontSize: size,
              height: 1.05,
              fontWeight: FontWeight.w800,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        if (sub != null)
          Text(sub!, style: TextStyle(color: cs.onSurfaceVariant)),
      ],
    );
  }
}

class _Metrics extends StatelessWidget {
  final WorkoutController wc;
  final int? hr;
  final int zone;
  const _Metrics({required this.wc, required this.hr, required this.zone});

  @override
  Widget build(BuildContext context) {
    final inclined =
        (wc.dev.treadmill?.supportsIncline ?? false) || wc.incline != 0;
    final tiles = [
      MetricTile(
        label: l10n.pace,
        value: fmtPace(wc.paceMinPerKm),
        unit: '/km',
        icon: Icons.speed,
      ),
      if (inclined)
        MetricTile(
          label: l10n.inclineLabel,
          value: wc.incline.toStringAsFixed(1),
          unit: '%',
          icon: Icons.terrain,
        ),
      MetricTile(
        label: zone > 0 ? l10n.hrZone(zoneNames[zone]) : l10n.heartRate,
        value: hr?.toString() ?? '--',
        unit: 'bpm',
        icon: Icons.favorite,
        color: zone > 0 ? zoneColors[zone] : null,
      ),
      if (inclined)
        MetricTile(
          label: l10n.elevation,
          value: wc.elevationM.toStringAsFixed(0),
          unit: 'm',
          icon: Icons.landscape,
        ),
    ];
    return GridView(
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 150,
        mainAxisExtent: 80,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
      ),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      children: tiles,
    );
  }
}

class _Controls extends StatelessWidget {
  final WorkoutController wc;
  const _Controls({required this.wc});

  @override
  Widget build(BuildContext context) {
    final t = wc.dev.treadmill;
    final s = context.watch<SettingsStore>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AdjustControl(
          label: l10n.speedMetric,
          value: wc.targetSpeed.toStringAsFixed(1),
          onMinus: () => wc.nudgeSpeed(-1),
          onPlus: () => wc.nudgeSpeed(1),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            for (final v in [3.0, 4.0, 5.0, 6.0, 8.0, 10.0, 12.0])
              if (v <= (t?.maxSpeed ?? 99) && v <= s.speedLimit)
                ActionChip(
                  label: Text(v.toStringAsFixed(0)),
                  onPressed: () => wc.setSpeed(v),
                ),
          ],
        ),
        if (s.manualInclineEnabled) ...[
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: SwitchListTile(
              secondary: const Icon(Icons.terrain),
              title: Text(
                l10n.inclineRisersFitted(s.manualInclinePct.toStringAsFixed(1)),
              ),
              subtitle: Text(l10n.inclineCaloriesNote),
              value: s.manualInclineActive,
              onChanged: (v) => s.setManualIncline(active: v),
            ),
          ),
        ] else if (t?.supportsIncline ?? false) ...[
          const SizedBox(height: 12),
          AdjustControl(
            label: l10n.inclinePercentLabel,
            value: wc.targetIncline.toStringAsFixed(0),
            onMinus: () => wc.nudgeIncline(-1),
            onPlus: () => wc.nudgeIncline(1),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            alignment: WrapAlignment.center,
            children: [
              for (final i in [0.0, 3.0, 6.0, 9.0, 12.0])
                ActionChip(
                  label: Text(l10n.percentValue(i.toStringAsFixed(0))),
                  onPressed: () => wc.setIncline(i),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
