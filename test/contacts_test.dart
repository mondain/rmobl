import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/contacts/contact.dart';
import 'package:rmobl/contacts/contacts_store.dart';
import 'package:rmobl/main.dart';
import 'package:rmobl/storage/file_app_storage.dart';

const destination = '0123456789abcdef0123456789abcdef';
const newDestination = 'fedcba9876543210fedcba9876543210';

void main() {
  late Directory directory;
  late ContactsStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('rmobl-contacts-');
    store = ContactsStore(fileAppStorage(() async => directory));
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('contacts survive reopening, editing and clearing the store', () async {
    expect(await store.read(), isEmpty);
    await store.write([Contact(name: ' Alex ', destination: destination)]);
    final reopened = ContactsStore(fileAppStorage(() async => directory));
    expect((await reopened.read()).single.name, 'Alex');

    await reopened.write([Contact(name: 'Sam', destination: newDestination)]);
    expect((await store.read()).single.destination, newDestination);
    await store.write([]);
    expect(await reopened.read(), isEmpty);
  });

  test('a contact can be written to, called, or both', () async {
    await store.write([
      Contact(name: 'Alex', destination: destination),
      Contact(name: 'Sam', messageAddress: ' ${newDestination.toUpperCase()} '),
    ]);

    final saved = await store.read();
    expect(saved[0].messageAddress, isNull);
    expect(saved[1].destination, isNull);
    expect(saved[1].messageAddress, newDestination);
    expect(() => Contact(name: 'Nobody'), throwsFormatException);
    expect(
      () => Contact(name: 'Bad', messageAddress: 'abc'),
      throwsFormatException,
    );
  });

  test('automatic acceptance is off unless saved with a contact', () async {
    await store.write([
      Contact(name: 'Alex', destination: destination),
      Contact(name: 'Sam', destination: newDestination, autoAccept: true),
    ]);

    expect(
      [for (final contact in await store.read()) contact.autoAccept],
      [false, true],
    );
  });

  testWidgets('without live calls, editing keeps automatic acceptance', (
    tester,
  ) async {
    final store = _MemoryContactsStore();
    await store.write([
      Contact(name: 'Alex', destination: destination, autoAccept: true),
    ]);
    await tester.pumpWidget(RmoblApp(contactsStore: store));
    await tester.tap(find.byTooltip('Contacts'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Manage Alex'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Accept calls automatically'), findsNothing);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect((await store.read()).single.autoAccept, isTrue);
  });

  testWidgets('create, edit, select and delete a contact', (tester) async {
    final store = _MemoryContactsStore();
    await tester.pumpWidget(RmoblApp(contactsStore: store));
    await tester.tap(find.byTooltip('Contacts'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add contact'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a name'), findsOneWidget);
    expect(find.text('Enter 32 hexadecimal characters'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'Alex');
    await tester.enterText(find.byType(TextFormField).at(1), destination);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Alex'), findsOneWidget);

    await tester.tap(find.byTooltip('Manage Alex'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'Sam');
    await tester.enterText(find.byType(TextFormField).at(1), newDestination);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam'));
    await tester.pumpAndSettle();
    expect(find.text(newDestination), findsOneWidget);
    expect(find.text('Ready to call'), findsOneWidget);

    await tester.tap(find.byTooltip('Contacts'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Manage Sam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('No contacts yet'), findsOneWidget);
    expect(await store.read(), isEmpty);
  });
}

class _MemoryContactsStore implements ContactsStore {
  List<Contact> _contacts = [];

  @override
  Future<List<Contact>> read() async => _contacts;

  @override
  Future<void> write(List<Contact> contacts) async {
    _contacts = contacts;
  }
}
