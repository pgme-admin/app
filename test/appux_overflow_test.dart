import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Transitive (through cached_network_image): the image cache's index.
import 'package:sqflite/sqflite.dart' as sqflite;

import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/providers/mini_player_provider.dart';
import 'package:pgme/features/auth/providers/auth_provider.dart';
import 'package:pgme/features/auth/screens/login_screen.dart';
import 'package:pgme/features/books/providers/book_provider.dart';
import 'package:pgme/features/courses/providers/download_provider.dart';
import 'package:pgme/features/courses/providers/enrolled_courses_provider.dart';
import 'package:pgme/features/onboarding/providers/onboarding_provider.dart';
import 'package:pgme/features/settings/screens/settings_screen.dart';
import 'package:pgme/features/auth/screens/data_collection_screen.dart';
import 'package:pgme/features/auth/screens/otp_verification_screen.dart';
import 'package:pgme/features/books/screens/book_requests_screen.dart';
import 'package:pgme/features/courses/screens/enrolled_courses_list_screen.dart';
import 'package:pgme/features/notes/screens/browse_physical_books_screen.dart';
import 'package:pgme/features/notes/screens/your_notes_screen.dart';
import 'package:pgme/features/onboarding/screens/onboarding_screen.dart';
import 'package:pgme/features/onboarding/screens/subject_selection_screen.dart';
import 'package:pgme/features/sessions/screens/series_sessions_screen.dart';
import 'package:pgme/features/settings/screens/about_screen.dart';
import 'package:pgme/features/settings/screens/careers_screen.dart';
import 'package:pgme/features/settings/screens/downloads_screen.dart';
import 'package:pgme/features/settings/screens/help_screen.dart';
import 'package:pgme/features/settings/screens/profile_screen.dart';
import 'package:pgme/features/home/providers/dashboard_provider.dart';
import 'package:pgme/features/home/screens/dashboard_screen.dart';
import 'package:pgme/features/home/screens/guest_dashboard_screen.dart';
import 'package:pgme/features/notifications/providers/notification_provider.dart';
import 'package:pgme/features/notifications/screens/notifications_screen.dart';
import 'package:pgme/features/sessions/screens/session_details_screen.dart';
import 'package:pgme/features/workshops/screens/workshop_details_screen.dart';
import 'package:pgme/features/workshops/screens/workshops_list_screen.dart';


/// Key screens at the narrowest phones (320 pt) with the system font at
/// 130 %, a common phone at 100 % and a tablet, filled with long fake data:
/// nothing may overflow (the yellow and black stripes). These are the
/// lib/main.dart screens, which both the Android and the iOS builds ship.
/// No network: a fake server answers.

const _long = 'Comprehensive Revision of Paediatric Cardiology and Neonatal Emergencies';
const _longName = 'Dr Venkataraghavan Subramaniam Iyer';

String _iso(Duration fromNow) => DateTime.now().toUtc().add(fromNow).toIso8601String();

Map<String, dynamic> _workshop(String id) => {
      'workshop_id': id,
      'title': '$_long $id',
      'description': 'A long description. ' * 30,
      'subject_name': 'Obstetrics and Gynaecology',
      'faculty_names': [_longName, 'Dr B'],
      'faculty_photo_urls': <String>[],
      'start_date': _iso(const Duration(days: 3)),
      'end_date': _iso(const Duration(days: 5)),
      'day_count': 3,
      'total_duration_minutes': 540,
      'price': 1234567,
      'compare_at_price': 2345678,
      'is_free': false,
      'status': 'scheduled',
      'days': [
        for (var d = 1; d <= 3; d++)
          {
            'day_number': d,
            'session_id': 's$d',
            'title': '$_long day $d',
            'scheduled_start_time': _iso(Duration(days: 2 + d)),
            'scheduled_end_time': _iso(Duration(days: 2 + d, hours: 3)),
            'duration_minutes': 180,
            'status': 'scheduled',
          }
      ],
      'faculty': [
        {'faculty_id': 'f1', 'name': _longName, 'specialization': 'Paediatric Cardiothoracic Surgery'}
      ],
    };

