import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'coach_voice.dart';
import 'diagnostics.dart';
import 'health.dart';
import 'l10n.dart';
import 'models.dart';
import 'screens/coach.dart';
import 'screens/history.dart';
import 'screens/home.dart';
import 'screens/programs.dart';
import 'screens/settings.dart';
import 'state.dart';
import 'sync.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  prefs = await SharedPreferences.getInstance();
  await CoachVoice.load();

  final settings = SettingsStore()..applyLanguage();
  DiagnosticsLog.instance.onLimitReached = () {
    if (settings.diagnosticsLogEnabled) {
      settings.setDiagnosticsLog(false);
    }
  };
  await DiagnosticsLog.instance.init(enabled: settings.diagnosticsLogEnabled);
  final history = HistoryStore();
  final devices = DeviceManager();
  final workout = WorkoutController(devices, settings, history);
  final programs = ProgramStore();
  final profiles = ProfileStore(settings, history);
  final health = HealthStore(profiles, history);
  final sync = SyncStore.fromBuild(
    profiles,
    settings,
    history,
    programs,
    () => workout.active,
  )?..sync();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: history),
        ChangeNotifierProvider.value(value: devices),
        ChangeNotifierProvider.value(value: workout),
        ChangeNotifierProvider.value(value: programs),
        ChangeNotifierProvider.value(value: profiles),
        ChangeNotifierProvider<HealthStore?>.value(value: health),
        ChangeNotifierProvider<SyncStore?>.value(value: sync),
      ],
      child: const StrideFreeApp(),
    ),
  );
}

class StrideFreeApp extends StatefulWidget {
  const StrideFreeApp({super.key});

  @override
  State<StrideFreeApp> createState() => _StrideFreeAppState();
}

class _StrideFreeAppState extends State<StrideFreeApp>
    with WidgetsBindingObserver {
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _showActiveLogNotice());
  }

  /// The diagnostic log persists across launches; make sure the user knows it
  /// is still running when the app comes back.
  void _showActiveLogNotice() {
    if (!mounted) return;
    final settings = context.read<SettingsStore>();
    if (!settings.diagnosticsLogEnabled) return;
    final messenger = _messengerKey.currentState;
    if (messenger == null) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.diagnosticLogActive),
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
          label: l10n.diagnosticLogStop,
          onPressed: () {
            settings.setDiagnosticsLog(false);
            DiagnosticsLog.instance.stop();
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Update the strings when the phone language changes while "system" is selected.
  @override
  void didChangeLocales(List<Locale>? locales) {
    final settings = context.read<SettingsStore>();
    if (settings.language == 'system') settings.applyLanguage();
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild the whole tree when the language changes (the selected tab is kept).
    final lang = context.select<SettingsStore, String>((s) => s.language);
    final locale = context.select<SettingsStore, Locale?>(
      (s) => s.localeOverride,
    );
    final theme = context.select<SettingsStore, String>((s) => s.theme);
    return MaterialApp(
      key: ValueKey(lang),
      scaffoldMessengerKey: _messengerKey,
      title: 'Xeno_Fitness',
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      debugShowCheckedModeBanner: false,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      themeMode: ThemeMode.values.asNameMap()[theme] ?? ThemeMode.light,
      home: const RootNav(),
    );
  }
}

class RootNav extends StatefulWidget {
  const RootNav({super.key});
  @override
  State<RootNav> createState() => _RootNavState();
}

class _RootNavState extends State<RootNav> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkRecovery());
  }

  /// If the app closed during a workout, recover the unfinished workout.
  Future<void> _checkRecovery() async {
    final wc = context.read<WorkoutController>();
    final s = wc.recoverable;
    if (s == null || !mounted) return;
    final save = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.restore),
        title: Text(l10n.unfinishedWorkout),
        content: Text(
          '${l10n.recoveryMessage}\n\n'
          '${s.title}\n${fmtDuration(s.durationSec)} · '
          '${s.distanceKm.toStringAsFixed(2)} km · ${s.kcal.round()} kcal',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(l10n.delete),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(l10n.saveHistory),
          ),
        ],
      ),
    );
    wc.resolveRecovery(save: save ?? false);
  }

  static const pages = [
    HomeScreen(),
    CoachScreen(),
    ProgramsScreen(),
    HistoryScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: currentTab,
    builder: (context, index, _) => Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: IndexedStack(index: index, children: pages),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) => currentTab.value = i,
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.directions_run),
            label: l10n.run,
          ),
          NavigationDestination(
            icon: const Icon(Icons.emoji_events_outlined),
            label: l10n.tabCoach,
          ),
          NavigationDestination(
            icon: const Icon(Icons.view_timeline),
            label: l10n.programs,
          ),
          NavigationDestination(
            icon: const Icon(Icons.insights),
            label: l10n.history,
          ),
          NavigationDestination(
            icon: const Icon(Icons.person),
            label: l10n.profile,
          ),
        ],
      ),
    ),
  );
}
