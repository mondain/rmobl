import '../reticulum_destination.dart';

class Contact {
  Contact({
    required String name,
    required String destination,
    this.autoAccept = false,
  }) : name = name.trim(),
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
    return Contact(
      name: name,
      destination: destination,
      autoAccept: json['autoAccept'] == true,
    );
  }

  final String name;
  final String destination;

  /// Whether live calls from this destination are accepted without asking.
  final bool autoAccept;

  Map<String, Object> toJson() => {
    'name': name,
    'destination': destination,
    if (autoAccept) 'autoAccept': true,
  };
}
