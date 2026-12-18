// The coach: choose a goal, follow the weeks, start today's session.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../coach.dart';
import '../l10n.dart';
import '../models.dart';
import '../state.dart';
import '../widgets.dart';
import 'programs.dart';
import 'workout.dart';

/// The plan of the current profile and where it stands, null without a goal.
(CoachPlan, CoachProgress)? coachOf(SettingsStore s, HistoryStore h) {
  final goal = CoachGoal.values.asNameMap()[s.coachGoal];
  if (goal == null) return null;
  final plan = CoachPlan(
    goal,
    days: s.coachDays,
    level: s.coachLevel,
    pace: s.coachPace,
  );
  final since = DateTime.fromMillisecondsSinceEpoch(s.coachSince);
  return (plan, CoachProgress.of(plan, h.sessions, since: since));
}

String _details(WorkoutProgram p) =>
    '${l10n.durationMinutes((p.totalSec / 60).round())}  ·  '
    '${p.estimatedKm.toStringAsFixed(1)} km';

(IconData, String) _goal(CoachGoal g) => switch (g) {
  CoachGoal.weight => (Icons.local_fire_department, l10n.goalWeightHelp),
  CoachGoal.breath => (Icons.air_rounded, l10n.goalBreathHelp),
  CoachGoal.fiveK => (Icons.emoji_events, l10n.goalFiveKHelp),
};

