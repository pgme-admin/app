import 'package:json_annotation/json_annotation.dart';
import 'package:pgme/core/utils/json_fields.dart';

part 'faculty_model.g.dart';

@JsonSerializable()
class FacultyModel {
  @JsonKey(name: 'faculty_id')
  final String facultyId;

  final String name;

  @JsonKey(name: 'photo_url')
  final String? photoUrl;

  final String? bio;

  final String? qualifications;

  @JsonKey(name: 'experience_years')
  final int? experienceYears;

  @JsonKey(defaultValue: '')
  final String specialization;

  /// Names of all their subjects, primary first (empty from servers that
  /// send one subject only).
  @JsonKey(defaultValue: <String>[])
  final List<String> subjects;

  @JsonKey(name: 'is_active', defaultValue: true)
  final bool isActive;

  @JsonKey(name: 'createdAt')
  final String? createdAt;

  FacultyModel({
    required this.facultyId,
    required this.name,
    this.photoUrl,
    this.bio,
    this.qualifications,
    this.experienceYears,
    required this.specialization,
    this.subjects = const [],
    required this.isActive,
    this.createdAt,
  });

  factory FacultyModel.fromJson(Map<String, dynamic> json) =>
      _$FacultyModelFromJson({...json, 'subjects': facultySubjectNames(json)});

  /// The specialization and subjects to show under the name.
  List<String> get subjectLines =>
      facultySubjectLines(specialization, subjects);

  Map<String, dynamic> toJson() => _$FacultyModelToJson(this);

  FacultyModel copyWith({
    String? facultyId,
    String? name,
    String? photoUrl,
    String? bio,
    String? qualifications,
    int? experienceYears,
    String? specialization,
    List<String>? subjects,
    bool? isActive,
    String? createdAt,
  }) {
    return FacultyModel(
      facultyId: facultyId ?? this.facultyId,
      name: name ?? this.name,
      photoUrl: photoUrl ?? this.photoUrl,
      bio: bio ?? this.bio,
      qualifications: qualifications ?? this.qualifications,
      experienceYears: experienceYears ?? this.experienceYears,
      specialization: specialization ?? this.specialization,
      subjects: subjects ?? this.subjects,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
