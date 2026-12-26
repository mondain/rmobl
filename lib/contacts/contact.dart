import '../reticulum_destination.dart';

/// Someone saved, by the address they are called at, the address they are
/// written to, or both.
class Contact {
  Contact({
    required String name,
    String? destination,
    String? messageAddress,
    this.autoAccept = false,
  }) : name = name.trim(),
       destination = _clean(destination),
       messageAddress = _clean(messageAddress) {
    final addresses = [this.destination, this.messageAddress].nonNulls;
    if (this.name.isEmpty ||
        addresses.isEmpty ||
        !addresses.every(isReticulumDestination)) {
      throw const FormatException('Invalid contact');
    }
  }

  factory Contact.fromJson(Map<String, Object?> json) {
    final name = json['name'];
    final destination = json['destination'];
    final messageAddress = json['messageAddress'];
    if (name is! String ||
        destination is! String? ||
        messageAddress is! String?) {
      throw const FormatException('Invalid contact');
    }
    return Contact(
      name: name,
      destination: destination,
      messageAddress: messageAddress,
      autoAccept: json['autoAccept'] == true,
    );
  }

  static String? _clean(String? address) {
    final text = address?.trim().toLowerCase();
    return text == null || text.isEmpty ? null : text;
  }

  final String name;
  final String? destination;

  /// The LXMF address messages to them go to.
  final String? messageAddress;

  /// Whether live calls from this destination are accepted without asking.
  final bool autoAccept;

  Contact withMessageAddress(String address) => Contact(
    name: name,
    destination: destination,
    messageAddress: address,
    autoAccept: autoAccept,
  );

  Map<String, Object> toJson() => {
    'name': name,
    'destination': ?destination,
    'messageAddress': ?messageAddress,
    if (autoAccept) 'autoAccept': true,
  };
}
