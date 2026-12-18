// Profile and settings.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../diagnostics.dart';
import '../health.dart';
import '../l10n.dart';
import '../models.dart';
import '../state.dart';
import '../sync.dart';
import '../widgets.dart';
import 'import.dart';
import 'profiles.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final profiles = context.watch<ProfileStore>();
    final me = profiles.current;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.profileAndSettings)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          _Section(l10n.language, [
            _LanguageTile(current: s.language, onChanged: s.setLanguage),
          ]),
          _Section(l10n.appearance, [
            SegmentedButton<String>(
              segments: [
                ButtonSegment(
                  value: 'light',
                  icon: const Icon(Icons.light_mode_outlined),
                  label: Text(l10n.themeLight),
                ),
                ButtonSegment(
                  value: 'dark',
                  icon: const Icon(Icons.dark_mode_outlined),
                  label: Text(l10n.themeDark),
                ),
                ButtonSegment(value: 'system', label: Text(l10n.themeSystem)),
              ],
              showSelectedIcon: false,
              selected: {s.theme},
              onSelectionChanged: (v) => s.setTheme(v.first),
            ),
          ]),
          _Section(l10n.profile, [
            const ProfilePicker(),
            _Row(
              l10n.profileName,
              TextButton.icon(
                icon: const Icon(Icons.edit, size: 18),
                label: Text(ProfileStore.nameOf(me)),
                onPressed: () async {
                  final name = await askProfileName(context, initial: me.name);
                  if (name != null) profiles.rename(me, name);
                },
              ),
            ),
            _Row(
              l10n.weight,
              AdjustControl(
                compact: true,
                label: 'kg',
                value: s.weightKg.toStringAsFixed(0),
                onMinus: () =>
                    s.update(weight: (s.weightKg - 1).clamp(30, 250)),
                onPlus: () => s.update(weight: (s.weightKg + 1).clamp(30, 250)),
              ),
            ),
            _Row(
              l10n.height,
              AdjustControl(
                compact: true,
                label: 'cm',
                value: s.heightCm.toStringAsFixed(0),
                onMinus: () =>
                    s.update(height: (s.heightCm - 1).clamp(100, 230)),
                onPlus: () =>
                    s.update(height: (s.heightCm + 1).clamp(100, 230)),
              ),
            ),
            _Row(
              l10n.age,
              AdjustControl(
                compact: true,
                label: l10n.yearsUnit,
                value: '${s.age}',
                onMinus: () => s.update(age: (s.age - 1).clamp(10, 100)),
                onPlus: () => s.update(age: (s.age + 1).clamp(10, 100)),
              ),
            ),
            Text(
              l10n.profileFormulaHelp(s.maxHr),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            if (me.id.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  style: TextButton.styleFrom(foregroundColor: cs.error),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: Text('${l10n.deleteProfile} : ${me.name}'),
                        content: Text(
                          context.read<SyncStore?>() == null
                              ? l10n.deleteProfileBody
                              : '${l10n.deleteProfileBody}\n\n${l10n.deleteProfileSynced}',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c, false),
                            child: Text(l10n.cancel),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(c, true),
                            child: Text(l10n.delete),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) await profiles.remove(me);
                  },
                  child: Text(l10n.deleteProfile),
                ),
              ),
          ]),
          _Section(l10n.goals, [
            _Row(
              l10n.weeklyGoal,
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'km', label: Text(l10n.goalKm)),
                  ButtonSegment(value: 'steps', label: Text(l10n.steps)),
                  ButtonSegment(value: 'both', label: Text(l10n.goalBoth)),
                ],
                showSelectedIcon: false,
                selected: {s.goalKind},
                onSelectionChanged: (v) => s.update(goal: v.first),
              ),
              stacked: true,
            ),
            if (s.goalInKm)
              _Row(
                l10n.distance,
                AdjustControl(
                  compact: true,
                  label: 'km',
                  value: s.weeklyGoalKm.toStringAsFixed(0),
                  onMinus: () =>
                      s.update(weekly: (s.weeklyGoalKm - 1).clamp(1, 300)),
                  onPlus: () =>
                      s.update(weekly: (s.weeklyGoalKm + 1).clamp(1, 300)),
                ),
              ),
            if (s.goalInSteps)
              _Row(
                l10n.steps,
                AdjustControl(
                  compact: true,
                  label: l10n.steps.toLowerCase(),
                  value: fmtSteps(s.weeklyGoalSteps),
                  onMinus: () => s.update(
                    weeklySteps: (s.weeklyGoalSteps - 1000).clamp(1000, 400000),
                  ),
                  onPlus: () => s.update(
                    weeklySteps: (s.weeklyGoalSteps + 1000).clamp(1000, 400000),
                  ),
                ),
              ),
          ]),
          _Section(l10n.safetyControl, [
            _Row(
              l10n.speedLimit,
              AdjustControl(
                compact: true,
                label: l10n.kmhUnit,
                value: s.speedLimit.toStringAsFixed(0),
                onMinus: () => s.update(limit: (s.speedLimit - 1).clamp(3, 25)),
                onPlus: () => s.update(limit: (s.speedLimit + 1).clamp(3, 25)),
              ),
            ),
            _Row(
              l10n.speedStep,
              SegmentedButton<double>(
                segments: const [
                  ButtonSegment(value: 0.1, label: Text('0.1')),
                  ButtonSegment(value: 0.5, label: Text('0.5')),
                  ButtonSegment(value: 1.0, label: Text('1.0')),
                ],
                showSelectedIcon: false,
                selected: {s.speedStep},
                onSelectionChanged: (v) => s.update(step: v.first),
              ),
              // The three-part button stacks automatically when it doesn't fit.
              stacked: true,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.countdown3Seconds),
              subtitle: Text(l10n.countdownSwitchHelp),
              value: s.appCountdown ?? true,
              onChanged: s.setAppCountdown,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.programBeeps),
              subtitle: Text(l10n.programBeepsHelp),
              value: s.beeps,
              onChanged: s.setBeeps,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.coachVoice),
              subtitle: Text(l10n.coachVoiceHelp),
              value: s.coachVoice,
              onChanged: s.setCoachVoice,
            ),
          ]),
          _Section(l10n.heartRateZones, [
            for (var z = 1; z <= 5; z++)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  radius: 8,
                  backgroundColor: zoneColors[z],
                ),
                title: Text(l10n.zoneRow(z, zoneNames[z])),
                trailing: Text(
                  '${(s.maxHr * (0.4 + z * 0.1)).round()}–${(s.maxHr * (0.5 + z * 0.1)).round()} bpm',
                ),
              ),
          ]),
          _Section(l10n.manualIncline, [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.myTreadmillHasManualIncline),
              subtitle: Text(l10n.manualInclineSwitchHelp),
              value: s.manualInclineEnabled,
              onChanged: (v) => s.setManualIncline(enabled: v),
            ),
            if (s.manualInclineEnabled) ...[
              _Row(
                l10n.inclineLabel,
                AdjustControl(
                  compact: true,
                  label: '%',
                  value: s.manualInclinePct.toStringAsFixed(1),
                  onMinus: () => s.setManualIncline(
                    pct: (s.manualInclinePct - 0.5).clamp(0.5, 15),
                  ),
                  onPlus: () => s.setManualIncline(
                    pct: (s.manualInclinePct + 0.5).clamp(0.5, 15),
                  ),
                ),
              ),
              Text(
                l10n.manualInclineHelp,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ],
          ]),
          _Section(l10n.myData, [
            const _SyncTile(),
            if (HealthStore.supported) const _HealthTile(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.swap_horiz),
              title: Text(l10n.importBackUpData),
              subtitle: Text(l10n.stravaAppleHealthTCXGPX),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ImportScreen()),
              ),
            ),
          ]),
          _Section(l10n.fitshowTreadmills, [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.treadmillSpeedMiles),
              subtitle: Text(l10n.fitshowMilesHelp),
              value: s.fitshowMiles,
              onChanged: (v) => s.setFitShow(miles: v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.preferFitShowProtocol),
              subtitle: Text(l10n.useFitShowIfTreadmillSupports),
              value: s.preferFitShow,
              onChanged: (v) => s.setFitShow(prefer: v),
            ),
          ]),
          _Section(l10n.diagnostics, const [_DiagnosticsCard()]),
          _Section(l10n.about, [
            Text(
              l10n.aboutDescription,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ]),
        ],
      ),
    );
  }
}

