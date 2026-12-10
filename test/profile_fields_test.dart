import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:pgme/core/models/profile_field_rules.dart';
import 'package:pgme/core/models/user_model.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/features/auth/screens/data_collection_screen.dart';
import 'package:pgme/features/settings/screens/edit_profile_screen.dart';

/// Student profile fields (Aviraj, 28 Nov 2026): the first sign-in form and
/// edit profile follow the server's rules (Settings > Student Profile Fields),
/// and fall back to the app's old behaviour (everything asked and required)
/// when the server has no rules.

/// `data` of GET /app-settings/profile-fields with the server's defaults.
Map<String, dynamic> serverRules({Map<String, String> override = const {}}) {
  final rules = {
    'name': 'required',
    'phone_number': 'required',
    'student_id': 'required',
    'email': 'required',
    'date_of_birth': 'required',
    'gender': 'required',
    'address': 'required',
    'ug_college': 'required',
    'pg_college': 'required',
    'affiliated_organisation': 'off',
    'current_designation': 'off',
    ...override,
  };
  const labels = {
    'name': 'Full Name',
    'phone_number': 'Phone Number',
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
  return {
    'version': 1,
    'updated_at': null,
    'fields': [
      for (final e in rules.entries) {'key': e.key, 'label': labels[e.key], 'rule': e.value},
    ],
  };
}

Widget _host(Widget screen) {
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => screen),
    GoRoute(path: '/:rest(.*)', builder: (_, s) => Scaffold(body: Text('route ${s.uri}'))),
  ]);
  return ChangeNotifierProvider<ThemeProvider>(
    create: (_) => ThemeProvider(),
    child: MaterialApp.router(routerConfig: router),
  );
}

Future<void> _pump(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(390, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_host(screen));
  await tester.pumpAndSettle();
}

Finder _label(String text) => find.text(text, findRichText: true);

UserModel _user() => UserModel.fromJson({
      'user_id': 'u1',
      'name': 'Riya Sharma',
      'phone_number': '9876543210',
      'email': 'riya@example.com',
      'student_id': 'PGME0042',
      'onboarding_completed': true,
      'date_of_birth': '1998-04-12T00:00:00.000Z',
      'gender': 'female',
      'address': '12 MG Road, Pune',
      'ug_college': 'BJ Medical College',
      'pg_college': 'KEM Hospital',
      'affiliated_organisation': 'City Hospital',
      'current_designation': 'Resident',
    });

