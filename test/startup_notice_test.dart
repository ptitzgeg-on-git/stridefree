import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stride_free/l10n.dart';
import 'package:stride_free/main.dart';
import 'package:stride_free/state.dart';

void main() {
  testWidgets('shows the active diagnostic log notice at startup', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'diagLog': true, 'lang': 'tr'});
    prefs = await SharedPreferences.getInstance();
    final settings = SettingsStore()..applyLanguage();
    final history = HistoryStore();
    final devices = DeviceManager();
    final workout = WorkoutController(devices, settings, history);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: history),
          ChangeNotifierProvider.value(value: devices),
          ChangeNotifierProvider.value(value: workout),
          ChangeNotifierProvider(create: (_) => ProgramStore()),
          ChangeNotifierProvider(
            create: (_) => ProfileStore(settings, history),
          ),
        ],
        child: const StrideFreeApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text(l10n.diagnosticLogActive), findsOneWidget);

    await tester.tap(find.text(l10n.diagnosticLogStop));
    await tester.pump();

    expect(settings.diagnosticsLogEnabled, isFalse);
  });
}
