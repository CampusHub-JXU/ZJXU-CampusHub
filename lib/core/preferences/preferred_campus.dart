enum PreferredCampus {
  none('未设置'),
  lianglin('梁林校区'),
  pinghu('平湖校区');

  const PreferredCampus(this.label);
  final String label;

  bool matches(String campus) =>
      this != none && (campus == label || campus == '嘉兴大学$label');
}

String stripPreferredCampusPrefix(
  String rawLocation,
  PreferredCampus preferred,
) {
  final location = rawLocation.trim();
  if (preferred == PreferredCampus.none) return location;
  for (final prefix in ['嘉兴大学${preferred.label}', preferred.label]) {
    if (location.startsWith(prefix)) {
      final room = location
          .substring(prefix.length)
          .replaceFirst(RegExp(r'^[\s·/\-]+'), '');
      if (room.isNotEmpty) return room;
    }
  }
  return location;
}
