import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stride_free/l10n.dart';
import 'package:stride_free/screens/settings.dart';
import 'package:stride_free/state.dart';

/// The language picker shows all four options (system + tr + en + es) in one
/// list, stores the selection and switches the UI language immediately.
void main() {
  testWidgets(
    'language picker lists four languages and applies the selection',
    (tester) async {
      // Narrow phone width + long surface: all settings sections are built, so
      // Spanish text overflow is checked too.
      tester.view.physicalSize = const Size(360, 3600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      final settings = SettingsStore();
      addTearDown(() => applyLocale(const Locale('tr')));

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider(
              create: (_) => ProfileStore(settings, HistoryStore()),
            ),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );

      // With "system" selected, the phone's language is shown next to it.
      expect(find.text('Sistem · Türkçe'), findsOneWidget);
      expect(find.text('Dil'), findsOneWidget); // section header only

      await tester.tap(find.byIcon(Icons.translate));
      await tester.pumpAndSettle();

      for (final name in ['Türkçe', 'English', 'Español']) {
        expect(find.text(name), findsOneWidget);
      }

      await tester.tap(find.text('Español'));
      await tester.pumpAndSettle();

      expect(settings.language, 'es');
      expect(l10n.localeName, 'es');
      expect(find.text('Idioma'), findsOneWidget); // section header only
      expect(find.text('Español'), findsOneWidget);
      expect(find.text('Diagnóstico'), findsOneWidget);
      expect(find.text('Registro de diagnóstico'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Acerca de'), 200);
      expect(find.text('Acerca de'), findsOneWidget);
    },
  );
}
