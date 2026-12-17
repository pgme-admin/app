/// Which profile details a student is asked for, and which are required.
///
/// The server keeps one set of rules (admin: Settings > Student Profile
/// Fields; `GET /app-settings/profile-fields`). When it cannot be reached, or
/// is older than these rules, [ProfileFieldRules.fallback] keeps the app's
/// behaviour from before: every detail on the sign-up screen required.
///
/// Name and email are always required; phone number (the sign-in number),
/// student ID (made by the server) and email cannot be changed later.
enum ProfileFieldRule { required, optional, off }

class ProfileFieldRules {
  const ProfileFieldRules._(this._rules, this._labels, {required this.fromServer});

  /// The details the admin can set, in the order the screens show them.
  static const List<String> configurableKeys = [
    'date_of_birth',
    'gender',
    'address',
    'ug_college',
    'pg_college',
    'affiliated_organisation',
    'current_designation',
  ];

  /// Labels when the server sends none (the screens' own wording).
  static const Map<String, String> fallbackLabels = {
    'name': 'Full Name',
    'phone_number': 'Phone',
    'student_id': 'Student ID',
    'email': 'Email',
    'date_of_birth': 'Date of Birth',
    'gender': 'Gender',
    'address': 'Address',
    'ug_college': 'UG College',
    'pg_college': 'PG College',
    'affiliated_organisation': 'Affiliated Organisation',
    'current_designation': 'Current Designation',
  };

  /// The app before the server had rules: everything required.
  factory ProfileFieldRules.fallback() => const ProfileFieldRules._({}, {}, fromServer: false);

  /// The `data` of `GET /app-settings/profile-fields`. Anything it cannot
  /// read falls back field by field (to required).
  factory ProfileFieldRules.fromJson(Map<String, dynamic> data) {
    final list = data['fields'];
    if (list is! List) return ProfileFieldRules.fallback();
    final rules = <String, ProfileFieldRule>{};
    final labels = <String, String>{};
    for (final item in list) {
      if (item is! Map) continue;
      final key = item['key'];
      if (key is! String) continue;
      final rule = _parseRule(item['rule']);
      if (rule != null && configurableKeys.contains(key)) rules[key] = rule;
      final label = item['label'];
      if (label is String && label.trim().isNotEmpty && label.trim().length <= 60) {
        labels[key] = label.trim();
      }
    }
    if (rules.isEmpty && labels.isEmpty) return ProfileFieldRules.fallback();
    return ProfileFieldRules._(rules, labels, fromServer: true);
  }

  static ProfileFieldRule? _parseRule(Object? value) {
    switch (value) {
      case 'required':
        return ProfileFieldRule.required;
      case 'optional':
        return ProfileFieldRule.optional;
      case 'off':
        return ProfileFieldRule.off;
    }
    return null;
  }

  final Map<String, ProfileFieldRule> _rules;
  final Map<String, String> _labels;

  /// False when these are the app's own fallback rules.
  final bool fromServer;

  ProfileFieldRule ruleFor(String key) => _rules[key] ?? ProfileFieldRule.required;

  /// Shown on the form (required or optional).
  bool isAsked(String key) => ruleFor(key) != ProfileFieldRule.off;

  bool isRequired(String key) => ruleFor(key) == ProfileFieldRule.required;

  String label(String key) => _labels[key] ?? fallbackLabels[key] ?? key;

  /// The details shown on the form, in screen order.
  List<String> get askedKeys => configurableKeys.where(isAsked).toList();

  /// Labels of the required details that are empty in [values], in screen order.
  List<String> missingRequired(Map<String, String?> values) => [
        for (final key in configurableKeys)
          if (isRequired(key) && (values[key] ?? '').trim().isEmpty) label(key),
      ];
}
