import 'package:flutter/widgets.dart';
import 'package:pgme/core/constants/api_constants.dart';
import 'package:pgme/core/models/live_session_model.dart';
import 'package:pgme/core/models/package_model.dart';
import 'package:pgme/core/models/package_type_model.dart';
import 'package:pgme/core/models/access_record_model.dart';
import 'package:pgme/core/models/video_model.dart';
import 'package:pgme/core/models/faculty_model.dart';
import 'package:pgme/core/models/subject_model.dart';
import 'package:pgme/core/models/subject_selection_model.dart';
import 'package:pgme/core/models/banner_model.dart';
import 'package:pgme/core/models/home_section_model.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/dashboard_service.dart';
import 'package:pgme/core/services/offline_storage_service.dart';
import 'package:pgme/core/services/storage_service.dart';
import 'package:pgme/core/services/user_service.dart';
import 'package:pgme/core/services/push_notification_service.dart';
import 'package:pgme/core/services/workshop_service.dart';
import 'package:pgme/core/utils/package_type_slug.dart';
import 'package:pgme/features/home/logic/continue_access_store.dart';
import 'package:pgme/features/home/logic/for_you_plan.dart';
import 'package:pgme/features/home/logic/live_now.dart';
import 'package:pgme/features/sessions/server_clock.dart';

class DashboardProvider with ChangeNotifier, WidgetsBindingObserver {
  final DashboardService _dashboardService = DashboardService();
  final StorageService _storageService = StorageService();
  final UserService _userService = UserService();
  final ApiService _apiService = ApiService();

