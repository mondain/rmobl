import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rmobl/main.dart';

import 'ptt_fakes.dart';

void main() {
  testWidgets('About carries the privacy policy and its address', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    PackageInfo.setMockInitialValues(
      appName: 'RMobl',
      packageName: 'org.gregoire.rmobl',
      version: '1.2.3',
      buildNumber: '45',
      buildSignature: '',
    );
    await tester.pumpWidget(
      RmoblApp(
        contactsStore: MemoryContactsStore(),
        nativeCheck: () async => null,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('About RMobl'));
    await tester.pumpAndSettle();

    expect(find.textContaining('collects no data'), findsOneWidget);
    expect(
      find.textContaining('Message history is kept on this device'),
      findsOneWidget,
    );
    expect(
      find.text('https://mondain.github.io/rmobl/privacy.html'),
      findsOneWidget,
    );
    expect(find.text('https://github.com/mondain/rmobl'), findsOneWidget);
  });
}