class _SyncTile extends StatelessWidget {
  const _SyncTile();

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<SyncStore?>();
    if (sync == null) return const SizedBox.shrink();
    final ok = sync.lastOk;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(sync.failed ? Icons.cloud_off : Icons.cloud_done_outlined),
      title: Text(l10n.syncTitle),
      subtitle: Text(
        sync.running
            ? l10n.syncRunning
            : sync.failed
            ? l10n.syncFailed
            : ok == null
            ? l10n.syncWaiting
            : l10n.syncDone(TimeOfDay.fromDateTime(ok).format(context)),
      ),
      trailing: IconButton(
        icon: const Icon(Icons.sync),
        tooltip: l10n.syncTitle,
        onPressed: sync.running ? null : sync.sync,
      ),
    );
  }
}

class _HealthTile extends StatelessWidget {
  const _HealthTile();

  @override
  Widget build(BuildContext context) {
    context.watch<ProfileStore>(); // the switch belongs to the current profile
    final health = context.watch<HealthStore?>();
    if (health == null) return const SizedBox.shrink();
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      secondary: const Icon(Icons.favorite_outline),
      title: Text(l10n.healthTitle),
      subtitle: Text(l10n.healthHelp),
      value: health.enabled,
      onChanged: (v) async {
        final messenger = ScaffoldMessenger.of(context);
        if (!await health.setEnabled(v)) {
          messenger.showSnackBar(SnackBar(content: Text(l10n.healthDenied)));
        }
      },
    );
  }
}

