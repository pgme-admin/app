import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/models/faculty_model.dart';
import 'package:pgme/core/models/workshop_model.dart';
import 'package:pgme/core/utils/json_fields.dart';

void main() {
  Map<String, dynamic> json([Map<String, dynamic> extra = const {}]) => {
        'faculty_id': 'f1',
        'name': 'Dr A',
        'specialization': 'Medicine',
        'is_active': true,
        ...extra,
      };

  test('all subjects, primary first, as the server sends them', () {
    final f = FacultyModel.fromJson(json({
      'subject_id': '64b000000000000000000001',
      'subjects': [
        {
          'subject_id': '64b000000000000000000001',
          'name': 'Anatomy',
          'icon_url': null
        },
        {'subject_id': '64b000000000000000000002', 'name': 'Physiology'},
      ],
    }));
    expect(f.subjects, ['Anatomy', 'Physiology']);
    expect(f.subjectLines, ['Medicine', 'Anatomy, Physiology']);
    expect(FacultyModel.fromJson(f.toJson()).subjects, f.subjects);
  });

  test('an older server: exactly what was shown before', () {
    final f = FacultyModel.fromJson(json());
    expect(f.subjects, isEmpty);
    expect(f.subjectLines, ['Medicine']);
    expect(FacultyModel.fromJson(json({'specialization': null})).subjectLines,
        isEmpty);
  });

  test('odd shapes are read or left out, never fatal', () {
    expect(
        facultySubjectNames({
          'subjects': ['Anatomy', 'anatomy ', '', null, 7]
        }),
        ['Anatomy']);
    expect(facultySubjectNames({'subjects': 'Anatomy'}), isEmpty);
    expect(facultySubjectNames({'subjects': null}), isEmpty);
    expect(
        facultySubjectNames({
          'subjects': ['64b000000000000000000001']
        }),
        isEmpty,
        reason: 'an id is not a name');
    expect(
        facultySubjectNames({
          'subject_id': {'_id': 'x', 'name': 'Surgery'}
        }),
        ['Surgery']);
  });

  test('the same subject is not shown twice', () {
    expect(facultySubjectLines('Anatomy', ['Anatomy']), ['Anatomy']);
    expect(facultySubjectLines('anatomy', ['Anatomy', 'Surgery']),
        ['Anatomy, Surgery']);
    expect(facultySubjectLines('', ['Surgery']), ['Surgery']);
  });

  test('workshop faculty too', () {
    final f = WorkshopFacultyModel.fromJson({
      'faculty_id': 'f1',
      'name': 'Dr A',
      'specialization': 'Medicine',
      'subjects': [
        {'name': 'Anatomy'},
        {'name': 'Surgery'}
      ],
    });
    expect(f.subjectLines, ['Medicine', 'Anatomy, Surgery']);
    expect(
        WorkshopFacultyModel.fromJson({'faculty_id': 'f', 'name': 'x'})
            .subjectLines,
        isEmpty);
  });
}
