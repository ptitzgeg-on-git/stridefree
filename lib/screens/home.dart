// Home screen: device connection, weekly goal, quick start.
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../logo.dart';
import '../models.dart';
import '../state.dart';
import '../stats.dart';
import '../widgets.dart';
import 'coach.dart';
import 'profiles.dart';
import 'programs.dart';
import 'scan.dart';
import 'workout.dart';

/// The selected tab: any screen can send the user to another one.
final currentTab = ValueNotifier(0);

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  GoalType goalType = GoalType.none;
  final Map<GoalType, double> goalValues = {
    GoalType.time: 30,
    GoalType.distance: 5,
    GoalType.calories: 300,
  };

  @override
  Widget build(BuildContext context) {
    final dev = context.watch<DeviceManager>();
    final hist = context.watch<HistoryStore>();
    final settings = context.watch<SettingsStore>();
    final cs = Theme.of(context).colorScheme;
    final favorites = [
      for (final p in context.watch<ProgramStore>().all)
        if (settings.favorites.contains(p.id)) p,
    ];

    final coach = coachOf(settings, hist);

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
          children: [
            Row(
              children: [
                const XenoLogo(size: 36),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Xeno_Fitness',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                const _Who(),
              ],
            ),
            const SizedBox(height: 14),
            _DeviceLine(dev: dev),
            if (dev.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(dev.error!, style: TextStyle(color: cs.error)),
              ),
            const SizedBox(height: 20),
            _Week(
              days: hist.thisWeekKm(),
              steps: hist.thisWeekSteps(),
              settings: settings,
              streak: hist.streakDays,
            ),
            const SizedBox(height: 20),
            if (coach == null)
              const _CoachInvite()
            else
              CoachCard(plan: coach.$1, progress: coach.$2),
            const SizedBox(height: 20),

            Text(
              l10n.freeWorkout,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            SegmentedButton<GoalType>(
              segments: [
                ButtonSegment(value: GoalType.none, label: Text(l10n.free)),
                ButtonSegment(
                  value: GoalType.time,
                  label: Text(l10n.timeMetric),
                ),
                ButtonSegment(
                  value: GoalType.distance,
                  label: Text(l10n.distance),
                ),
                ButtonSegment(
                  value: GoalType.calories,
                  label: Text(l10n.calories),
                ),
              ],
              showSelectedIcon: false,
              selected: {goalType},
              onSelectionChanged: (s) => setState(() => goalType = s.first),
            ),
            if (goalType != GoalType.none) ...[
              const SizedBox(height: 12),
              _GoalSlider(
                type: goalType,
                value: goalValues[goalType]!,
                onChanged: (v) => setState(() => goalValues[goalType] = v),
              ),
            ],
            const SizedBox(height: 16),
            _StartButton(
              // One main button at a time: the coach's, when there is a plan.
              main: coach?.$2.next == null,
              onPressed: dev.connected
                  ? () => startWorkout(
                      context,
                      goal: goalType == GoalType.none
                          ? Goal.none
                          : Goal(goalType, goalValues[goalType]!),
                    )
                  : null,
            ),
            if (favorites.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text(
                l10n.favorites,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              SizedBox(
                height: 112,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: favorites.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => _FavoriteCard(favorites[i]),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FavoriteCard extends StatelessWidget {
  final WorkoutProgram p;
  const _FavoriteCard(this.p);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 190,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showProgramDetail(context, p),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  fmtDuration(p.totalSec),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 6),
                Expanded(child: ProgramChart(program: p)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GoalSlider extends StatelessWidget {
  final GoalType type;
  final double value;
  final ValueChanged<double> onChanged;
  const _GoalSlider({
    required this.type,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final (min, max, div, unit) = switch (type) {
      GoalType.time => (5.0, 120.0, 23, l10n.minutesUnit),
      GoalType.distance => (0.5, 42.0, 83, 'km'),
      GoalType.calories => (50.0, 1500.0, 29, 'kcal'),
      GoalType.none => (0.0, 1.0, 1, ''),
    };
    return Row(
      children: [
        Expanded(
          child: Slider(
            min: min,
            max: max,
            divisions: div,
            value: value.clamp(min, max),
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 84,
          child: Text(
            '${type == GoalType.distance ? value.toStringAsFixed(1) : value.toStringAsFixed(0)} $unit',
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _StartButton extends StatelessWidget {
  final bool main;
  final VoidCallback? onPressed;
  const _StartButton({required this.main, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final child = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(Icons.play_arrow_rounded, size: 30),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            onPressed == null ? l10n.connectTreadmillFirst : l10n.start,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
    return SizedBox(
      height: main ? 60 : 52,
      child: main
          ? FilledButton(onPressed: onPressed, child: child)
          : OutlinedButton(onPressed: onPressed, child: child),
    );
  }
}

/// The profile in use; tap to change.
class _Who extends StatelessWidget {
  const _Who();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final name = ProfileStore.nameOf(context.watch<ProfileStore>().current);
    return Tooltip(
      message: l10n.whoIsTraining,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (c) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.whoIsTraining,
                    style: Theme.of(c).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  const ProfilePicker(),
                ],
              ),
            ),
          ),
        ),
        child: Row(
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110),
              child: Text(
                name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 8),
            CircleAvatar(
              radius: 20,
              backgroundColor: cs.primaryContainer,
              child: Text(
                name.characters.firstOrNull?.toUpperCase() ?? '?',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: cs.onPrimaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One big figure and seven bars.
class _GoalBar extends StatelessWidget {
  final double part;
  const _GoalBar(this.part);

  @override
  Widget build(BuildContext context) => LinearProgressIndicator(
    value: part.clamp(0, 1),
    minHeight: 8,
    borderRadius: BorderRadius.circular(4),
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
  );
}

class _Week extends StatelessWidget {
  final List<double> days, steps;
  final SettingsStore settings;
  final int streak;
  const _Week({
    required this.days,
    required this.steps,
    required this.settings,
    required this.streak,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // With both goals, kilometres lead and steps follow under the bar.
    final inKm = settings.goalInKm;
    final km = days.fold(0.0, (a, b) => a + b);
    final walked = steps.fold(0.0, (a, b) => a + b).round();
    final bars = inKm ? days : steps;
    final top = bars.fold(0.1, max);
    final ofSteps = l10n.ofGoalSteps(fmtSteps(settings.weeklyGoalSteps));
    final today = DateTime.now().weekday - 1;
    final small = TextStyle(color: cs.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.thisWeek, style: small),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      inKm ? km.toStringAsFixed(1) : fmtSteps(walked),
                      style: const TextStyle(
                        fontSize: 64,
                        height: 1.05,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Text(
                    inKm
                        ? l10n.ofGoalKm(
                            settings.weeklyGoalKm.toStringAsFixed(0),
                          )
                        : ofSteps,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            for (final (i, v) in bars.indexed)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Column(
                  children: [
                    Container(
                      width: 16,
                      height: 6 + 66 * v / top,
                      decoration: BoxDecoration(
                        color: v > 0 ? cs.primary : cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      dayShort[i].characters.first.toUpperCase(),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: i == today
                            ? FontWeight.w900
                            : FontWeight.w500,
                        color: i == today ? cs.onSurface : cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _GoalBar(
          inKm ? km / settings.weeklyGoalKm : walked / settings.weeklyGoalSteps,
        ),
        if (inKm && settings.goalInSteps) ...[
          const SizedBox(height: 12),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: fmtSteps(walked),
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                TextSpan(
                  text: '  $ofSteps',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          _GoalBar(walked / settings.weeklyGoalSteps),
        ],
        if (streak > 0) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(
                Icons.local_fire_department,
                size: 18,
                color: Color(0xFFF2541B),
              ),
              const SizedBox(width: 4),
              Text(l10n.homeStreak(streak), style: small),
            ],
          ),
        ],
      ],
    );
  }
}

/// Shown until a goal is chosen.
class _CoachInvite extends StatelessWidget {
  const _CoachInvite();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      color: cs.primaryContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        textColor: cs.onPrimaryContainer,
        iconColor: cs.onPrimaryContainer,
        leading: const Icon(Icons.emoji_events, size: 36),
        title: Text(
          l10n.coachChoose,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
        subtitle: Text(l10n.coachIntro),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => currentTab.value = 1,
      ),
    );
  }
}

/// The treadmill and the strap on one line.
class _DeviceLine extends StatelessWidget {
  final DeviceManager dev;
  const _DeviceLine({required this.dev});

  Future<void> _treadmill(BuildContext context) async {
    final d = await showScanSheet(context, ScanKind.treadmill);
    if (d != null && context.mounted) {
      await dev.connectTreadmill(d, context.read<SettingsStore>());
    }
  }

  Future<void> _strap(BuildContext context) async {
    final d = await showScanSheet(context, ScanKind.heartRate);
    if (d != null) await dev.connectHrm(d);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = dev.treadmill;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(
            Icons.directions_run,
            color: t != null ? cs.primary : cs.onSurfaceVariant,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t?.name ?? l10n.noTreadmillConnected,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                if (dev.hrm != null)
                  Text(
                    '${dev.hrm!.name} · ${dev.strapHr ?? '--'} bpm',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          if (dev.busy)
            const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (t == null)
            FilledButton(
              onPressed: () => _treadmill(context),
              child: Text(l10n.connect),
            )
          else
            Icon(Icons.check_circle, color: cs.primary),
          PopupMenuButton<VoidCallback>(
            onSelected: (f) => f(),
            itemBuilder: (_) => [
              if (t != null)
                PopupMenuItem(
                  value: dev.disconnectTreadmill,
                  child: Text('${l10n.disconnect} : ${t.name}'),
                )
              else
                PopupMenuItem(
                  value: dev.connectDemo,
                  child: const Text('Demo'),
                ),
              if (dev.hrm != null)
                PopupMenuItem(
                  value: dev.disconnectHrm,
                  child: Text('${l10n.disconnect} : ${dev.hrm!.name}'),
                )
              else
                PopupMenuItem(
                  value: () => _strap(context),
                  child: Text(l10n.heartRateStrapOptional),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
