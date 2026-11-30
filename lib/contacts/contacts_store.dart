import 'dart:convert';

import '../storage/app_storage.dart';
import 'contact.dart';

class ContactsStore {
  const ContactsStore(this._storage);

  final AppStorage _storage;

  Future<List<Contact>> read() async {
    final contents = await _storage.read(StorageEntry.contacts);
    if (contents == null) return [];

    final data = jsonDecode(contents);
    if (data is! List) throw const FormatException('Invalid address book');
    return [
      for (final item in data)
        if (item is Map<String, Object?>)
          Contact.fromJson(item)
        else
          throw const FormatException('Invalid contact'),
    ];
  }

  Future<void> write(List<Contact> contacts) => _storage.write(
    StorageEntry.contacts,
    jsonEncode([for (final contact in contacts) contact.toJson()]),
  );
}
