import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/main.dart';
import 'package:rmobl/storage/app_storage.dart';

void main() {
  testWidgets('appearance changes and survives reopening', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final saved = <StorageEntry, String>{};
    final storage = AppStorage(
      read: (key) async => saved[key],
      write: (key, value) async => saved[key] = value,
    );

    Brightness brightness() =>
        Theme.of(tester.element(find.byType(VoiceScreen))).brightness;

    Future<void> choose(String mode) async {
      await tester.tap(find.byTooltip('Appearance'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<ThemeMode>, mode),
      );
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(RmoblApp(storage: storage));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.light);

    await choose('Dark');
    expect(brightness(), Brightness.dark);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(RmoblApp(storage: storage));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await choose('Light');
    expect(brightness(), Brightness.light);

    await choose('System');
    expect(brightness(), Brightness.dark);
  });
}