void main() {
  group('ProfileFieldRules', () {
    test('reads the server defaults: UG college required, nothing about the organisation', () {
      final rules = ProfileFieldRules.fromJson(serverRules());
      expect(rules.fromServer, isTrue);
      expect(rules.askedKeys, ['date_of_birth', 'gender', 'address', 'ug_college', 'pg_college']);
      expect(rules.isRequired('ug_college'), isTrue);
      expect(rules.isAsked('affiliated_organisation'), isFalse);
      expect(rules.isAsked('current_designation'), isFalse);
      expect(rules.label('ug_college'), 'UG College');
    });

    test('falls back to the old behaviour: every detail asked and required', () {
      for (final rules in [
        ProfileFieldRules.fallback(),
        ProfileFieldRules.fromJson(const {}),
        ProfileFieldRules.fromJson(const {'fields': 'nope'}),
      ]) {
        expect(rules.fromServer, isFalse);
        expect(rules.askedKeys, ProfileFieldRules.configurableKeys);
        expect(ProfileFieldRules.configurableKeys.every(rules.isRequired), isTrue);
      }
    });

    test('an unknown rule for one field is read as required; optional and off are kept', () {
      final rules = ProfileFieldRules.fromJson(serverRules(override: {'gender': 'sometimes', 'pg_college': 'optional'}));
      expect(rules.ruleFor('gender'), ProfileFieldRule.required);
      expect(rules.ruleFor('pg_college'), ProfileFieldRule.optional);
      expect(rules.ruleFor('affiliated_organisation'), ProfileFieldRule.off);
    });

    test('names the empty required details in screen order, never the optional or hidden ones', () {
      final rules = ProfileFieldRules.fromJson(serverRules(override: {'pg_college': 'optional'}));
      expect(
        rules.missingRequired({'date_of_birth': '12/04/1998', 'gender': null, 'address': ' ', 'ug_college': '', 'pg_college': ''}),
        ['Gender', 'Address', 'UG College'],
      );
    });
  });

  group('first sign-in form', () {
    testWidgets('asks what the server asks, with the required markers', (tester) async {
      await _pump(tester, DataCollectionScreen(loadRules: () async => ProfileFieldRules.fromJson(serverRules())));
      for (final label in ['First Name *', 'Last Name *', 'E-mail *', 'Date of Birth *', 'Gender *', 'Address *', 'UG College *', 'PG College *']) {
        expect(_label(label), findsOneWidget, reason: label);
      }
      expect(find.textContaining('Organisation', findRichText: true), findsNothing);
      expect(find.textContaining('Designation', findRichText: true), findsNothing);
    });

    testWidgets('an optional detail says so', (tester) async {
      await _pump(tester, DataCollectionScreen(loadRules: () async => ProfileFieldRules.fromJson(serverRules(override: {'pg_college': 'optional', 'current_designation': 'optional'}))));
      expect(_label('PG College (optional)'), findsOneWidget);
      expect(_label('Current Designation (optional)'), findsOneWidget);
      expect(find.textContaining('Organisation', findRichText: true), findsNothing);
    });

    testWidgets('an old server (no rules): every detail, as before', (tester) async {
      await _pump(tester, DataCollectionScreen(loadRules: () async => ProfileFieldRules.fallback()));
      expect(_label('Affiliated Organisation *'), findsOneWidget);
      expect(_label('Current Designation *'), findsOneWidget);
      expect(_label('UG College *'), findsOneWidget);
    });

    testWidgets('a rules call that fails falls back too', (tester) async {
      await _pump(tester, DataCollectionScreen(loadRules: () async => throw Exception('offline')));
      expect(_label('Affiliated Organisation *'), findsOneWidget);
    });

    testWidgets('waits for the rules without showing fields that may disappear', (tester) async {
      final rules = Completer<ProfileFieldRules>();
      tester.view.physicalSize = const Size(390, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_host(DataCollectionScreen(loadRules: () => rules.future)));
      await tester.pump();
      expect(find.text('Complete your account'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.textContaining('UG College', findRichText: true), findsNothing);
      expect(find.text('Sign Up'), findsOneWidget); // the title only, no button yet
      rules.complete(ProfileFieldRules.fromJson(serverRules()));
      await tester.pumpAndSettle();
      expect(_label('UG College *'), findsOneWidget);
      expect(find.text('Sign Up'), findsNWidgets(2));
    });

    testWidgets('Sign Up names every missing required detail, not the hidden ones', (tester) async {
      await _pump(tester, DataCollectionScreen(loadRules: () async => ProfileFieldRules.fromJson(serverRules())));
      final button = find.widgetWithText(ElevatedButton, 'Sign Up');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(
        find.text('Please fill in: First Name, Last Name, E-mail, Date of Birth, Gender, Address, UG College, PG College'),
        findsOneWidget,
      );
    });
  });

  group('edit profile', () {
    testWidgets('phone, student ID and email are shown read-only; hidden details are not shown', (tester) async {
      await _pump(tester, EditProfileScreen(user: _user(), loadRules: () async => ProfileFieldRules.fromJson(serverRules())));
      expect(find.text('9876543210'), findsOneWidget);
      expect(find.text('PGME0042'), findsOneWidget);
      expect(find.text('riya@example.com'), findsOneWidget);
      expect(find.byIcon(Icons.lock_outline), findsNWidgets(3));
      expect(find.text('Your phone number, student ID and email cannot be changed.'), findsOneWidget);
      // None of the three is an input
      expect(find.widgetWithText(TextFormField, '9876543210'), findsNothing);
      expect(find.widgetWithText(TextFormField, 'riya@example.com'), findsNothing);
      // Everything else asked can be edited, with its marker
      for (final label in ['Full Name *', 'Date of Birth *', 'Gender *', 'Address *', 'UG College *', 'PG College *']) {
        expect(_label(label), findsOneWidget, reason: label);
      }
      expect(find.text('12/04/1998'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'BJ Medical College'), findsOneWidget);
      expect(find.textContaining('Organisation', findRichText: true), findsNothing);
      expect(find.widgetWithText(TextFormField, 'City Hospital'), findsNothing);
    });

    testWidgets('a required detail cannot be emptied', (tester) async {
      await _pump(tester, EditProfileScreen(user: _user(), loadRules: () async => ProfileFieldRules.fromJson(serverRules())));
      await tester.enterText(find.widgetWithText(TextFormField, 'BJ Medical College'), '');
      await tester.pump();
      final save = find.widgetWithText(ElevatedButton, 'Save Changes');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('UG College is required'), findsOneWidget);
    });

    testWidgets('an old server (no rules): organisation and designation still show', (tester) async {
      await _pump(tester, EditProfileScreen(user: _user(), loadRules: () async => ProfileFieldRules.fallback()));
      expect(find.widgetWithText(TextFormField, 'City Hospital'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Resident'), findsOneWidget);
    });
  });
}
