/// Reading fields that newer servers send and older ones do not.
library;

/// True only for a real `true`: a missing or odd value is false.
bool jsonTrue(Object? value) => value == true;

/// A non-empty text, or null.
String? jsonText(Object? value) {
  if (value is! String) return null;
  final text = value.trim();
  return text.isEmpty ? null : text;
}

/// The names of a faculty member's subjects, primary first, from their JSON.
/// The server sends `subjects: [{subject_id, name}]`; a plain list of names
/// and an older populated `subject_id: {name}` work too. Ids alone are not
/// names, and a name is listed once.
List<String> facultySubjectNames(Map<String, dynamic> json) {
  final names = <String>[];
  void add(Object? entry) {
    final raw = entry is Map ? entry['name'] : entry;
    final name = jsonText(raw);
    if (name == null || RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(name)) return;
    if (names.any((n) => n.toLowerCase() == name.toLowerCase())) return;
    names.add(name);
  }

  final list = json['subjects'];
  if (list is List) list.forEach(add);
  if (names.isEmpty) {
    for (final key in ['subject', 'subject_id']) {
      if (json[key] is Map) add(json[key]);
    }
  }
  return names;
}

/// What to show for a faculty member's subject: the specialization the app
/// has always shown, and every subject it does not already name.
List<String> facultySubjectLines(
    String? specialization, List<String> subjects) {
  final spec = jsonText(specialization);
  final others =
      subjects.where((s) => s.toLowerCase() != spec?.toLowerCase()).toList();
  // One subject, the same as the specialization: one line, as before.
  if (others.isEmpty) return [if (spec != null) spec];
  return [
    if (spec != null &&
        !subjects.any((s) => s.toLowerCase() == spec.toLowerCase()))
      spec,
    subjects.join(', '),
  ];
}
