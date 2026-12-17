import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:pgme/core/routes/app_page.dart';
import 'package:pgme/core/routes/deep_links.dart';
import 'package:pgme/features/auth/providers/auth_provider.dart';
import 'package:pgme/core/widgets/shell_back_handler.dart';
import 'package:pgme/core/widgets/in_app_notification.dart';
import 'package:pgme/features/splash/screens/splash_screen.dart';
import 'package:pgme/features/onboarding/screens/onboarding_screen.dart';
import 'package:pgme/features/onboarding/screens/subject_selection_screen.dart';
import 'package:pgme/features/onboarding/screens/congratulations_screen.dart' as onboarding;
import 'package:pgme/features/auth/screens/login_screen.dart';
import 'package:pgme/features/auth/screens/otp_verification_screen.dart';
import 'package:pgme/features/auth/screens/data_collection_screen.dart';
import 'package:pgme/features/auth/screens/multiple_logins_screen.dart';
import 'package:pgme/features/auth/screens/device_limit_screen.dart';
import 'package:pgme/features/home/screens/main_screen.dart';
import 'package:pgme/features/courses/screens/course_detail_screen.dart';
import 'package:pgme/features/courses/screens/lecture_video_screen.dart';
import 'package:pgme/features/courses/screens/video_player_screen.dart';
import 'package:pgme/features/courses/screens/trailer_video_player_screen.dart';
import 'package:pgme/features/notes/screens/notes_list_screen.dart';
import 'package:pgme/features/notes/screens/available_notes_screen.dart';
import 'package:pgme/features/notes/screens/your_notes_screen.dart';
import 'package:pgme/features/settings/screens/settings_screen.dart';
import 'package:pgme/features/settings/screens/profile_screen.dart';
import 'package:pgme/features/settings/screens/edit_profile_screen.dart';
import 'package:pgme/features/settings/screens/manage_plans_screen.dart';
import 'package:pgme/features/purchase/screens/package_access_screen.dart';
import 'package:pgme/features/purchase/screens/success_screen.dart';
import 'package:pgme/features/purchase/screens/all_packages_screen.dart';
import 'package:pgme/features/sessions/screens/session_details_screen.dart';
import 'package:pgme/features/sessions/screens/series_sessions_screen.dart';
import 'package:pgme/features/workshops/screens/workshops_list_screen.dart';
import 'package:pgme/features/workshops/screens/workshop_details_screen.dart';
import 'package:pgme/features/notes/screens/browse_physical_books_screen.dart';
import 'package:pgme/features/notes/screens/ebook_list_screen.dart';
import 'package:pgme/features/books/screens/book_cart_screen.dart';
import 'package:pgme/features/books/screens/book_confirm_screen.dart';
import 'package:pgme/features/books/screens/book_request_confirmation_screen.dart';
import 'package:pgme/features/books/screens/book_requests_screen.dart';
import 'package:pgme/features/courses/screens/practical_series_screen.dart';
import 'package:pgme/features/courses/screens/revision_series_screen.dart';
import 'package:pgme/features/courses/screens/enrolled_course_detail_screen.dart';
import 'package:pgme/features/notifications/screens/notifications_screen.dart';
import 'package:pgme/features/notifications/screens/notification_detail_screen.dart';
import 'package:pgme/core/models/notification_model.dart';
import 'package:pgme/features/settings/screens/help_screen.dart';
import 'package:pgme/features/settings/screens/about_screen.dart';
import 'package:pgme/features/settings/screens/my_records_screen.dart';
import 'package:pgme/features/settings/screens/careers_screen.dart';
import 'package:pgme/features/settings/screens/terms_and_conditions_screen.dart';
import 'package:pgme/features/settings/screens/privacy_policy_screen.dart';
import 'package:pgme/features/settings/screens/refund_policy_screen.dart';
import 'package:pgme/features/settings/screens/downloads_screen.dart';
import 'package:pgme/core/utils/pdf_engine_policy.dart';
import 'package:pgme/core/services/reader_files_service.dart';
import 'package:pgme/features/notes/screens/ebook_sample_screen.dart';
import 'package:pgme/features/notes/screens/epub_viewer_screen.dart';
import 'package:pgme/features/notes/widgets/versioned_reader.dart';
import 'package:pgme/features/auth/screens/map_address_picker_screen.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/providers/mini_player_provider.dart';
import 'package:pgme/core/widgets/mini_player_widget.dart';
import 'package:pgme/core/widgets/app_scaffold.dart';
import 'package:pgme/core/services/push_notification_service.dart';