Map<String, dynamic> _session(String id) => {
      'session_id': id,
      'title': '$_long $id',
      'description': 'A long description. ' * 30,
      'scheduled_start_time': _iso(const Duration(days: 1, hours: 2)),
      'scheduled_end_time': _iso(const Duration(days: 1, hours: 4)),
      'duration_minutes': 120,
      'platform': 'zoom',
      'status': 'scheduled',
      'price': 1234567,
      'is_free': false,
      'subject_id': 'sub1',
      'subject_name': 'Obstetrics and Gynaecology',
      'faculty_name': _longName,
      'faculty_specialization': 'Paediatric Cardiothoracic Surgery',
    };

/// Answers every request the screens make with plausible data.
class FakeServer implements HttpClientAdapter {
  final requests = <String>[];

  Object _dataFor(String path) {
    if (RegExp(r'/workshops/[^/]+/capacity').hasMatch(path)) {
      return {
        'capacity': {
          'effective_capacity': 100,
          'is_unlimited': false,
          'confirmed_enrollments': 97,
          'available_seats': 3,
        }
      };
    }
    if (RegExp(r'/workshops/[^/]+$').hasMatch(path)) return {'workshop': _workshop('w1')};
    if (path.endsWith('/workshops')) return {'workshops': [_workshop('w1'), _workshop('w2')]};
    if (path.contains('/users/notifications')) {
      return {
        'notifications': [
          for (var i = 0; i < 8; i++)
            {
              'notification_id': 'n$i',
              'title': '$_long reminder $i',
              'message': 'Your class starts soon. ' * 6,
              'notification_type': i.isEven ? 'push' : 'email',
              'sent_at': _iso(Duration(days: -i * 3)),
              'read_at': i > 3 ? _iso(Duration.zero) : null,
            }
        ],
        'unread_count': 4,
        'total': 8,
      };
    }
    if (path.endsWith('/subjects')) {
      return {
        'subjects': [
          for (var i = 0; i < 6; i++)
            {
              '_id': 'id$i',
              'subject_id': 'sub$i',
              'name': i.isEven ? 'Obstetrics, Gynaecology and Reproductive Medicine' : 'ENT',
              'description': 'A long description. ' * 5,
              'display_order': i,
              'is_active': true,
            }
        ]
      };
    }
    if (path.contains('subject-selections')) {
      return {
        'selections': [
          {
            'selection_id': 'sel1',
            'subject_id': 'sub1',
            'subject_name': 'Obstetrics, Gynaecology and Reproductive Medicine',
            'is_primary': true,
            'selected_at': _iso(Duration.zero),
          }
        ]
      };
    }
    if (path.endsWith('/faculty')) {
      return {
        'faculty': [
          for (var i = 0; i < 4; i++)
            {
              'faculty_id': 'f$i',
              'name': '$_longName $i',
              'specialization': 'Paediatric Cardiothoracic Surgery',
              'subjects': ['Obstetrics and Gynaecology'],
            }
        ]
      };
    }
    if (path.contains('package-types')) {
      return {
        'packageTypes': [
          {'type_id': 't1', 'name': 'Theory', 'description': 'A long description of theory. ' * 6},
          {'type_id': 't2', 'name': 'Practical', 'description': 'A long description of practicals. ' * 6},
        ]
      };
    }
    if (path.contains('/packages')) return {'packages': <dynamic>[]};
    if (path.contains('/banners')) {
      return {
        'banners': [
          for (var i = 0; i < 2; i++)
            {
              '_id': 'b$i',
              'title': '$_long banner $i',
              'description': 'A long banner description. ' * 4,
              'imageUrl': 'https://example.invalid/banner$i.png',
              'linkType': 'none',
            }
        ]
      };
    }
    if (path.contains('home-sections')) {
      // One section per card type the home screen can draw.
      const types = [
        'info_card',
        'featured_card',
        'horizontal_card',
        'overlay_card',
        'promo_banner',
        'compact_card',
        'list_item',
        'banner',
      ];
      return {
        'sections': [
          for (var i = 0; i < types.length; i++)
            {
              '_id': 'sec$i',
              'title': '$_long section $i',
              'subtitle': 'A long subtitle for the section. ' * 3,
              'displayOrder': i,
              'items': [
                for (var j = 0; j < 3; j++)
                  {
                    '_id': 'it$i$j',
                    'cardType': types[i],
                    'title': '$_long item $j',
                    'subtitle': 'Subtitle with several words $j ' * 2,
                    'description': 'A description long enough to wrap. ' * 4,
                    'imageUrl': 'https://example.invalid/item$j.png',
                    'tagLabel': 'Limited time offer',
                    'buttonText': 'Explore the full programme',
                    'secondaryButtonText': 'Learn more about it',
                    'linkType': 'none',
                    'metadata': [
                      {'label': 'Duration', 'value': '12 weeks of lectures'},
                      {'label': 'Faculty', 'value': _longName},
                    ],
                    'displayOrder': j,
                  }
              ],
            }
        ]
      };
    }
    if (path.contains('/users/activity') || path.contains('purchases')) {
      return {'purchases': <dynamic>[]};
    }
    if (RegExp(r'/live-sessions/[^/]+$').hasMatch(path)) return {'session': _session('s1')};
    if (path.contains('live-sessions')) return {'sessions': [_session('s2'), _session('s3')]};
    return <String, dynamic>{};
  }

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) async {
    requests.add(options.path);
    return ResponseBody.fromString(
      jsonEncode({'success': true, 'data': _dataFor(options.path)}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// The app does not bundle Poppins or Inter, so phones draw them with the
/// system font (Roboto on Android, SF on iOS). Tests would otherwise use the
/// square "FlutterTest" glyphs, far wider than any real font. Load Roboto
/// from the Flutter SDK under every family the screens ask for; without the
/// SDK fonts the stricter default stays.
Future<void> _loadRealisticFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/Users/sachinkumar/development/flutter';
  final dir = Directory('$root/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  for (final family in const [
    'Roboto',
    'Poppins',
    'Inter',
    'SF Pro Display',
    'Sora',
    'PlusJakartaSans',
  ]) {
    final loader = FontLoader(family);
    for (final face in const ['Regular', 'Medium', 'Bold']) {
      final file = File('${dir.path}/Roboto-$face.ttf');
      if (file.existsSync()) {
        loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      }
    }
    await loader.load();
  }
}

/// What the framework reported in this test, with the widget's source line.
final _reports = <String>[];

/// Fails with the overflowing widget's source line when the screen threw.
void _expectClean(WidgetTester tester) {
  final error = tester.takeException();
  if (error == null) return;
  final where = _reports
      .expand((r) => r.split('\n'))
      .where((l) => l.contains('file:///') && l.contains('/lib/'))
      .map((l) => l.trim())
      .toSet()
      .join('\n');
  _reports.clear();
  fail('screen threw: $error\n$where');
}

void main() {
  setUpAll(_loadRealisticFonts);

  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async => call.method == 'readAll' ? <String, String>{} : null);
    SharedPreferences.setMockInitialValues({});
    // Network images: the image cache keeps its files in a temp folder and
    // its index in sqflite. Neither plugin exists in widget tests, so answer
    // their channels with an empty cache; the download then fails and the
    // cards show their placeholder, at the same size as the picture.
    final tmp = Directory.systemTemp.createTempSync('appux_').path;
    addTearDown(() {
      try {
        Directory(tmp).deleteSync(recursive: true);
      } catch (_) {}
    });
    sqflite.databaseFactory = sqflite.databaseFactorySqflitePlugin;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (call) async => tmp);
    messenger.setMockMethodCallHandler(const MethodChannel('com.tekartik.sqflite'), (call) async {
      switch (call.method) {
        case 'getDatabasesPath':
          return tmp;
        case 'openDatabase':
          return 1;
        case 'query':
          return {'columns': <String>[], 'rows': <List<Object?>>[]};
        case 'insert':
          return 1;
        case 'update':
        case 'delete':
          return 0;
        case 'batch':
          return <Object?>[];
        default:
          return null;
      }
    });
    final server = FakeServer();
    ApiService().dio.httpClientAdapter = server;
  });

  Future<void> pumpScreen(
    WidgetTester tester,
    Widget screen, {
    required double width,
    required double textScale,
    List<ChangeNotifierProvider> extra = const [],
  }) async {
    tester.view.physicalSize = Size(width, width >= 600 ? 1180 : 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);


    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => screen),
      GoRoute(path: '/:rest(.*)', builder: (_, s) => Scaffold(body: Text('route ${s.uri}'))),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ...extra,
      ],
      child: MaterialApp.router(
        theme: AppTheme.lightTheme,
        routerConfig: router,
      ),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  // Every provider main.dart puts above its screens (main.dart is what both
  // the Android and the iOS builds run). The dashboard one loads against the
  // fake server.
  List<ChangeNotifierProvider> android() {
    final dash = DashboardProvider()..loadDashboard();
    return [
      ChangeNotifierProvider<AuthProvider>(create: (_) => AuthProvider()),
      ChangeNotifierProvider<OnboardingProvider>(create: (_) => OnboardingProvider()),
      ChangeNotifierProvider<DashboardProvider>.value(value: dash),
      ChangeNotifierProvider<BookProvider>(create: (_) => BookProvider()),
      ChangeNotifierProvider<NotificationProvider>(create: (_) => NotificationProvider()),
      ChangeNotifierProvider<EnrolledCoursesProvider>(create: (_) => EnrolledCoursesProvider()),
      ChangeNotifierProvider<DownloadProvider>(create: (_) => DownloadProvider()),
      ChangeNotifierProvider<MiniPlayerProvider>(create: (_) => MiniPlayerProvider()),
    ];
  }

  // name: (screen, providers, a text that proves the data or screen arrived)
  final cases = <String, (Widget Function(), List<ChangeNotifierProvider> Function(), String)>{
    'workshops list': (() => const WorkshopsListScreen(), android, 'Comprehensive Revision'),
    'workshop details': (() => const WorkshopDetailsScreen(workshopId: 'w1'), android, 'Comprehensive Revision'),
    'session details': (() => const SessionDetailsScreen(sessionId: 's1'), android, 'Comprehensive Revision'),
    'notifications': (() => const NotificationsScreen(), android, 'reminder 0'),
    'home, guest': (() => const GuestDashboardScreen(), android, 'Hello'),
    'home, subscribed': (() => const DashboardScreen(), android, 'Hello'),
    'sign in': (() => const LoginScreen(), android, 'Login'),
    'settings': (() => const SettingsScreen(), android, 'Settings'),
    'otp': (() => const OTPVerificationScreen(), android, 'OTP'),
    'your details': (() => const DataCollectionScreen(), android, 'Complete your account'),
    'onboarding': (() => const OnboardingScreen(), android, ''),
    'subject choice': (() => const SubjectSelectionScreen(), android, ''),
    'profile': (() => const ProfileScreen(), android, ''),
    'downloads': (() => const DownloadsScreen(), android, ''),
    'help': (() => const HelpScreen(), android, ''),
    'about': (() => const AboutScreen(), android, ''),
    'careers': (() => const CareersScreen(), android, ''),
    'your notes': (() => const YourNotesScreen(), android, ''),
    'my courses': (() => const EnrolledCoursesListScreen(), android, ''),
    'series sessions': (() => const SeriesSessionsScreen(seriesId: 'x', seriesName: _long), android, 'Comprehensive Revision'),
    'physical books': (() => const BrowsePhysicalBooksScreen(), android, ''),
    'book orders': (() => const BookRequestsScreen(), android, ''),
  };

  // Narrow phones at 130 % text, a common phone at 100 %, and a tablet.
  const sizes = [(320.0, 1.3), (360.0, 1.3), (390.0, 1.0), (820.0, 1.0)];

  for (final entry in cases.entries) {
    for (final (width, scale) in sizes) {
      testWidgets('${entry.key} fits $width pt at font scale $scale', (tester) async {
        final (build, providers, shows) = entry.value;
        _reports.clear();
        final original = FlutterError.onError;
        FlutterError.onError = (details) {
          _reports.add(details.toString());
          original?.call(details);
        };
        addTearDown(() => FlutterError.onError = original);
        // Data loads against the fake server set up in pumpScreen.
        await pumpScreen(tester, build(), width: width, textScale: scale, extra: providers());
        _expectClean(tester);
        // The data really arrived (not a placeholder or an error).
        expect(find.textContaining(shows), findsWidgets);
        // Scroll through the whole screen: overflow below the fold counts too.
        final scrollables = find.byType(Scrollable);
        if (scrollables.evaluate().isNotEmpty) {
          for (var i = 0; i < 6; i++) {
            await tester.drag(scrollables.first, const Offset(0, -500), warnIfMissed: false);
            await tester.pump(const Duration(milliseconds: 100));
          }
        }
        _expectClean(tester);
        await tester.pumpWidget(const SizedBox());
        // Let one-shot timers (the image cache's housekeeping) run out.
        await tester.pump(const Duration(seconds: 30));
      });
    }
  }
}