  DashboardProvider() {
    // Listen for the Android low-memory signal (onTrimMemory ->
    // didHaveMemoryPressure). When it fires we drop the heaviest cached
    // lists so the active screen (PDF viewer / video player) gets that
    // headroom back. Lists are reloaded from API on next visit to home.
    WidgetsBinding.instance.addObserver(this);
    // The server's clock (HTTP Date header) for live-class timing, the same
    // one the session page uses. Watching a client twice is a no-op.
    ServerClock.attach(_apiService.dio);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didHaveMemoryPressure() {
    _trimInMemoryCaches();
  }

  /// Drop big in-memory lists that can be re-fetched from the API. Keeps
  /// small flags (`_primarySubject`, subscription booleans, packages) which
  /// the home screen needs to render its scaffolding without a flicker.
  /// Safe to call while user is NOT on the home screen — the lists are
  /// repopulated by `loadDashboard()` on next visit.
  void _trimInMemoryCaches() {
    final hadAnything = _facultyList.isNotEmpty ||
        _allSubjects.isNotEmpty ||
        _homeSections.isNotEmpty ||
        _banners.isNotEmpty ||
        _upcomingSessions.isNotEmpty;
    if (!hadAnything) return;
    debugPrint(
        '[MEM-TRIM] DashboardProvider: dropping cached lists under memory pressure');
    _facultyList = const [];
    _allSubjects = const [];
    _homeSections = const [];
    _banners = const [];
    _upcomingSessions = const [];
    _dashboardService.clearCache();
    notifyListeners();
  }

  // State
  String? _userName;
  SubjectSelectionModel? _primarySubject;
  List<LiveSessionModel> _upcomingSessions = [];
  List<PackageModel> _packages = [];
  List<PackageTypeModel> _packageTypes = [];
  VideoModel? _lastWatchedVideo;
  List<FacultyModel> _facultyList = [];
  List<SubjectModel> _allSubjects = [];
  List<BannerModel> _banners = [];
  List<HomeSectionModel> _homeSections = [];

  // Loading states (per section)
  bool _isInitialLoading = true; // Initial dashboard load
  bool _isLoadingSession = false;
  bool _isLoadingSubjects = false;
  bool _isLoadingContent = false;
  bool _isLoadingFaculty = false;
  bool _isRefreshing = false;
  bool _isLoadingAllSubjects = false;
  bool _isChangingSubject = false;

  // Error states (per section)
  String? _sessionError;
  String? _subjectError;
  String? _contentError;
  String? _facultyError;

  // Purchase status (determines For You vs What We Offer)
  bool? _hasActivePurchase;

  // Package-specific subscription status
  bool _hasTheorySubscription = false;
  bool _hasPracticalSubscription = false;
  List<AccessRecordModel> _activePurchases = [];

  // Getters
  String? get userName => _userName;
  SubjectSelectionModel? get primarySubject => _primarySubject;
  List<LiveSessionModel> get upcomingSessions => _upcomingSessions;
  List<PackageModel> get packages => _packages;
  List<PackageTypeModel> get packageTypes => _packageTypes;
  VideoModel? get lastWatchedVideo => _lastWatchedVideo;
  List<FacultyModel> get facultyList => _facultyList;
  List<BannerModel> get banners => _banners;
  List<HomeSectionModel> get homeSections => _homeSections;

  bool get isInitialLoading => _isInitialLoading;
  bool get isLoadingSession => _isLoadingSession;
  bool get isLoadingSubjects => _isLoadingSubjects;
  bool get isLoadingContent => _isLoadingContent;
  bool get isLoadingFaculty => _isLoadingFaculty;
  bool get isRefreshing => _isRefreshing;
  bool get isLoadingAllSubjects => _isLoadingAllSubjects;
  bool get isChangingSubject => _isChangingSubject;
  List<SubjectModel> get allSubjects => _allSubjects;

  String? get sessionError => _sessionError;
  String? get subjectError => _subjectError;
  String? get contentError => _contentError;
  String? get facultyError => _facultyError;

  bool? get hasActivePurchase => _hasActivePurchase;
  bool get hasTheorySubscription => _hasTheorySubscription;
  bool get hasPracticalSubscription => _hasPracticalSubscription;
  List<AccessRecordModel> get activePurchases => _activePurchases;

  // ---------------------------------------------------------------------------
  // Round 6 home: Live now card, Continue access, Workshops availability
  // ---------------------------------------------------------------------------

  final WorkshopService _workshopService = WorkshopService();
  final ContinueAccessStore _continueAccessStore = ContinueAccessStore();

  List<HomeLiveSession> _liveSessions = const [];
  Future<void>? _liveLoad;
  ContinueAccess? _lastWatchedAccess;
  bool? _hasActiveWorkshop;
  static const _firstDrawWait = Duration(seconds: 8);

  /// Sessions running now or starting next, for the Live now card.
  List<HomeLiveSession> get liveSessions => _liveSessions;

  /// The server's time (from responses' `Date` header), so a phone whose
  /// clock or time zone is wrong still shows the right state and countdown.
  DateTime get serverNow => ServerClock.now().toUtc();

  /// Null until the first answer arrives; the tile stays out until then, and
  /// a refresh keeps the last answer, so it never flashes in and out.
  bool? get hasActiveWorkshop => _hasActiveWorkshop;
  bool get showWorkshops => _hasActiveWorkshop == true;

  ContinueAccess? get lastWatchedAccess => _lastWatchedAccess;

  /// "Continue where you left off" only for a video this student can play.
  bool get canShowContinue =>
      continueIsPlayable(_lastWatchedVideo, _lastWatchedAccess, serverNow);

  /// What For You shows, per package type.
  ForYouPlan get forYouPlan => planForYou(
        packages: _packages,
        hasTheory: _hasTheorySubscription,
        hasPractical: _hasPracticalSubscription,
        continuePlayable: canShowContinue,
      );

  /// The Home "Packages" section: Theory, Practical, Combo not owned.
  List<PackageOffer> get packageOffers => planPackageOffers(
        packages: _packages,
        hasTheory: _hasTheorySubscription,
        hasPractical: _hasPracticalSubscription,
      );

  /// Trailer per package type ('theory', 'practical', 'combo'), from the
  /// package types (What We Offer used to play these).
  Map<String, String> get packageTypeTrailers => {
        for (final t in _packageTypes)
          if (PackageTypeSlug.kindOf(t.name) case final String slug)
            if ((t.trailerVideoUrl ?? '').trim().isNotEmpty) slug: t.trailerVideoUrl!.trim(),
      };

  /// Refetch the Live now sessions (class boundaries, app resume). One
  /// request at a time; a failure keeps what is on screen.
  Future<void> refreshLiveSessions() {
    final running = _liveLoad;
    if (running != null) return running;
    final load = _loadLiveNow().whenComplete(() {
      _liveLoad = null;
      notifyListeners();
    });
    _liveLoad = load;
    return load;
  }

  Future<void> _loadLiveNow() async {
    try {
      final rows = await _dashboardService.getHomeLiveSessionsRaw(limit: 10);
      final fetchedAt = serverNow;
      final userSubjectIds =
          _primarySubject != null ? [_primarySubject!.subjectId] : <String>[];
      _liveSessions = rows
          .map((json) => HomeLiveSession.tryParse(json, fetchedAt: fetchedAt))
          .whereType<HomeLiveSession>()
          .where((e) {
        // Same subject targeting the old home carousel used.
        final s = e.session;
        if (s.visibleTo == 'subject') {
          if (s.visibleToSubjects.isEmpty || userSubjectIds.isEmpty) return false;
          return s.visibleToSubjects.any(userSubjectIds.contains);
        }
        return true;
      }).toList();
    } catch (e) {
      debugPrint('Live now: could not load sessions: $e');
      // Keep the last answer; the card re-evaluates it against the clock and
      // hides it once joining closes.
    }
  }

  Future<void> _loadWorkshopAvailability() async {
    try {
      // The same list the Workshops screen shows, so the tile never opens an
      // empty page.
      final list = await _workshopService.getWorkshops(upcomingOnly: true);
      final active = anyActiveWorkshop(list, serverNow);
      final changed = active != _hasActiveWorkshop;
      _hasActiveWorkshop = active;
      // An answer that arrives after the home first drew.
      if (changed && !_isInitialLoading) notifyListeners();
    } catch (e) {
      debugPrint('Workshops: availability unknown: $e');
      // Keep the last known answer (null on the first load: tile stays out).
    }
  }

  Future<void> _loadLastWatched() async {
    final userId = (await _storageService.getUserId()) ?? '';
    try {
      final rows = await _dashboardService.getLastWatchedRaw(
        limit: 1,
        subjectId: _primarySubject?.subjectId,
      );
      if (rows.isEmpty) {
        _lastWatchedVideo = null;
        _lastWatchedAccess = null;
        return;
      }
      final video = VideoModel.fromJson(rows.first);
      final access = ContinueAccess.fromJson(rows.first);
      _lastWatchedVideo = video;
      _lastWatchedAccess = access;
      await OfflineStorageService().saveLastWatchedVideo(video.toJson());
      await _continueAccessStore.save(userId, video.videoId, access);
    } catch (e) {
      debugPrint('Last watched: offline fallback ($e)');
      try {
        final localJson = await OfflineStorageService().getLastWatchedVideo();
        if (localJson == null) {
          _lastWatchedVideo = null;
          _lastWatchedAccess = null;
          return;
        }
        final video = VideoModel.fromJson(localJson);
        _lastWatchedVideo = video;
        // Only what the server confirmed for this user and video; unknown
        // means the card is not offered.
        _lastWatchedAccess = await _continueAccessStore.lookup(userId, video.videoId);
      } catch (localErr) {
        debugPrint('Last watched: no usable local copy: $localErr');
        _lastWatchedVideo = null;
        _lastWatchedAccess = null;
      }
    }
  }

  /// Main dashboard load method
  /// Loads primary subject first, then other sections in parallel
  Future<void> loadDashboard() async {
    debugPrint('=== DashboardProvider: Loading dashboard ===');

    // Get user name from storage
    _userName = await _getUserName();

    // Load primary subject first (other sections depend on it for filtering)
    await _loadPrimarySubject();

    // Load all other sections in parallel (don't stop on first error)
    await Future.wait([
      // _loadUpcomingSession(), // Disabled: live sessions now shown via banners
      _loadFacultyList(),
      _loadContentSection(),
      _loadBanners(),
      _loadHomeSections(),
      // The Live now card and the Workshops tile are decided before the home
      // first draws, so neither appears late or flashes away. On a very slow
      // network the home does not wait past 8 s for them; a late answer
      // still lands when it arrives.
      refreshLiveSessions().timeout(_firstDrawWait, onTimeout: () {}),
      _loadWorkshopAvailability().timeout(_firstDrawWait, onTimeout: () {}),
    ], eagerError: false);

    // Mark initial loading as complete
    _isInitialLoading = false;
    notifyListeners();
    debugPrint('✓ Dashboard loaded');
  }

  /// Refresh dashboard (for pull-to-refresh)
  Future<void> refresh() async {
    debugPrint('=== DashboardProvider: Refreshing dashboard ===');
    _isRefreshing = true;

    // Clear cache so pull-to-refresh always fetches fresh data
    _dashboardService.clearCache();

    await loadDashboard();

    _isRefreshing = false;
    debugPrint('✓ Dashboard refreshed');
  }

  /// Get user name from storage or user model
  Future<String> _getUserName() async {
    try {
      // Try to get user ID from storage and fetch profile if needed
      final userId = await _storageService.getUserId();
      if (userId != null && userId.isNotEmpty) {
        // For now, return a default greeting
        // In future, you could fetch user profile here if needed
        return 'User';
      }
      return 'User';
    } catch (e) {
      debugPrint('✗ Error getting user name: $e');
      return 'User';
    }
  }

  /// Load primary subject
  Future<void> _loadPrimarySubject() async {
    _isLoadingSubjects = true;
    _subjectError = null;

    try {
      debugPrint('Loading primary subject...');
      final selections = await _dashboardService.getSubjectSelections(isPrimary: true);

      if (selections.isNotEmpty) {
        _primarySubject = selections.first;
        debugPrint('✓ Primary subject loaded: ${_primarySubject!.subjectName}');
      } else {
        _primarySubject = null;
        debugPrint('⚠ No primary subject found');
      }
    } catch (e) {
      _subjectError = e.toString().replaceAll('Exception: ', '');
      debugPrint('✗ Error loading primary subject: $_subjectError');
    } finally {
      _isLoadingSubjects = false;
    }
  }

  /// Load faculty list filtered by primary subject
  Future<void> _loadFacultyList() async {
    _isLoadingFaculty = true;
    _facultyError = null;

    try {
      debugPrint('Loading faculty list...');

      // Filter faculty by primary subject's ID
      _facultyList = await _dashboardService.getFaculty(
        limit: 50,
        subjectId: _primarySubject?.subjectId,
      );

      debugPrint('✓ Faculty list loaded: ${_facultyList.length} members'
          '${_primarySubject != null ? ' (filtered by ${_primarySubject!.subjectName})' : ''}');
    } catch (e) {
      _facultyError = e.toString().replaceAll('Exception: ', '');
      debugPrint('✗ Error loading faculty: $_facultyError');
    } finally {
      _isLoadingFaculty = false;
    }
  }

  /// Load banners for carousel
  Future<void> _loadBanners() async {
    try {
      debugPrint('Loading banners...');
      final allBanners = await _dashboardService.getBanners();
      debugPrint('[BANNER_DEBUG] Fetched ${allBanners.length} banners from API');

      // Log raw banner data
      for (final b in allBanners) {
        debugPrint('[BANNER_DEBUG] Banner "${b.title}": visibleTo="${b.visibleTo}", visibleToSubjects=${b.visibleToSubjects}, visibleToPackages=${b.visibleToPackages}');
      }

      // App-level visibility filter — only use primary (current) subject
      final userSubjectIds = _primarySubject != null ? [_primarySubject!.subjectId] : <String>[];
      debugPrint('[BANNER_DEBUG] User primary subject: $userSubjectIds');

      _banners = allBanners.where((banner) {
        if (banner.visibleTo == 'subject') {
          if (banner.visibleToSubjects.isEmpty) {
            debugPrint('[BANNER_DEBUG] HIDE "${banner.title}": visibleTo=subject but empty subjects list');
            return false;
          }
          if (userSubjectIds.isEmpty) {
            debugPrint('[BANNER_DEBUG] HIDE "${banner.title}": user has no subjects');
            return false;
          }
          final match = banner.visibleToSubjects.any(
            (subjectId) => userSubjectIds.contains(subjectId),
          );
          debugPrint('[BANNER_DEBUG] ${match ? "SHOW" : "HIDE"} "${banner.title}": bannerSubjects=${banner.visibleToSubjects} vs userSubjects=$userSubjectIds');
          return match;
        }
        debugPrint('[BANNER_DEBUG] SHOW "${banner.title}": visibleTo="${banner.visibleTo}" (pass-through)');
        return true;
      }).toList();

      debugPrint('[BANNER_DEBUG] Final: ${_banners.length} banners after filter');
    } catch (e) {
      debugPrint('✗ Error loading banners: $e');
      _banners = [];
    }
  }

  /// Load dynamic home sections (public endpoint) with client-side visibility filtering
  Future<void> _loadHomeSections() async {
    try {
      debugPrint('Loading home sections...');
      final allSections = await _dashboardService.getHomeSections();

      // Client-side visibility filter — same logic as banners
      final userSubjectIds = _primarySubject != null ? [_primarySubject!.subjectId] : <String>[];

      _homeSections = allSections.where((section) {
        if (section.visibleTo == 'subject') {
          if (section.visibleToSubjects.isEmpty) return false;
          if (userSubjectIds.isEmpty) return false;
          return section.visibleToSubjects.any(
            (subjectId) => userSubjectIds.contains(subjectId),
          );
        }
        return true;
      }).toList();

      debugPrint('✓ Home sections loaded: ${_homeSections.length} (from ${allSections.length})');
    } catch (e) {
      debugPrint('✗ Error loading home sections: $e');
      _homeSections = [];
    }
  }

  /// Load content section (For You or What We Offer)
  /// Determines purchase status and loads appropriate content
  Future<void> _loadContentSection() async {
    _isLoadingContent = true;
    _contentError = null;

    try {
      debugPrint('Loading content section...');

      // Check if user has any active package purchases
      _hasActivePurchase = await _dashboardService.hasActivePurchases();
      debugPrint('✓ Active purchase status: $_hasActivePurchase');

      // Load package-specific subscriptions
      await _loadSubscriptionsByType();

      // Always load packages for the current subject (they now include is_purchased flag)
      try {
        debugPrint('Loading packages...');
        _packages = await _dashboardService.getPackages(
          subjectId: _primarySubject?.subjectId,
        );
        debugPrint('✓ ${_packages.length} packages loaded');

        // Update subscription flags based on packages' isPurchased status.
        // By slug, not display name (an admin can rename "Theory"); an owned
        // combo grants both halves.
        _hasTheorySubscription =
            _packages.any((p) => p.isPurchased && (p.isTheory || p.isCombo));
        _hasPracticalSubscription =
            _packages.any((p) => p.isPurchased && (p.isPractical || p.isCombo));
        debugPrint('  Theory subscription: $_hasTheorySubscription');
        debugPrint('  Practical subscription: $_hasPracticalSubscription');
      } catch (e) {
        _contentError = e.toString().replaceAll('Exception: ', '');
        debugPrint('✗ Error loading packages: $_contentError');
      }

      // Last watched for everyone: a student who owns nothing may still have
      // watched a free video. Whether it is offered is decided per video
      // (canShowContinue), never by "has any purchase".
      await _loadLastWatched();

      {
        // Package types for every student: their trailers play from the Home
        // Packages cards (What We Offer showed them to non-buyers only).
        try {
          debugPrint('Loading package types for What We Offer section...');
          _packageTypes = await _dashboardService.getPackageTypes();
          debugPrint('✓ ${_packageTypes.length} package types loaded');
        } catch (e) {
          debugPrint('⚠ Error loading package types: $e');
        }
      }
    } catch (e) {
      _contentError = e.toString().replaceAll('Exception: ', '');
      debugPrint('✗ Error loading content section: $_contentError');
    } finally {
      _isLoadingContent = false;
    }
  }

  /// Load user's subscription status from dedicated API
  Future<void> _loadSubscriptionsByType() async {
    try {
      debugPrint('Loading subscription status from API...');

      final response = await _apiService.dio.get(
        ApiConstants.activeAccessLevel,
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        final data = response.data['data'];

        _hasTheorySubscription = data['has_theory'] == true;
        _hasPracticalSubscription = data['has_practical'] == true;

        debugPrint('✓ Subscription status loaded from API:');
        debugPrint('  Theory: $_hasTheorySubscription');
        debugPrint('  Practical: $_hasPracticalSubscription');
        debugPrint('  Has Both: ${data['has_both']}');
        debugPrint('  Total Active: ${data['total_active_subscriptions']}');

        // Log package details if available
        final theoryPackages = data['theory_packages'] as List?;
        final practicalPackages = data['practical_packages'] as List?;

        if (theoryPackages != null && theoryPackages.isNotEmpty) {
          for (final pkg in theoryPackages) {
            debugPrint('  Theory Package: ${pkg['package_name']} (expires: ${pkg['expires_at']})');
          }
        }

        if (practicalPackages != null && practicalPackages.isNotEmpty) {
          for (final pkg in practicalPackages) {
            debugPrint('  Practical Package: ${pkg['package_name']} (expires: ${pkg['expires_at']})');
          }
        }
      } else {
        throw Exception('Failed to load subscription status');
      }
    } catch (e) {
      debugPrint('⚠ Error loading subscription status: $e');
      // On error, keep existing subscription values instead of locking content.
      // The package list load (below) will also set these flags as a fallback.
    }
  }

  /// Optimistically update the resume card after the user finishes watching a
  /// video. Call this from the video player screen on pop (or listen to route
  /// changes) so the home screen shows the correct last-watched title and
  /// remaining time without a full dashboard reload.
  void updateLastWatchedLocally(VideoModel video) {
    // The player only saves after the video actually loaded, so it was
    // playable just now. Keep what the server said about the same video.
    final previous =
        _lastWatchedVideo?.videoId == video.videoId ? _lastWatchedAccess : null;
    _lastWatchedVideo = video;
    _lastWatchedAccess = (previous ?? ContinueAccess.unknown).markPlayed();
    notifyListeners();
  }

  /// Retry loading primary subject
  Future<void> retrySubject() async {
    debugPrint('=== Retrying primary subject ===');
    await _loadPrimarySubject();
    notifyListeners();
  }

  /// Retry loading upcoming session
  Future<void> retrySession() async {
    debugPrint('=== Retrying upcoming session ===');
    await refreshLiveSessions();
    notifyListeners();
  }

  /// Retry loading faculty list
  Future<void> retryFaculty() async {
    debugPrint('=== Retrying faculty list ===');
    await _loadFacultyList();
    notifyListeners();
  }

  /// Retry loading content section
  Future<void> retryContent() async {
    debugPrint('=== Retrying content section ===');
    await _loadContentSection();
    notifyListeners();
  }

  /// Fetch all available subjects for subject picker
  Future<void> fetchAllSubjects() async {
    if (_allSubjects.isNotEmpty) {
      // Already loaded
      return;
    }

    _isLoadingAllSubjects = true;
    notifyListeners();

    try {
      debugPrint('Fetching all subjects...');
      final subjectsData = await _userService.getSubjects();
      _allSubjects = subjectsData
          .map((json) => SubjectModel.fromJson(json))
          .where((s) => s.isActive)
          .toList();
      debugPrint('✓ ${_allSubjects.length} subjects loaded');
    } catch (e) {
      debugPrint('✗ Error fetching subjects: $e');
    } finally {
      _isLoadingAllSubjects = false;
      notifyListeners();
    }
  }

  /// Apply a subject change after the backend has already been updated
  /// (e.g. via OnboardingService). Optimistically updates the local
  /// [_primarySubject] state immediately so the home screen reflects the
  /// new subject at once, then reloads all subject-dependent content.
  Future<void> applySubjectChange(SubjectModel subject) async {
    _isChangingSubject = true;

    // Optimistic update — home screen shows new subject name instantly
    _primarySubject = SubjectSelectionModel(
      selectionId: 'local_${subject.subjectId}',
      subjectId: subject.subjectId,
      subjectName: subject.name,
      subjectDescription: subject.description,
      subjectIconUrl: subject.iconUrl,
      isPrimary: true,
      selectedAt: DateTime.now().toIso8601String(),
    );
    notifyListeners();

    try {
      // Subscribe to FCM topic for the new subject
      PushNotificationService().subscribeToSubject(subject.subjectId);

      // Clear cache so all content APIs fetch fresh data for the new subject
      _dashboardService.clearCache();

      // Reload all subject-dependent sections in parallel
      await Future.wait([
        refreshLiveSessions(), // Live now card (subject targeting)
        _loadContentSection(),
        _loadFacultyList(),
      ]);
    } finally {
      _isChangingSubject = false;
      notifyListeners();
    }
  }

  /// Change primary subject
  Future<bool> changePrimarySubject(SubjectModel subject) async {
    _isChangingSubject = true;
    notifyListeners();

    try {
      debugPrint('Changing primary subject to: ${subject.name}');

      // Update on backend
      await _userService.updateSubjectSelection(
        subjectId: subject.subjectId,
        isPrimary: true,
      );

      // Subscribe to FCM topic for this subject
      PushNotificationService().subscribeToSubject(subject.subjectId);

      // Update local state
      _primarySubject = SubjectSelectionModel(
        selectionId: 'local_${subject.subjectId}',
        subjectId: subject.subjectId,
        subjectName: subject.name,
        subjectDescription: subject.description,
        subjectIconUrl: subject.iconUrl,
        isPrimary: true,
        selectedAt: DateTime.now().toIso8601String(),
      );

      debugPrint('✓ Primary subject changed to: ${subject.name}');

      // Clear cache and reload dashboard content
      _dashboardService.clearCache();

      // Reload sessions, content, and faculty with new subject
      await Future.wait([
        refreshLiveSessions(), // Live now card (subject targeting)
        _loadContentSection(),
        _loadFacultyList(),
      ]);

      _isChangingSubject = false;
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('✗ Error changing subject: $e');
      _isChangingSubject = false;
      notifyListeners();
      return false;
    }
  }

  /// Clear all dashboard data
  void clearDashboard() {
    debugPrint('=== DashboardProvider: Clearing dashboard ===');

    _userName = null;
    _primarySubject = null;
    _upcomingSessions = [];
    _packages = [];
    _packageTypes = [];
    _lastWatchedVideo = null;
    _facultyList = [];
    _banners = [];
    _homeSections = [];

    _isInitialLoading = true; // Reset for next login
    _isLoadingSession = false;
    _isLoadingSubjects = false;
    _isLoadingContent = false;
    _isLoadingFaculty = false;
    _isRefreshing = false;

    _sessionError = null;
    _subjectError = null;
    _contentError = null;
    _facultyError = null;

    _hasActivePurchase = null;
    _hasTheorySubscription = false;
    _hasPracticalSubscription = false;
    _activePurchases = [];

    _lastWatchedAccess = null;
    _liveSessions = const [];
    _hasActiveWorkshop = null;

    _dashboardService.clearCache();

    notifyListeners();
    debugPrint('✓ Dashboard cleared');
  }
}