class _DiagnosticsCard extends StatefulWidget {
  const _DiagnosticsCard();

  @override
  State<_DiagnosticsCard> createState() => _DiagnosticsCardState();
}

class _DiagnosticsCardState extends State<_DiagnosticsCard> {
  bool _hasFile = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refreshFile();
  }

  Future<void> _refreshFile() async {
    final has = await DiagnosticsLog.instance.hasLogFile();
    if (!mounted) return;
    setState(() => _hasFile = has);
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggle(bool enable, SettingsStore s) async {
    if (enable) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          scrollable: true,
          icon: const Icon(Icons.bug_report_outlined),
          title: Text(l10n.enableDiagnosticLogTitle),
          content: Text(l10n.enableDiagnosticLogMessage),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(l10n.enable),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => _busy = true);
      final ok = await DiagnosticsLog.instance.startNewSession();
      if (!mounted) return;
      if (ok) s.setDiagnosticsLog(true);
      setState(() => _busy = false);
      _snack(ok ? l10n.diagnosticLogEnabled : l10n.diagnosticLogStartError);
      await _refreshFile();
    } else {
      setState(() => _busy = true);
      await DiagnosticsLog.instance.stop();
      if (!mounted) return;
      s.setDiagnosticsLog(false);
      setState(() => _busy = false);
      _snack(l10n.diagnosticLogDisabled);
      await _refreshFile();
    }
  }

  Future<void> _export() async {
    setState(() => _busy = true);
    final text = await DiagnosticsLog.instance.readLogText();
    if (!mounted) return;
    setState(() => _busy = false);
    if (text == null || text.isEmpty) {
      _snack(l10n.diagnosticLogNoFile);
      return;
    }
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${now.year}${two(now.month)}${two(now.day)}_'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    await saveTextFile(
      context,
      'stridefree_diagnostics_$stamp.txt',
      text,
      'text/plain',
    );
  }

  Future<void> _delete(SettingsStore s) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.delete_outline),
        title: Text(l10n.diagnosticLogDeleteTitle),
        content: Text(l10n.diagnosticLogDeleteMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(l10n.diagnosticLogDeleteConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    if (s.diagnosticsLogEnabled) {
      await DiagnosticsLog.instance.stop();
      if (!mounted) return;
      s.setDiagnosticsLog(false);
    }
    final ok = await DiagnosticsLog.instance.deleteLog();
    if (!mounted) return;
    setState(() => _busy = false);
    _snack(
      ok ? l10n.diagnosticLogDeleteSuccess : l10n.diagnosticLogDeleteError,
    );
    await _refreshFile();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.bug_report_outlined),
          title: Text(l10n.diagnosticLog),
          subtitle: Text(l10n.diagnosticLogHelp),
          value: s.diagnosticsLogEnabled,
          onChanged: _busy ? null : (v) => _toggle(v, s),
        ),
        const SizedBox(height: 8),
        Text(
          l10n.diagnosticLogNote,
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
        if (_hasFile) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy ? null : _export,
            icon: const Icon(Icons.file_download_outlined),
            label: Text(l10n.diagnosticLogExport),
          ),
          TextButton.icon(
            onPressed: _busy ? null : () => _delete(s),
            icon: const Icon(Icons.delete_outline),
            label: Text(l10n.diagnosticLogDelete),
          ),
        ],
      ],
    );
  }
}

