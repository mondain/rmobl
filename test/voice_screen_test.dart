import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rmobl/main.dart';

void main() {
  testWidgets('About opens the app information and licenses', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'RMobl',
      packageName: 'org.gregoire.rmobl',
      version: '1.2.3',
      buildNumber: '45',
      buildSignature: '',
    );
    await tester.pumpWidget(const RmoblApp());
    await tester.tap(find.byTooltip('About RMobl'));
    await tester.pumpAndSettle();

    expect(find.byType(AboutDialog), findsOneWidget);
    expect(find.text('1.2.3 (45)'), findsOneWidget);
    expect(
      find.text('Voice calls and push-to-talk over Reticulum.'),
      findsOneWidget,
    );
    await tester.tap(find.text('View licenses'));
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);
  });

  testWidgets('About reports whether the native libraries work', (
    tester,
  ) async {
    await tester.pumpWidget(
      RmoblApp(
        nativeCheck: () async => (reticulum: true, opus: false, codec2: true),
      ),
    );
    await tester.tap(find.byTooltip('About RMobl'));
    await tester.pumpAndSettle();

    expect(find.text('Reticulum-C: working'), findsOneWidget);
    expect(find.text('libopus: failed'), findsOneWidget);
    expect(find.text('Codec2: working'), findsOneWidget);
  });

  testWidgets('a valid destination can start and end a demo call', (
    tester,
  ) async {
    await tester.pumpWidget(const RmoblApp());

    final callButton = find.byWidgetPredicate(
      (widget) => widget is FilledButton,
    );
    expect(tester.widget<FilledButton>(callButton).onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'invalid');
    await tester.pump();
    expect(tester.widget<FilledButton>(callButton).onPressed, isNull);

    await enterDestination(tester);
    await tester.tap(callButton);
    await tester.pumpAndSettle();
    expect(find.text('Demo call active'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);

    await tester.tap(find.text('End call'));
    await tester.pumpAndSettle();
    expect(find.text('Ready to call'), findsOneWidget);
  });

  testWidgets('push to talk stops on release or cancellation', (tester) async {
    await tester.pumpWidget(const RmoblApp());
    await enterDestination(tester);
    await tester.tap(find.text('Push to talk'));
    await tester.pumpAndSettle();

    for (final cancel in [false, true]) {
      final press = await tester.startGesture(
        tester.getCenter(find.text('Hold to talk')),
      );
      await tester.pump();
      expect(find.text('Demo transmission active'), findsOneWidget);

      if (cancel) {
        await press.cancel();
      } else {
        await press.up();
      }
      await tester.pump();
      expect(find.text('Ready to talk'), findsOneWidget);
    }
  });

  testWidgets('leaving the foreground ends transmission', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const RmoblApp());
    await enterDestination(tester);
    await tester.tap(find.text('Push to talk'));
    await tester.pumpAndSettle();

    final press = await tester.startGesture(
      tester.getCenter(find.text('Hold to talk')),
    );
    await tester.pump();
    expect(find.text('Demo transmission active'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('Ready to talk'), findsOneWidget);
    await press.up();
  });
}

Future<void> enterDestination(WidgetTester tester) async {
  await tester.enterText(
    find.byType(TextField),
    '0123456789abcdef0123456789abcdef',
  );
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}
