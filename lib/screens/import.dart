// Import from other apps + backup screen.
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../importer.dart';
import '../l10n.dart';
import '../models.dart';
import '../state.dart';

Future<void> saveTextFile(
  BuildContext context,
  String fileName,
  String content,
  String mime,
) async {
  try {
    final uri = await FilePicker.saveFile(
      fileName: fileName,
      bytes: Uint8List.fromList(utf8.encode(content)),
      mimeType: mime,
    );
    if (uri != null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.fileSaved(fileName))));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.couldNotSave(e))));
    }
  }
}

class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  bool busy = false;

  Future<void> _pick() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'xml', 'tcx', 'gpx', 'json'],
    );
    if (files.isEmpty) return;
    setState(() => busy = true);
    final results = <ImportResult>[];
    final errors = <String>[];
    for (final f in files) {
      try {
        final bytes = await f.xFile.readAsBytes();
        results.add(parseImportFile(f.name, bytes));
      } catch (e) {
        errors.add('${f.name}: ${e is FormatException ? e.message : e}');
      }
    }
    setState(() => busy = false);
    if (!mounted) return;
    if (results.isEmpty) {
      _snack(errors.isEmpty ? l10n.couldNotReadFile : errors.join('\n'));
      return;
    }
    await _confirm(results, errors);
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _confirm(List<ImportResult> results, List<String> errors) async {
    final all = results.expand((r) => r.sessions).toList();
    final sources = <String, int>{};
    for (final r in results) {
      r.sources.forEach((k, v) => sources[k] = (sources[k] ?? 0) + v);
    }
    final programs = results.expand((r) => r.programs).toList();
    final settings = results
        .map((r) => r.settings)
        .whereType<Map<String, dynamic>>()
        .firstOrNull;

    // Apple Health: which apps' records should be imported?
    final selected = sources.keys.toSet();

    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setD) {
          final chosen = all
              .where((s) => sources.isEmpty || selected.contains(s.source))
              .toList();
          final km = chosen.fold(0.0, (a, s) => a + s.distanceKm);
          final dates = chosen.map((s) => s.start).toList()..sort();
          String d(DateTime t) => '${t.day}.${t.month}.${t.year}';
          return AlertDialog(
            title: Text(
              l10n.importFormats(
                results.map((r) => r.format).toSet().join(', '),
              ),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.importSelectionSummary(
                      chosen.length,
                      km.toStringAsFixed(1),
                      dates.isEmpty
                          ? ''
                          : '\n${d(dates.first)} – ${d(dates.last)}',
                    ),
                  ),
                  if (programs.isNotEmpty)
                    Text(l10n.customProgramsCount(programs.length)),
                  if (settings != null) Text(l10n.profileSettings),
                  if (sources.length > 1) ...[
                    const SizedBox(height: 12),
                    Text(
                      l10n.sourceApps,
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    for (final e in sources.entries)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: selected.contains(e.key),
                        title: Text('${e.key} (${e.value})'),
                        onChanged: (v) => setD(
                          () => v == true
                              ? selected.add(e.key)
                              : selected.remove(e.key),
                        ),
                      ),
                  ],
                  if (errors.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      l10n.unreadableItems(errors.join(', ')),
                      style: TextStyle(color: Theme.of(c).colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    l10n.importSkipDuplicates,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(c).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed:
                    chosen.isEmpty && programs.isEmpty && settings == null
                    ? null
                    : () => Navigator.pop(c, true),
                child: Text(l10n.importAction),
              ),
            ],
          );
        },
      ),
    );
    if (ok != true || !mounted) return;

    final chosen = all.where(
      (s) => sources.isEmpty || selected.contains(s.source),
    );
    final added = context.read<HistoryStore>().importMany(chosen);
    final pAdded = context.read<ProgramStore>().importMany(programs);
    if (settings != null) context.read<SettingsStore>().restore(settings);
    _snack(l10n.importResultSummary(added, pAdded, chosen.length - added));
  }

  void _backup() {
    final json = buildBackup(
      sessions: context.read<HistoryStore>().sessions,
      programs: context.read<ProgramStore>().custom,
      settings: context.read<SettingsStore>().toJson(),
    );
    final n = DateTime.now();
    saveTextFile(
      context,
      'stridefree-${l10n.backupFileWord}-${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}.json',
      json,
      'application/json',
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget step(IconData icon, String title, String body) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: cs.secondaryContainer,
        child: Icon(icon, color: cs.onSecondaryContainer),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(body),
    );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.transferData)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.importAnotherApp,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l10n.importIntro,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 8),
                      step(
                        Icons.directions_run,
                        l10n.strava,
                        l10n.stravaImportHelp,
                      ),
                      step(
                        Icons.favorite,
                        l10n.appleHealthiPhone,
                        l10n.appleHealthImportHelp,
                      ),
                      step(
                        Icons.description,
                        l10n.tcxGPXFiles,
                        l10n.fileImportHelp,
                      ),
                      step(
                        Icons.table_chart,
                        l10n.manualSpreadsheetCSV,
                        l10n.csvColumnsHelp,
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          icon: busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.file_open),
                          label: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(l10n.chooseFileImport),
                          ),
                          onPressed: busy ? null : _pick,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.backupTitle,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l10n.backupInfo,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.save_alt),
                        label: Text(l10n.backUpJson),
                        onPressed: _backup,
                      ),
                    ],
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

/// In workout details: save a TCX file for uploading to Strava / Garmin.
void exportSessionTcx(BuildContext context, WorkoutSession s) {
  final t = s.start;
  saveTextFile(
    context,
    'stridefree-${t.year}${t.month.toString().padLeft(2, '0')}${t.day.toString().padLeft(2, '0')}-'
        '${t.hour.toString().padLeft(2, '0')}${t.minute.toString().padLeft(2, '0')}.tcx',
    buildTcx(s),
    'application/vnd.garmin.tcx+xml',
  );
}
