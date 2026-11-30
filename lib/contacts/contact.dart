import '../reticulum_destination.dart';

class Contact {
  Contact({required String name, required String destination})
    : name = name.trim(),
      destination = destination.trim().toLowerCase() {
    if (this.name.isEmpty || !isReticulumDestination(this.destination)) {
      throw const FormatException('Invalid contact');
    }
  }

  factory Contact.fromJson(Map<String, Object?> json) {
    final name = json['name'];
    final destination = json['destination'];
    if (name is! String || destination is! String) {
      throw const FormatException('Invalid contact');
    }
    return Contact(name: name, destination: destination);
  }

  final String name;
  final String destination;

  Map<String, String> toJson() => {'name': name, 'destination': destination};
}