class AppRouter {
  static int _getNavIndex(String location) {
    if (location.startsWith('/revision-series')) return 1;
    if (location.startsWith('/practical-series')) return 2;
    if (location.startsWith('/available-notes')) return 1;
    if (location.startsWith('/your-notes') ||
        location.startsWith('/notes')) return 3;
    // The eBook Store opens from the Notes tab (it showed Home lit up)
    if (location.startsWith('/ebook-store')) return 3;

    // Series sessions are always practical
    if (location.startsWith('/series-sessions')) return 2;

    // Child routes (series-detail, lecture) use packageType to determine tab
    final uri = Uri.parse(location);
    final packageType = uri.queryParameters['packageType'];
    if (packageType == 'Practical') return 2;
    if (packageType == 'Theory') return 1;

    return 0;
  }

  /// The location on screen, '' before the first one.
  static String _currentLocation() {
    try {
      final current = router.routerDelegate.currentConfiguration;
      return current.isEmpty ? '' : current.uri.toString();
    } catch (_) {
      return '';
    }
  }

  /// A web-store link given to the app (universal link / App Link, cold or
  /// warm start): see deep_links.dart.
  static String _openWebLink(BuildContext context, DeepLinkTarget target) {
    DeepLinkSession? session;
    try {
      final auth = Provider.of<AuthProvider>(context, listen: false);
      session = DeepLinkSession(
        signedIn: auth.isAuthenticated,
        onboarded: auth.onboardingCompleted,
        otherDeviceCheckPending: auth.hasMultipleSessions,
      );
    } catch (_) {
      // Providers not mounted yet: treated as still starting.
    }
    final decision = decideDeepLink(target, _currentLocation(), session);
    final hold = decision.hold;
    if (hold != null) DeepLinkPending.hold(hold);
    final web = decision.openInBrowser;
    if (web != null) {
      Timer.run(() => unawaited(
          launchUrl(web, mode: LaunchMode.externalApplication)
              .catchError((_) => false)));
    }
    debugPrint('Web link: $target -> ${decision.redirect}'
        '${hold != null ? ' (then $hold)' : ''}');
    return decision.redirect;
  }

  /// Opens a held web link on top of Home, so Back returns Home.
  static void _openHeldLink() {
    final location = DeepLinkPending.take();
    if (location == null) return;
    Timer.run(() {
      try {
        router.push(location);
      } catch (e) {
        debugPrint('Web link not opened: $e');
      }
    });
  }

  /// The tab shell's navigator. ShellBackHandler asks the page on it before
  /// sending Back Home (a step back inside the page, unsaved changes).
  static final GlobalKey<NavigatorState> shellNavigatorKey =
      GlobalKey<NavigatorState>(debugLabel: 'shell');

  /// Every route's page: see [AppPage] for the transitions, the iOS swipe
  /// back and [AloneBack].
  static Page<Object?> _page(
    GoRouterState state,
    Widget child, {
    AppTransition transition = AppTransition.slide,
    bool iosSwipeBack = true,
    AloneBack aloneBack = AloneBack.none,
  }) =>
      AppPage<Object?>(
        key: state.pageKey,
        child: child,
        transition: transition,
        iosSwipeBack: iosSwipeBack,
        aloneBack: aloneBack,
      );

  /// Opens a notification's screen on top of Home, so Back and the iOS swipe
  /// return Home (it used to replace Home, leaving nothing to go back to).
  static void _openOnHome(String location) {
    Timer.run(() {
      try {
        router.push(location);
      } catch (e) {
        debugPrint('Notification link not opened: $e');
      }
    });
  }