/// Supported language codes (stored values).
const _langCodes = ['system', 'tr', 'en', 'es', 'fr'];

/// Language names are shown in their own language so users can find theirs even
/// if the app opens in another language.
String _langName(String code) => switch (code) {
  'tr' => 'Türkçe',
  'en' => 'English',
  'es' => 'Español',
  'fr' => 'Français',
  _ => l10n.system,
};

/// Language picker: a radio list dialog instead of a SegmentedButton so the
/// picker scales to more languages (see ACCESSIBILITY.md).
class _LanguageTile extends StatelessWidget {
  final String current;
  final ValueChanged<String> onChanged;

  const _LanguageTile({required this.current, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final currentName = current == 'system'
        ? '${_langName('system')} · ${_langName(l10n.localeName)}'
        : _langName(current);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.translate),
      title: Text(currentName),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _pick(context),
    );
  }

  Future<void> _pick(BuildContext context) async {
    final picked = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(l10n.language),
        children: [
          RadioGroup<String>(
            groupValue: current,
            onChanged: (v) => Navigator.pop(c, v),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final code in _langCodes)
                  RadioListTile<String>(
                    value: code,
                    title: Text(_langName(code)),
                    subtitle: code == 'system'
                        ? Text(l10n.phoneLanguage)
                        : null,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (picked != null && picked != current) onChanged(picked);
  }
}

class _Section extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _Section(this.title, this.children);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  final String label;
  final Widget child;

  /// Stack the label and control when they do not fit side by side.
  final bool stacked;

  const _Row(this.label, this.child, {this.stacked = false});

  @override
  Widget build(BuildContext context) {
    final padding = const EdgeInsets.symmetric(vertical: 4);
    if (!stacked) {
      return Padding(
        padding: padding,
        child: Row(
          children: [
            Expanded(child: Text(label)),
            child,
          ],
        ),
      );
    }
    // Let the child move to the next run only when it does not fit next to the
    // label, instead of deciding from a fixed screen-width threshold.
    return Padding(
      padding: padding,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 4,
        children: [Text(label), child],
      ),
    );
  }
}
