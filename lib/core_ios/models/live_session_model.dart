import 'package:json_annotation/json_annotation.dart';

part 'live_session_model.g.dart';

/// A package whose subscribers a session lets in (backend `access_packages`).
class SessionAccessPackage {
  final String id;
  final String name;

  const SessionAccessPackage({required this.id, required this.name});

  factory SessionAccessPackage.fromJson(Map<String, dynamic> json) => SessionAccessPackage(
        id: (json['id'] ?? json['_id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

// Who can join a session. Missing or unknown values mean 'everyone', so the
// app keeps working against a backend that predates these fields.
String _accessModeFromJson(Object? value) =>
    value == 'subscribers_free' || value == 'subscribers_only' ? value as String : 'everyone';

List<SessionAccessPackage> _accessPackagesFromJson(Object? value) => value is List
    ? value
        .whereType<Map>()
        .map((e) => SessionAccessPackage.fromJson(Map<String, dynamic>.from(e)))
        .where((p) => p.name.isNotEmpty)
        .toList()
    : const [];

List<Map<String, dynamic>> _accessPackagesToJson(List<SessionAccessPackage> list) =>
    list.map((p) => p.toJson()).toList();

SessionAccessPackage? _accessPackageFromJson(Object? value) =>
    value is Map ? SessionAccessPackage.fromJson(Map<String, dynamic>.from(value)) : null;

Map<String, dynamic>? _accessPackageToJson(SessionAccessPackage? p) => p?.toJson();

@JsonSerializable()
class LiveSessionModel {
  @JsonKey(name: 'session_id')
  final String sessionId;

  final String title;

  final String? description;

  @JsonKey(name: 'subject_id')
  final String? subjectId;

  @JsonKey(name: 'subject_name')
  final String? subjectName;

  @JsonKey(name: 'series_id')
  final String? seriesId;

  @JsonKey(name: 'series_name')
  final String? seriesName;

  @JsonKey(name: 'faculty_id')
  final String? facultyId;

  @JsonKey(name: 'faculty_name')
  final String? facultyName;

  @JsonKey(name: 'faculty_photo_url')
  final String? facultyPhotoUrl;

  @JsonKey(name: 'faculty_specialization')
  final String? facultySpecialization;

  @JsonKey(name: 'scheduled_start_time')
  final String scheduledStartTime;

  @JsonKey(name: 'scheduled_end_time')
  final String scheduledEndTime;

  @JsonKey(name: 'duration_minutes')
  final int durationMinutes;

  @JsonKey(name: 'meeting_link')
  final String? meetingLink;

  @JsonKey(name: 'zoom_meeting_id')
  final String? zoomMeetingId;

  final String platform;

  final String status; // "scheduled", "live", "completed", "cancelled"

  @JsonKey(name: 'max_attendees')
  final int? maxAttendees;

  @JsonKey(name: 'thumbnail_url')
  final String? thumbnailUrl;

  @JsonKey(name: 'visible_to', defaultValue: 'all')
  final String visibleTo;

  @JsonKey(name: 'visible_to_subjects', defaultValue: [])
  final List<String> visibleToSubjects;

  @JsonKey(name: 'visible_to_packages', defaultValue: [])
  final List<String> visibleToPackages;

  final int price;

  @JsonKey(name: 'compare_at_price')
  final int? compareAtPrice;

  @JsonKey(name: 'is_free')
  final bool isFree;

  // Enrollment system fields
  @JsonKey(name: 'enrollment_mode')
  final String? enrollmentMode; // 'open', 'enrollment_required', 'disabled'

  @JsonKey(name: 'capacity_mode')
  final String? capacityMode; // 'limited', 'unlimited'

  @JsonKey(name: 'current_attendees')
  final int? currentAttendees;

  @JsonKey(name: 'guaranteed_seats_for_paid')
  final bool? guaranteedSeatsForPaid;

  @JsonKey(name: 'auto_admit_users')
  final bool? autoAdmitUsers;

  @JsonKey(name: 'allow_join_before_host')
  final bool? allowJoinBeforeHost;

  @JsonKey(name: 'createdAt')
  final String? createdAt;

  @JsonKey(name: 'updatedAt')
  final String? updatedAt;

  /// 'everyone' (default), 'subscribers_free' or 'subscribers_only'.
  @JsonKey(name: 'access_mode', fromJson: _accessModeFromJson)
  final String accessMode;

  /// The packages whose subscribers can join (empty for 'everyone').
  @JsonKey(name: 'access_packages', fromJson: _accessPackagesFromJson, toJson: _accessPackagesToJson)
  final List<SessionAccessPackage> accessPackages;

  /// Signed-in student only: the session is included with their package.
  @JsonKey(name: 'included_for_you', defaultValue: false)
  final bool includedForYou;

  @JsonKey(name: 'included_via_package', fromJson: _accessPackageFromJson, toJson: _accessPackageToJson)
  final SessionAccessPackage? includedViaPackage;

  /// The session's own price (price is 0 for an included student).
  @JsonKey(name: 'list_price')
  final int? listPrice;

  LiveSessionModel({
    required this.sessionId,
    required this.title,
    this.description,
    this.subjectId,
    this.subjectName,
    this.seriesId,
    this.seriesName,
    this.facultyId,
    this.facultyName,
    this.facultyPhotoUrl,
    this.facultySpecialization,
    required this.scheduledStartTime,
    required this.scheduledEndTime,
    required this.durationMinutes,
    this.meetingLink,
    this.zoomMeetingId,
    required this.platform,
    required this.status,
    this.maxAttendees,
    this.thumbnailUrl,
    this.visibleTo = 'all',
    this.visibleToSubjects = const [],
    this.visibleToPackages = const [],
    this.price = 0,
    this.compareAtPrice,
    this.isFree = true,
    this.enrollmentMode,
    this.capacityMode,
    this.currentAttendees,
    this.guaranteedSeatsForPaid,
    this.autoAdmitUsers,
    this.allowJoinBeforeHost,
    this.createdAt,
    this.updatedAt,
    this.accessMode = 'everyone',
    this.accessPackages = const [],
    this.includedForYou = false,
    this.includedViaPackage,
    this.listPrice,
  });

  factory LiveSessionModel.fromJson(Map<String, dynamic> json) =>
      _$LiveSessionModelFromJson(json);

  Map<String, dynamic> toJson() => _$LiveSessionModelToJson(this);

  /// A package rule applies (subscribers free, or subscribers only).
  bool get hasAccessRule => accessMode != 'everyone';

  bool get isSubscribersOnly => accessMode == 'subscribers_only';

  bool get isFreeForSubscribers => accessMode == 'subscribers_free';

  /// Only subscribers can get in and this student is not one: no pay path.
  bool get needsSubscription => isSubscribersOnly && !includedForYou;

  /// "Theory Package", "Theory Package or Combo".
  String get accessPackageNames {
    final names = accessPackages.map((p) => p.name).where((n) => n.isNotEmpty).toList();
    if (names.isEmpty) return 'package';
    if (names.length == 1) return names.first;
    return '${names.sublist(0, names.length - 1).join(', ')} or ${names.last}';
  }

  String get includedPackageName =>
      includedViaPackage?.name ?? (accessPackages.isNotEmpty ? accessPackages.first.name : 'package');

  /// The package to open from "View package" (the first one named).
  String? get accessPackageId => accessPackages.isNotEmpty ? accessPackages.first.id : null;

  /// One line for cards and banners; null when no package rule applies.
  String? get accessLabel {
    if (!hasAccessRule) return null;
    if (includedForYou) return 'Included with your $includedPackageName subscription';
    if (isSubscribersOnly) return 'For $accessPackageNames subscribers';
    return 'Free for $accessPackageNames subscribers';
  }

  LiveSessionModel copyWith({
    String? sessionId,
    String? title,
    String? description,
    String? subjectId,
    String? subjectName,
    String? seriesId,
    String? seriesName,
    String? facultyId,
    String? facultyName,
    String? facultyPhotoUrl,
    String? facultySpecialization,
    String? scheduledStartTime,
    String? scheduledEndTime,
    int? durationMinutes,
    String? meetingLink,
    String? zoomMeetingId,
    String? platform,
    String? status,
    int? maxAttendees,
    String? thumbnailUrl,
    String? visibleTo,
    List<String>? visibleToSubjects,
    List<String>? visibleToPackages,
    int? price,
    int? compareAtPrice,
    bool? isFree,
    String? enrollmentMode,
    String? capacityMode,
    int? currentAttendees,
    bool? guaranteedSeatsForPaid,
    bool? autoAdmitUsers,
    bool? allowJoinBeforeHost,
    String? createdAt,
    String? updatedAt,
    String? accessMode,
    List<SessionAccessPackage>? accessPackages,
    bool? includedForYou,
    SessionAccessPackage? includedViaPackage,
    int? listPrice,
  }) {
    return LiveSessionModel(
      sessionId: sessionId ?? this.sessionId,
      title: title ?? this.title,
      description: description ?? this.description,
      subjectId: subjectId ?? this.subjectId,
      subjectName: subjectName ?? this.subjectName,
      seriesId: seriesId ?? this.seriesId,
      seriesName: seriesName ?? this.seriesName,
      facultyId: facultyId ?? this.facultyId,
      facultyName: facultyName ?? this.facultyName,
      facultyPhotoUrl: facultyPhotoUrl ?? this.facultyPhotoUrl,
      facultySpecialization: facultySpecialization ?? this.facultySpecialization,
      scheduledStartTime: scheduledStartTime ?? this.scheduledStartTime,
      scheduledEndTime: scheduledEndTime ?? this.scheduledEndTime,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      meetingLink: meetingLink ?? this.meetingLink,
      zoomMeetingId: zoomMeetingId ?? this.zoomMeetingId,
      platform: platform ?? this.platform,
      status: status ?? this.status,
      maxAttendees: maxAttendees ?? this.maxAttendees,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      visibleTo: visibleTo ?? this.visibleTo,
      visibleToSubjects: visibleToSubjects ?? this.visibleToSubjects,
      visibleToPackages: visibleToPackages ?? this.visibleToPackages,
      price: price ?? this.price,
      compareAtPrice: compareAtPrice ?? this.compareAtPrice,
      isFree: isFree ?? this.isFree,
      enrollmentMode: enrollmentMode ?? this.enrollmentMode,
      capacityMode: capacityMode ?? this.capacityMode,
      currentAttendees: currentAttendees ?? this.currentAttendees,
      guaranteedSeatsForPaid: guaranteedSeatsForPaid ?? this.guaranteedSeatsForPaid,
      autoAdmitUsers: autoAdmitUsers ?? this.autoAdmitUsers,
      allowJoinBeforeHost: allowJoinBeforeHost ?? this.allowJoinBeforeHost,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      accessMode: accessMode ?? this.accessMode,
      accessPackages: accessPackages ?? this.accessPackages,
      includedForYou: includedForYou ?? this.includedForYou,
      includedViaPackage: includedViaPackage ?? this.includedViaPackage,
      listPrice: listPrice ?? this.listPrice,
    );
  }
}