  static final GoRouter router = GoRouter(
    navigatorKey: navigatorKey,
    initialLocation: '/',
    debugLogDiagnostics: true,
    redirect: (context, state) {
      // A web-store link (https): mapped to the app screen it stands for.
      final webLink = DeepLinks.resolve(state.uri);
      if (webLink != null) return _openWebLink(context, webLink);

      // Close the mini player on routes where it shouldn't be visible
      try {
        final miniPlayer = Provider.of<MiniPlayerProvider>(context, listen: false);
        miniPlayer.closeIfRouteRestricted(state.uri.path);
      } catch (_) {
        // Provider not yet available (e.g. splash before providers mount)
      }

      // Consume pending push notification deep link when arriving at /home:
      // Home stays, and the notification's screen opens on top of it.
      if (state.uri.path == '/home') {
        final pendingUrl = PushNotificationService().consumePendingNavigation();
        if (pendingUrl != null &&
            pendingUrl.isNotEmpty &&
            !pendingUrl.startsWith('http://') &&
            !pendingUrl.startsWith('https://') &&
            Uri.tryParse(pendingUrl)?.path != '/home') {
          debugPrint('Push link: /home, then $pendingUrl on top');
          _openOnHome(pendingUrl);
        } else {
          // A web link tapped while the app was starting or signed out.
          _openHeldLink();
        }
      }

      return null;
    },
    routes: [
      // Splash Screen
      GoRoute(
        path: '/',
        name: 'splash',
        pageBuilder: (context, state) => _page(state, const SplashScreen(),
            transition: AppTransition.fade),
      ),

      // Onboarding
      GoRoute(
        path: '/onboarding',
        name: 'onboarding',
        pageBuilder: (context, state) => _page(state, const OnboardingScreen(),
            transition: AppTransition.fade),
      ),

      // Auth Flow. The sign-in roots are reached with go(), so nothing is
      // under them and there is no swipe back; Android Back leaves the app
      // there, as before.
      GoRoute(
        path: '/login',
        name: 'login',
        pageBuilder: (context, state) => _page(state, const LoginScreen(),
            iosSwipeBack: false),
      ),

      // Pushed over the phone number screen: Back and the swipe return to it.
      GoRoute(
        path: '/otp-verification',
        name: 'otp-verification',
        pageBuilder: (context, state) => _page(state, const OTPVerificationScreen()),
      ),

      // Sign-up form, reached with go() after the OTP: its own PopScope
      // sends Back to the phone number screen (asking first when something
      // was typed), the same as its on-screen back.
      GoRoute(
        path: '/data-collection',
        name: 'data-collection',
        pageBuilder: (context, state) => _page(state, const DataCollectionScreen(),
            iosSwipeBack: false, aloneBack: AloneBack.goRoot),
      ),

      // Onboarding step (reached with go(), nothing under it) or "change
      // subject" from Settings (pushed: Back and the swipe return there).
      GoRoute(
        path: '/subject-selection',
        name: 'subject-selection',
        pageBuilder: (context, state) => _page(state, const SubjectSelectionScreen()),
      ),

      GoRoute(
        path: '/onboarding-complete',
        name: 'onboarding-complete',
        pageBuilder: (context, state) => _page(state, const onboarding.CongratulationsScreen(),
            transition: AppTransition.fade),
      ),

      // Reached with go(), nothing under it. Its PopScope sends Back to sign
      // in; AloneBack makes sure Android's Back reaches that PopScope (it
      // used to close the app instead).
      GoRoute(
        path: '/device-limit',
        name: 'device-limit',
        pageBuilder: (context, state) => _page(state, const DeviceLimitScreen(),
            transition: AppTransition.fade, aloneBack: AloneBack.goRoot),
      ),

      GoRoute(
        path: '/multiple-logins',
        name: 'multiple-logins',
        pageBuilder: (context, state) => _page(state, const MultipleLoginsScreen(),
            iosSwipeBack: false),
      ),

      // Package Access Flow (outside shell - no nav bar)
      GoRoute(
        path: '/package-access',
        name: 'package-access',
        pageBuilder: (context, state) {
          final packageId = state.uri.queryParameters['packageId'];
          final packageType = state.uri.queryParameters['packageType'];
          final tier = int.tryParse(state.uri.queryParameters['tier'] ?? '');
          return _page(
            state,
            PackageAccessScreen(
              packageId: packageId,
              packageType: packageType,
              initialTierIndex: tier,
            ),
            transition: AppTransition.slideUp,
            aloneBack: AloneBack.goRoot,
          );
        },
      ),

      // After a purchase (reached with go(), nothing under it): Back goes Home.
      GoRoute(
        path: '/success',
        name: 'success',
        pageBuilder: (context, state) => _page(state, const SuccessScreen(),
            transition: AppTransition.fade, aloneBack: AloneBack.goRoot),
      ),

      GoRoute(
        path: '/all-packages',
        name: 'all-packages',
        pageBuilder: (context, state) => _page(state, const AllPackagesScreen(),
            aloneBack: AloneBack.goRoot),
      ),

      // Notifications
      GoRoute(
        path: '/notifications',
        name: 'notifications',
        pageBuilder: (context, state) => _page(state, const NotificationsScreen(),
            aloneBack: AloneBack.goRoot),
      ),

      // Notification Detail
      GoRoute(
        path: '/notification-detail',
        name: 'notification-detail',
        pageBuilder: (context, state) {
          final notification = state.extra as NotificationModel;
          return _page(state, NotificationDetailScreen(notification: notification),
              aloneBack: AloneBack.goRoot);
        },
      ),

      // Help & Support
      GoRoute(
        path: '/help',
        name: 'help',
        pageBuilder: (context, state) => _page(state, const HelpScreen(),
            aloneBack: AloneBack.goRoot),
      ),

      // About
      GoRoute(
        path: '/about',
        name: 'about',
        pageBuilder: (context, state) => _page(state, const AboutScreen(),
            aloneBack: AloneBack.goRoot),
      ),

      // Terms and Conditions
      GoRoute(
        path: '/terms-and-conditions',
        name: 'terms-and-conditions',
        pageBuilder: (context, state) => _page(state, const TermsAndConditionsScreen(),
            aloneBack: AloneBack.goRoot),
      ),

      // Privacy Policy
      GoRoute(
        path: '/privacy-policy',
        name: 'privacy-policy',
        pageBuilder: (context, state) => _page(state, const PrivacyPolicyScreen(),
            aloneBack: AloneBack.goRoot),
      ),

      // Refund Policy
      GoRoute(
        path: '/refund-policy',
        name: 'refund-policy',
        pageBuilder: (context, state) => _page(state, const RefundPolicyScreen(),
            aloneBack: AloneBack.goRoot),
      ),

      GoRoute(
        path: '/manage-plans',
        name: 'manage-plans',
        pageBuilder: (context, state) => _page(state, const ManagePlansScreen(),
            aloneBack: AloneBack.goRoot),
      ),

      // Video Player (fullscreen - no nav bar). Slides up, so no swipe back:
      // its PopScope leaves full screen, study mode and the split view first.
      GoRoute(
        path: '/video/:id',
        name: 'video-player',
        pageBuilder: (context, state) {
          final videoId = state.pathParameters['id']!;
          final resumeStr = state.uri.queryParameters['resume'];
          final resumeFrom = resumeStr != null ? int.tryParse(resumeStr) : null;
          return _page(
            state,
            VideoPlayerScreen(videoId: videoId, resumeFromSeconds: resumeFrom),
            transition: AppTransition.slideUp,
            aloneBack: AloneBack.goRoot,
          );
        },
      ),

      // Trailer Video Player (for package type trailers). Closed with its X.
      GoRoute(
        path: '/trailer-video',
        name: 'trailer-video',
        pageBuilder: (context, state) {
          final extra = state.extra as Map<String, dynamic>;
          final videoUrl = extra['videoUrl'] as String;
          final videoTitle = extra['videoTitle'] as String;
          return _page(
            state,
            TrailerVideoPlayerScreen(
              videoUrl: videoUrl,
              videoTitle: videoTitle,
            ),
            transition: AppTransition.slideUp,
            aloneBack: AloneBack.goRoot,
          );
        },
      ),

      // Book Confirm (outside shell - no nav bar). The checkout form before
      // payment: no swipe back, so a stray edge swipe cannot drop it, and its
      // PopScope holds Back while the order is being started.
      GoRoute(
        path: '/book-confirm',
        name: 'book-confirm',
        pageBuilder: (context, state) => _page(state, const BookConfirmScreen(),
            iosSwipeBack: false, aloneBack: AloneBack.goRoot),
      ),

      // Book Request Confirmation (outside shell - no nav bar). Reached with
      // go() after paying, so nothing is under it: Back goes Home.
      GoRoute(
        path: '/book-request-confirmation/:requestId',
        name: 'book-request-confirmation',
        pageBuilder: (context, state) {
          final requestId = state.pathParameters['requestId']!;
          return _page(state, BookRequestConfirmationScreen(requestId: requestId),
              aloneBack: AloneBack.goRoot);
        },
      ),

      // Shell Route - routes with persistent nav bar. Back with nothing to
      // pop is ShellBackHandler's job (a tab goes Home), so these pages use
      // AloneBack.none.
      ShellRoute(
        navigatorKey: shellNavigatorKey,
        builder: (context, state, child) {
          final location = state.uri.toString();
          final path = state.uri.path;

          // Hide nav bar on profile, edit-profile, map-address-picker, and pdf-viewer screens
          if (path.startsWith('/profile') ||
              path.startsWith('/edit-profile') ||
              path.startsWith('/map-address-picker') ||
              path.startsWith('/pdf-viewer') ||
              path.startsWith('/epub-viewer') ||
              path.startsWith('/ebook-sample') ||
              path.startsWith('/downloads')) {
            final bottomPad = MediaQuery.of(context).padding.bottom;
            return ShellBackHandler(
              isHome: false,
              shellNavigatorKey: shellNavigatorKey,
              child: Stack(
                children: [
                  child,
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: bottomPad + 16,
                    child: const MiniPlayerWidget(),
                  ),
                ],
              ),
            );
          }

          final navIndex = _getNavIndex(location);
          final isSubscribed = state.uri.queryParameters['subscribed'] == 'true';
          return ShellBackHandler(
            // Not navIndex == 0: course pages and others also map to tab 0.
            isHome: path == '/home',
            shellNavigatorKey: shellNavigatorKey,
            child: AppScaffold(
              currentIndex: navIndex,
              isSubscribed: isSubscribed,
              child: child,
            ),
          );
        },
        routes: [
          // Main App
          GoRoute(
            path: '/home',
            name: 'home',
            pageBuilder: (context, state) {
              final isSubscribed = state.uri.queryParameters['subscribed'] == 'true';
              return _page(state, MainScreen(isSubscribed: isSubscribed),
                  transition: AppTransition.fade);
            },
          ),

          // Course Details
          GoRoute(
            path: '/course/:id',
            name: 'course-detail',
            pageBuilder: (context, state) {
              final seriesId = state.pathParameters['id']!;
              return _page(state, CourseDetailScreen(seriesId: seriesId));
            },
          ),

          // Series Detail (for unpurchased users - shows demo video and sample PDF/live session options)
          GoRoute(
            path: '/series-detail/:id',
            name: 'series-detail',
            pageBuilder: (context, state) {
              final seriesId = state.pathParameters['id']!;
              final isSubscribed = state.uri.queryParameters['subscribed'] == 'true';
              final packageType = state.uri.queryParameters['packageType'] ?? 'Theory';
              final packageId = state.uri.queryParameters['packageId'];
              return _page(
                state,
                EnrolledCourseDetailScreen(
                  seriesId: seriesId,
                  isSubscribed: isSubscribed,
                  packageType: packageType,
                  packageId: packageId,
                ),
              );
            },
          ),

          // Lecture Video Screen
          GoRoute(
            path: '/lecture/:id',
            name: 'lecture-video',
            pageBuilder: (context, state) {
              final courseId = state.pathParameters['id']!;
              final isSubscribed = state.uri.queryParameters['subscribed'] == 'true';
              final packageType = state.uri.queryParameters['packageType'] ?? 'Theory';
              final packageId = state.uri.queryParameters['packageId'];
              return _page(state,
                  LectureVideoScreen(courseId: courseId, isSubscribed: isSubscribed, packageType: packageType, packageId: packageId));
            },
          ),

          // Notes
          GoRoute(
            path: '/notes',
            name: 'notes',
            pageBuilder: (context, state) {
              final isSubscribed = state.uri.queryParameters['subscribed'] == 'true';
              return _page(state, NotesListScreen(isSubscribed: isSubscribed));
            },
          ),

          // Available Notes
          GoRoute(
            path: '/available-notes',
            name: 'available-notes',
            pageBuilder: (context, state) {
              final seriesId = state.uri.queryParameters['seriesId'] ?? '';
              final isSubscribed = state.uri.queryParameters['subscribed'] == 'true';
              final packageId = state.uri.queryParameters['packageId'];
              return _page(state,
                  AvailableNotesScreen(seriesId: seriesId, isSubscribed: isSubscribed, packageId: packageId));
            },
          ),

          // PDF Viewer. No iOS swipe back in the readers: sideways swipes
          // turn and pan pages and drag text selections, and the 20 pt edge
          // strip would take the "previous page" flick for a back swipe.
          // The on-screen back is always there.
          GoRoute(
            path: '/pdf-viewer',
            name: 'pdf-viewer',
            pageBuilder: (context, state) {
              final documentId = state.uri.queryParameters['documentId'];
              final pdfUrl = state.uri.queryParameters['pdfUrl'];
              final title = state.uri.queryParameters['title'] ?? 'PDF Viewer';
              // 'ebook' makes Retry fetch a fresh signed link from the ebook
              // endpoint (the one in pdfUrl expires).
              final source = state.uri.queryParameters['source'];
              return _page(
                state,
                documentId == null
                    ? PdfEnginePolicy.buildReader(pdfUrl: pdfUrl, title: title)
                    : VersionedReader(item: ReaderItem(
                        id: documentId, title: title, format: 'pdf',
                        isEbook: source == 'ebook',
                      )),
                iosSwipeBack: false,
              );
            },
          ),

          // EPUB Viewer (no iOS swipe back: see the PDF viewer)
          GoRoute(
            path: '/epub-viewer',
            name: 'epub-viewer',
            pageBuilder: (context, state) {
              final documentId = state.uri.queryParameters['documentId'];
              final epubUrl = state.uri.queryParameters['epubUrl'];
              final source = state.uri.queryParameters['source'];
              final title = state.uri.queryParameters['title'] ?? 'Reader';
              return _page(
                state,
                documentId == null
                    ? EpubViewerScreen(epubUrl: epubUrl, title: title)
                    : VersionedReader(item: ReaderItem(
                        id: documentId, title: title, format: 'epub',
                        isEbook: source != 'document',
                      )),
                iosSwipeBack: false,
              );
            },
          ),

          // Free sample of an e-book (opens in the readers above, so no iOS
          // swipe back either)
          GoRoute(
            path: '/ebook-sample',
            name: 'ebook-sample',
            pageBuilder: (context, state) {
              final bookId = state.uri.queryParameters['bookId'] ?? '';
              final title = state.uri.queryParameters['title'] ?? 'Sample';
              final free = state.uri.queryParameters['free'] == '1';
              return _page(state, EbookSampleScreen(bookId: bookId, title: title, free: free),
                  iosSwipeBack: false);
            },
          ),

          // Your Notes (for subscribed users)
          GoRoute(
            path: '/your-notes',
            name: 'your-notes',
            pageBuilder: (context, state) => _page(state, const YourNotesScreen()),
          ),

          // Profile (no nav bar - handled in shell builder)
          GoRoute(
            path: '/profile',
            name: 'profile',
            pageBuilder: (context, state) => _page(state, const ProfileScreen()),
          ),

          // Downloads (no nav bar)
          GoRoute(
            path: '/downloads',
            name: 'downloads',
            pageBuilder: (context, state) => _page(state, const DownloadsScreen()),
          ),

          // Edit Profile
          GoRoute(
            path: '/edit-profile',
            name: 'edit-profile',
            pageBuilder: (context, state) {
              final user = state.extra as dynamic;
              return _page(state, EditProfileScreen(user: user));
            },
          ),

          // Map Address Picker (slides up: closed from its own back button)
          GoRoute(
            path: '/map-address-picker',
            name: 'map-address-picker',
            pageBuilder: (context, state) => _page(state, const MapAddressPickerScreen(),
                transition: AppTransition.slideUp),
          ),

          // Settings
          GoRoute(
            path: '/settings',
            name: 'settings',
            pageBuilder: (context, state) => _page(state, const SettingsScreen()),
          ),

          // Session Details
          GoRoute(
            path: '/session/:id',
            name: 'session-details',
            pageBuilder: (context, state) {
              final sessionId = state.pathParameters['id']!;
              return _page(state, SessionDetailsScreen(sessionId: sessionId));
            },
          ),

          // Workshops (multi-day programmes)
          GoRoute(
            path: '/workshops',
            name: 'workshops',
            pageBuilder: (context, state) => _page(state, const WorkshopsListScreen()),
          ),

          // Workshop Details
          GoRoute(
            path: '/workshop/:id',
            name: 'workshop-details',
            pageBuilder: (context, state) {
              final workshopId = state.pathParameters['id']!;
              return _page(state, WorkshopDetailsScreen(workshopId: workshopId));
            },
          ),

          // Series Live Sessions (for practical packages)
          GoRoute(
            path: '/series-sessions/:id',
            name: 'series-sessions',
            pageBuilder: (context, state) {
              final seriesId = state.pathParameters['id']!;
              final seriesName = state.uri.queryParameters['seriesName'];
              return _page(
                state,
                SeriesSessionsScreen(
                  seriesId: seriesId,
                  seriesName: seriesName,
                ),
              );
            },
          ),

          // Browse Physical Books
          GoRoute(
            path: '/browse-physical-books',
            name: 'browse-physical-books',
            pageBuilder: (context, state) => _page(state, const BrowsePhysicalBooksScreen()),
          ),

          // eBook Store
          GoRoute(
            path: '/ebook-store',
            name: 'ebook-store',
            pageBuilder: (context, state) {
              final bookId = state.uri.queryParameters['bookId'];
              return _page(state, EbookListScreen(initialBookId: bookId));
            },
          ),

          // Book Cart
          GoRoute(
            path: '/book-cart',
            name: 'book-cart',
            pageBuilder: (context, state) => _page(state, const BookCartScreen()),
          ),

          // Book Requests List
          GoRoute(
            path: '/book-requests',
            name: 'book-requests',
            pageBuilder: (context, state) => _page(state, const BookRequestsScreen()),
          ),

          // My Records
          GoRoute(
            path: '/my-records',
            name: 'my-records',
            pageBuilder: (context, state) => _page(state, const MyRecordsScreen()),
          ),

          // Careers
          GoRoute(
            path: '/careers',
            name: 'careers',
            pageBuilder: (context, state) => _page(state, const CareersScreen()),
          ),

          // Practical Series (its PopScope steps back inside the screen, which
          // also keeps the iOS swipe off there)
          GoRoute(
            path: '/practical-series',
            name: 'practical-series',
            pageBuilder: (context, state) {
              final isSubscribed = state.uri.queryParameters['subscribed'] == 'true';
              final packageId = state.uri.queryParameters['packageId'];
              return _page(
                state,
                PracticalSeriesScreen(
                  isSubscribed: isSubscribed,
                  packageId: packageId,
                ),
              );
            },
          ),

          // Revision Series (Theory Packages), same as Practical Series
          GoRoute(
            path: '/revision-series',
            name: 'revision-series',
            pageBuilder: (context, state) {
              final isSubscribed = state.uri.queryParameters['subscribed'] == 'true';
              final packageId = state.uri.queryParameters['packageId'];
              return _page(
                state,
                RevisionSeriesScreen(
                  isSubscribed: isSubscribed,
                  packageId: packageId,
                ),
              );
            },
          ),
        ],
      ),
    ],
  );
}
