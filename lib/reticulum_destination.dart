final _destinationPattern = RegExp(r'^[0-9a-fA-F]{32}$');

bool isReticulumDestination(String value) =>
    _destinationPattern.hasMatch(value.trim());
