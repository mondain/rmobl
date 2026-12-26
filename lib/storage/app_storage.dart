enum StorageEntry {
  contacts('contacts.json', 'rmobl.contacts.v1'),
  theme('theme.txt', 'rmobl.theme.v1'),
  connection('connection.json', 'rmobl.connection.v1'),
  stamp('stamp.txt', 'rmobl.stamp.v1'),
  messages('messages.json', 'rmobl.messages.v1'),
  compactStamp('compact_stamp.txt', 'rmobl.compact_stamp.v1'),
  messageFormat('message_format.txt', 'rmobl.message_format.v1'),
  messageStamp('message_stamp.txt', 'rmobl.message_stamp.v1');

  const StorageEntry(this.fileName, this.browserKey);

  final String fileName;
  final String browserKey;
}

class AppStorage {
  const AppStorage({required this.read, required this.write});

  final Future<String?> Function(StorageEntry) read;
  final Future<void> Function(StorageEntry, String) write;
}