class CoachScreen extends StatelessWidget {
  const CoachScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final now = coachOf(
      context.watch<SettingsStore>(),
      context.watch<HistoryStore>(),
    );
    if (now == null) return const _Onboarding();
    final (plan, progress) = now;
    final cs = Theme.of(context).colorScheme;
    final week = progress.next?.week ?? plan.weeks - 1;
    int doneIn(List<CoachSession> w) =>
        w.where((x) => progress.done.contains(x.id)).length;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.tabCoach),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: l10n.coachAdjust,
            onPressed: () => _adjust(context),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              Text(
                goalName(plan.goal),
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 15),
              ),
              const SizedBox(height: 2),
              Text(
                l10n.coachWeekOf(week + 1, plan.weeks),
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (final (i, w) in plan.sessions.indexed)
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: i == plan.weeks - 1 ? 0 : 4,
                        ),
                        child: LinearProgressIndicator(
                          value: doneIn(w) / w.length,
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(4),
                          backgroundColor: i == week
                              ? cs.primary.withValues(alpha: 0.25)
                              : cs.surfaceContainerHighest,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                l10n.coachDoneCount(progress.done.length, plan.all.length),
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              CoachCard(plan: plan, progress: progress),
              const SizedBox(height: 8),
              for (final (i, w) in plan.sessions.indexed)
                _Week(
                  // A new key when the week changes, so that it opens.
                  key: ValueKey('${plan.goal}/$i/${i == week}'),
                  number: i + 1,
                  sessions: w,
                  done: progress.done,
                  next: progress.next?.id,
                  open: i == week,
                ),
              const SizedBox(height: 16),
              Text(
                l10n.coachGymNote,
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The session to do now, with one big button. On the home and coach screens.
class CoachCard extends StatelessWidget {
  final CoachPlan plan;
  final CoachProgress progress;
  const CoachCard({super.key, required this.plan, required this.progress});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final next = progress.next;
    if (next == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Icon(Icons.emoji_events, size: 48, color: cs.primary),
              const SizedBox(height: 8),
              Text(
                l10n.coachFinished,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () =>
                    context.read<SettingsStore>().setCoach(goal: ''),
                child: Text(l10n.coachChoose),
              ),
            ],
          ),
        ),
      );
    }
    final p = next.program;
    final rest = progress.trainedToday;
    final note = progress.comeback
        ? l10n.coachComeback
        : rest
        ? l10n.coachRest
        : null;
    final connected = context.watch<DeviceManager>().connected;
    final go = connected ? () => startWorkout(context, program: p) : null;
    final label = Text(
      connected ? l10n.coachGo : l10n.connectTreadmillFirst,
      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showProgramDetail(context, p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(height: 6, color: kindColor(next.kind)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    rest ? l10n.coachNextUp : l10n.coachToday,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    kindName(next.kind),
                    style: const TextStyle(
                      fontSize: 26,
                      height: 1.15,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _details(p),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 14),
                  ProgramChart(program: p, height: 56),
                  if (note != null) ...[
                    const SizedBox(height: 10),
                    Text(note, style: TextStyle(color: cs.onSurfaceVariant)),
                  ],
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 56,
                    child: rest
                        ? OutlinedButton(onPressed: go, child: label)
                        : FilledButton(onPressed: go, child: label),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Week extends StatelessWidget {
  final int number;
  final List<CoachSession> sessions;
  final Set<String> done;
  final String? next;
  final bool open;
  const _Week({
    super.key,
    required this.number,
    required this.sessions,
    required this.done,
    required this.next,
    required this.open,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = sessions.where((s) => done.contains(s.id)).length;
    return ExpansionTile(
      initiallyExpanded: open,
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      shape: Border(bottom: BorderSide(color: cs.outlineVariant)),
      collapsedShape: Border(bottom: BorderSide(color: cs.outlineVariant)),
      title: Text(
        l10n.coachWeek(number),
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      trailing: Text(
        '$n/${sessions.length}',
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: n > 0 ? cs.primary : cs.onSurfaceVariant,
        ),
      ),
      children: [
        for (final s in sessions)
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => showProgramDetail(context, s.program),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 5,
                    height: 40,
                    decoration: BoxDecoration(
                      color: kindColor(s.kind),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          kindName(s.kind),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: s.id == next
                                ? FontWeight.w800
                                : FontWeight.w600,
                          ),
                        ),
                        Text(
                          _details(s.program),
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  if (done.contains(s.id))
                    Icon(Icons.check_circle, color: cs.primary)
                  else if (s.id == next)
                    Icon(Icons.play_circle_fill, color: kindColor(s.kind))
                  else
                    Icon(Icons.circle_outlined, color: cs.outline),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Picker extends StatelessWidget {
  final String label;
  final Map<int, String> choices;
  final int value;
  final ValueChanged<int> onChanged;
  const _Picker(this.label, this.choices, this.value, this.onChanged);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 20),
      Text(label, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      SegmentedButton<int>(
        segments: [
          for (final e in choices.entries)
            ButtonSegment(
              value: e.key,
              label: FittedBox(fit: BoxFit.scaleDown, child: Text(e.value)),
            ),
        ],
        showSelectedIcon: false,
        selected: {value},
        onSelectionChanged: (v) => onChanged(v.first),
      ),
    ],
  );
}

class _Onboarding extends StatefulWidget {
  const _Onboarding();

  @override
  State<_Onboarding> createState() => _OnboardingState();
}

class _OnboardingState extends State<_Onboarding> {
  CoachGoal goal = CoachGoal.weight;
  int? days, level;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final cs = Theme.of(context).colorScheme;
    final days = this.days ?? s.coachDays, level = this.level ?? s.coachLevel;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.tabCoach)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              Text(
                l10n.coachIntro,
                style: TextStyle(fontSize: 16, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 20),
              Text(
                l10n.coachGoalLabel,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              for (final g in CoachGoal.values)
                Card(
                  clipBehavior: Clip.antiAlias,
                  color: g == goal ? cs.primaryContainer : null,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      width: g == goal ? 2 : 1,
                      color: g == goal ? cs.primary : cs.outlineVariant,
                    ),
                  ),
                  child: ListTile(
                    selected: g == goal,
                    selectedColor: cs.onPrimaryContainer,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    leading: Icon(_goal(g).$1, size: 32),
                    title: Text(
                      goalName(g),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    subtitle: Text(_goal(g).$2),
                    onTap: () => setState(() => goal = g),
                  ),
                ),
              _days(days, (v) => setState(() => this.days = v)),
              _level(level, (v) => setState(() => this.level = v)),
              const SizedBox(height: 28),
              SizedBox(
                height: 60,
                child: FilledButton(
                  onPressed: () => s.setCoach(
                    goal: goal.name,
                    days: days,
                    level: level,
                    restart: true,
                  ),
                  child: Text(
                    l10n.coachCreate,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void _adjust(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (c) {
    final s = c.watch<SettingsStore>();
    final pace = s.coachPace;
    void close(VoidCallback change) {
      change();
      Navigator.pop(c);
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.coachAdjust, style: Theme.of(c).textTheme.titleLarge),
            _days(s.coachDays, (v) => s.setCoach(days: v)),
            _level(s.coachLevel, (v) => s.setCoach(level: v)),
            const SizedBox(height: 20),
            Text(l10n.coachPace, style: Theme.of(c).textTheme.titleMedium),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton.filledTonal(
                  icon: const Icon(Icons.remove_rounded),
                  onPressed: () => s.setCoach(pace: pace - 0.5),
                ),
                Text(
                  '${pace > 0 ? '+' : ''}${pace.toStringAsFixed(1)} '
                  '${l10n.kmhUnit}',
                  style: Theme.of(c).textTheme.titleLarge,
                ),
                IconButton.filledTonal(
                  icon: const Icon(Icons.add_rounded),
                  onPressed: () => s.setCoach(pace: pace + 0.5),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () => close(() => s.setCoach(restart: true)),
                  child: Text(l10n.coachRestart),
                ),
                TextButton(
                  onPressed: () => close(() => s.setCoach(goal: '')),
                  child: Text(l10n.coachOtherGoal),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  },
);

Widget _days(int value, ValueChanged<int> onChanged) => _Picker(
  l10n.coachDays,
  {for (var d = 2; d <= 5; d++) d: '$d'},
  value,
  onChanged,
);

Widget _level(int value, ValueChanged<int> onChanged) => _Picker(
  l10n.coachLevel,
  {0: l10n.levelBeginner, 1: l10n.levelRegular, 2: l10n.levelSporty},
  value,
  onChanged,
);

/// After a session of the plan: the answer makes the next ones faster or slower.
class CoachFeedback extends StatefulWidget {
  const CoachFeedback({super.key});

  @override
  State<CoachFeedback> createState() => _CoachFeedbackState();
}

class _CoachFeedbackState extends State<CoachFeedback> {
  late final double before = context.read<SettingsStore>().coachPace;
  double? answer;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget choice(double step, IconData icon, String label) => Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
            backgroundColor: answer == step ? cs.primaryContainer : null,
            side: BorderSide(
              color: answer == step ? cs.primary : cs.outlineVariant,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          onPressed: () {
            // Changing one's mind replaces the first answer.
            context.read<SettingsStore>().setCoach(pace: before + step);
            setState(() => answer = step);
          },
          child: Column(
            children: [
              Icon(icon, size: 30),
              const SizedBox(height: 4),
              FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
            ],
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.coachFeel, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Row(
          children: [
            choice(0.5, Icons.sentiment_very_satisfied, l10n.feelEasy),
            choice(0, Icons.sentiment_satisfied, l10n.feelGood),
            choice(-0.5, Icons.sentiment_very_dissatisfied, l10n.feelHard),
          ],
        ),
        if (answer != null && answer != 0) ...[
          const SizedBox(height: 6),
          Text(
            answer! > 0 ? l10n.feelFaster : l10n.feelSlower,
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}
