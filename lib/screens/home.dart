// Home screen: device connection, weekly goal, quick start.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../logo.dart';
import '../models.dart';
import '../state.dart';
import '../widgets.dart';
import 'profiles.dart';
import 'programs.dart';
import 'scan.dart';
import 'workout.dart';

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
    final weekKm = hist.thisWeekKm().fold(0.0, (a, b) => a + b);

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            Row(
              children: [
                const XenoLogo(size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Xeno_Fitness',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // ------- Who is training -------
            Text(
              l10n.whoIsTraining,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            const ProfilePicker(),
            const SizedBox(height: 12),

            // ------- Weekly goal -------
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    SizedBox(
                      width: 72,
                      height: 72,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          CircularProgressIndicator(
                            value: (weekKm / settings.weeklyGoalKm).clamp(0, 1),
                            strokeWidth: 8,
                            backgroundColor: cs.surfaceContainerHighest,
                            strokeCap: StrokeCap.round,
                          ),
                          Center(
                            child: Text(
                              l10n.percentValue(
                                '${(weekKm / settings.weeklyGoalKm * 100).clamp(0, 999).round()}',
                              ),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.thisWeek,
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                          Text(
                            '${weekKm.toStringAsFixed(1)} / ${settings.weeklyGoalKm.toStringAsFixed(0)} km',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Icon(
                                Icons.local_fire_department,
                                size: 16,
                                color: hist.streakDays > 0
                                    ? Colors.orangeAccent
                                    : cs.onSurfaceVariant,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                l10n.homeStreak(hist.streakDays),
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // ------- Devices -------
            _DeviceCard(dev: dev),
            if (dev.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(dev.error!, style: TextStyle(color: cs.error)),
              ),
            const SizedBox(height: 20),

            // ------- Quick start -------
            Text(
              l10n.quickStart,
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
            SizedBox(
              height: 64,
              child: FilledButton.icon(
                icon: const Icon(Icons.play_arrow_rounded, size: 32),
                label: Text(
                  dev.connected ? l10n.start : l10n.connectTreadmillFirst,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: dev.connected
                    ? () => startWorkout(
                        context,
                        goal: goalType == GoalType.none
                            ? Goal.none
                            : Goal(goalType, goalValues[goalType]!),
                      )
                    : null,
              ),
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

class _DeviceCard extends StatelessWidget {
  final DeviceManager dev;
  const _DeviceCard({required this.dev});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = dev.treadmill;
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: CircleAvatar(
              backgroundColor: t != null
                  ? cs.primary
                  : cs.surfaceContainerHighest,
              child: Icon(
                Icons.directions_run,
                color: t != null ? cs.onPrimary : cs.onSurfaceVariant,
              ),
            ),
            title: Text(t?.name ?? l10n.noTreadmillConnected),
            subtitle: Text(
              t == null
                  ? l10n.supportedTreadmills
                  : l10n.treadmillSummary(
                      (dev.last.speedKmh ?? 0).toStringAsFixed(1),
                      t.maxSpeed.toStringAsFixed(0),
                      t.supportsIncline ? t.maxIncline.round() : 0,
                    ),
            ),
            trailing: dev.busy
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : t != null
                ? TextButton(
                    onPressed: dev.disconnectTreadmill,
                    child: Text(l10n.disconnect),
                  )
                : null,
          ),
          if (t == null && !dev.busy)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.bluetooth_searching),
                      label: Text(l10n.connect),
                      onPressed: () async {
                        final d = await showScanSheet(
                          context,
                          ScanKind.treadmill,
                        );
                        if (d != null && context.mounted) {
                          await dev.connectTreadmill(
                            d,
                            context.read<SettingsStore>(),
                          );
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.science_outlined),
                    label: const Text('Demo'),
                    onPressed: dev.connectDemo,
                  ),
                ],
              ),
            ),
          const Divider(height: 1),
          ListTile(
            dense: true,
            leading: Icon(
              Icons.favorite,
              color: dev.hrm != null ? Colors.redAccent : cs.onSurfaceVariant,
            ),
            title: Text(dev.hrm?.name ?? l10n.heartRateStrapOptional),
            subtitle: dev.hrm != null
                ? Text('${dev.strapHr ?? '--'} bpm')
                : null,
            trailing: dev.hrm != null
                ? TextButton(
                    onPressed: dev.disconnectHrm,
                    child: Text(l10n.disconnect),
                  )
                : TextButton(
                    onPressed: () async {
                      final d = await showScanSheet(
                        context,
                        ScanKind.heartRate,
                      );
                      if (d != null) await dev.connectHrm(d);
                    },
                    child: Text(l10n.connect),
                  ),
          ),
        ],
      ),
    );
  }
}
