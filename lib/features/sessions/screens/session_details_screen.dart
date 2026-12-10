import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/models/live_session_model.dart';
import 'package:pgme/core/models/session_access_model.dart';
import 'package:pgme/core/models/gateway_models.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/dashboard_service.dart';
import 'package:pgme/core/services/session_access_service.dart';
import 'package:pgme/core/widgets/gateway_widget.dart';
import 'package:pgme/core/widgets/address_bottom_sheet.dart';
import 'package:pgme/core/models/address_model.dart';
import 'package:pgme/core/services/user_service.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/services/zoom_service.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/utils/web_store_launcher.dart';
import 'package:pgme/core/widgets/app_back_button.dart';
import 'package:pgme/core/widgets/app_dialog.dart';
import 'package:pgme/core/utils/display_format.dart';
import 'package:pgme/core/widgets/skeletons.dart';
import 'package:pgme/core/widgets/state_views.dart';
import 'package:pgme/core/widgets/screen_title_bar.dart';
import 'package:pgme/features/sessions/server_clock.dart';
import 'package:pgme/features/sessions/session_cta.dart';
import 'package:pgme/features/sessions/session_schedule.dart';
import 'package:pgme/features/sessions/widgets/payment_back_guard.dart';
import 'package:pgme/features/sessions/widgets/session_timing_widgets.dart';
import 'package:pgme/features/sessions/widgets/subscription_required_sheet.dart';

class SessionDetailsScreen extends StatefulWidget {
  final String sessionId;

  const SessionDetailsScreen({
    super.key,
    required this.sessionId,
  });

  @override
  State<SessionDetailsScreen> createState() => _SessionDetailsScreenState();
}

class _SessionDetailsScreenState extends State<SessionDetailsScreen>
    with WidgetsBindingObserver {
  final DashboardService _dashboardService = DashboardService();
  final SessionAccessService _purchaseService = SessionAccessService();
  final ZoomMeetingService _zoomService = ZoomMeetingService();

  LiveSessionModel? _session;
  SessionAccessStatus? _accessStatus;
  bool _isLoading = true;
  bool _isCheckingAccess = false;
  bool _isPurchasing = false;
  bool _isJoiningZoom = false;
  String? _error;

  // Enrollment state
  Map<String, dynamic>? _enrollmentStatus;
  bool _isEnrolling = false;

  // Upcoming sessions
  List<LiveSessionModel> _upcomingSessions = [];
  DateTime? _upcomingFetchedAt;

  // What the session is doing now (one state function for every screen; see
  // session_schedule.dart), re-worked out on a timer at each boundary.
  Timer? _tickTimer;
  SessionTiming? _timing;
  DateTime? _fetchedAt;
  String? _lastServerCheckKey;
  DateTime? _lastServerCheckAt;
  bool _quietRefreshing = false;

  // ?join=1 ("Click here to join" on Home) or ?register=1 ("Click here to
  // register"): acted on once access and registration are known, at most
  // once (see decideOpenStep).
  AutoJoinGate? _autoJoin;
  SessionOpenIntent _openIntent = SessionOpenIntent.none;
  bool _accessResolved = false;
  bool _enrollmentResolved = false;

  // One join flow at a time (a double tap used to start two).
  bool _launchInFlight = false;

  // Back is held while a payment runs (see PaymentBackGuard); the question
  // can be closed when the payment moves on.
  final GlobalKey<PaymentBackGuardState> _paymentGuard = GlobalKey<PaymentBackGuardState>();
  bool _confirmingPayment = false;

  // The app-wide messenger, kept so a payment confirmed after the student
  // left this page still tells them how it ended.
  ScaffoldMessengerState? _messenger;

  @override
  void initState() {
    super.initState();
    ServerClock.attach(ApiService().dio);
    WidgetsBinding.instance.addObserver(this);
    _loadSessionDetails();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
    if (_autoJoin != null) return;
    // Read inside the screen, not the router: /session/<id>?join=1 or
    // ?register=1.
    var intent = SessionOpenIntent.none;
    Object? route;
    try {
      intent = openIntentOf(GoRouterState.of(context).uri.queryParameters);
      route = ModalRoute.of(context);
    } catch (_) {
      // Not opened through the router (a test, a plain push): no auto-join.
    }
    _openIntent = intent;
    _autoJoin = AutoJoinGate(requested: intent != SessionOpenIntent.none, route: route);
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state != AppLifecycleState.resumed) return;
    // iOS only: refresh access/enrollment when returning from Safari purchase
    if (WebStoreLauncher.awaitingExternalPurchase) {
      WebStoreLauncher.clearAwaitingPurchase();
      _refreshAfterExternalPurchase();
    }
    // Back from the background or the meeting: the class may have started,
    // ended or moved on. Never re-joins (the ?join=1 gate fired already).
    _tick();
    final fetchedAt = _fetchedAt;
    if (fetchedAt == null || ServerClock.now().difference(fetchedAt) > const Duration(seconds: 30)) {
      _refreshQuietly();
    }
  }

  Future<void> _refreshAfterExternalPurchase() async {
    if (!mounted || _session == null) return;
    await Future.wait([
      _checkAccessStatus(),
      _checkEnrollmentStatus(),
    ]);
  }

  /// Works out the session's state again and, if anything on screen changed,
  /// rebuilds. At a boundary only the server can settle (a class should be
  /// live now, has ended, or may be running over) it fetches the session
  /// again, once per boundary.
  void _tick() {
    _tickTimer?.cancel();
    final session = _session;
    if (!mounted || session == null) return;
    final next = sessionTiming(session, fetchedAt: _fetchedAt);
    if (next.signature != _timing?.signature) {
      setState(() => _timing = next);
    } else {
      _timing = next;
    }
    if (next.needsServerCheck && next.serverCheckKey != _lastServerCheckKey) {
      final last = _lastServerCheckAt;
      if (last == null || DateTime.now().difference(last) > const Duration(seconds: 15)) {
        _lastServerCheckKey = next.serverCheckKey;
        _refreshQuietly();
      }
    }
    _tickTimer = Timer(timingTickDelay(next), _tick);
  }

  /// Fetches the session again without any placeholder or error message
  /// (a boundary passed, or the app came back). Old details stay on failure.
  Future<void> _refreshQuietly() async {
    if (_quietRefreshing || _session == null) return;
    _quietRefreshing = true;
    _lastServerCheckAt = DateTime.now();
    try {
      final session = await _dashboardService.getSessionDetails(widget.sessionId);
      if (!mounted) return;
      setState(() {
        _session = session;
        _fetchedAt = ServerClock.now();
      });
      _tick();
      await _refreshStandingQuietly(session);
    } catch (e) {
      debugPrint('Quiet session refresh failed: $e');
    } finally {
      _quietRefreshing = false;
    }
  }

  /// The student's own standing again, with no spinner: registered or not,
  /// access or not. An admin may have revoked the registration, or it was
  /// bought on the web, while this page stayed open (Aviraj, 28 Nov 2026:
  /// after a revoke the page still said "You're Enrolled" and showed no
  /// register button). Old answers stay if the server cannot be reached.
  Future<void> _refreshStandingQuietly(LiveSessionModel session) async {
    try {
      final enrollment = await _purchaseService.checkEnrollmentStatus(widget.sessionId);
      // Free for everyone needs no access question (as _checkAccessStatus)
      final access = (session.isFree && !session.hasAccessRule)
          ? null
          : await _purchaseService.checkSessionAccess(widget.sessionId);
      if (!mounted) return;
      setState(() {
        _enrollmentStatus = enrollment;
        if (access != null) _accessStatus = access;
      });
    } catch (e) {
      debugPrint('Quiet standing refresh failed: $e');
    }
  }

  /// Where this student stands (the same rules as the buttons below; see
  /// session_cta.dart).
  SessionSeat get _seat {
    final session = _session;
    if (session == null) return SessionSeat.free;
    return seatFor(session, access: _accessStatus, enrolled: _isEnrolled);
  }

  /// The student may join this session (enrolled in a free one, or has
  /// access to a paid one): the join button shows. Time is separate.
  bool get _accessGranted => _session != null && _seat == SessionSeat.ready;

  /// ?join=1 / ?register=1: once the session, access and enrollment are
  /// known, does what the Home button said, once:
  /// * join now when the student may;
  /// * free for them but not registered: register, then join at once
  ///   (?join=1) or just register (?register=1);
  /// * otherwise (pay, package, not open, over) say why. Never charges.
  void _maybeAutoJoin() {
    final gate = _autoJoin;
    final session = _session;
    if (gate == null || session == null || !mounted) return;
    final timing = _timing ?? sessionTiming(session, fetchedAt: _fetchedAt);
    final seat = _seat;
    final plan = decideOpenStep(
      intent: _openIntent,
      joinOpen: timing.canJoin,
      seat: seat,
      registrationClosed: timing.isOver,
    );
    final step = gate.next(
      ready: _accessResolved && _enrollmentResolved && !_isCheckingAccess,
      // "Act now" for the gate: join, register then join, or register.
      canJoinNow: plan != SessionOpenStep.explain,
    );
    if (step == AutoJoinStep.join) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        switch (plan) {
          case SessionOpenStep.join:
            _launchMeeting();
          case SessionOpenStep.registerThenJoin:
            _registerThenJoin();
          case SessionOpenStep.register:
            _enrollForFree();
          case SessionOpenStep.explain:
            break;
        }
      });
    } else if (step == AutoJoinStep.explain) {
      final reason = _openIntent == SessionOpenIntent.register
          ? _registerReason(session, timing, seat)
          : _joinReason(session, timing);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reason)));
      });
    }
  }

  /// Why ?join=1 did not join.
  String _joinReason(LiveSessionModel session, SessionTiming timing) {
    if (_needsSubscription) return 'Only ${session.accessPackageNames} subscribers can join this class.';
    if (!_accessGranted && !timing.isOver) {
      return session.isFree
          ? (Platform.isIOS ? 'Register for free below, then you can join.' : 'Enroll for free below, then you can join.')
          : 'Get access below to join this class.';
    }
    return timing.joinReason;
  }

  /// Why ?register=1 did not register.
  String _registerReason(LiveSessionModel session, SessionTiming timing, SessionSeat seat) {
    if (timing.isOver) return timing.joinReason;
    switch (seat) {
      case SessionSeat.needsPackage:
        return 'Only ${session.accessPackageNames} subscribers can register for this class.';
      case SessionSeat.pay:
        return 'Get access below to register for this class.';
      case SessionSeat.ready:
        final done = session.isFree ? "You're already registered." : 'You already have access.';
        return '$done ${timing.joinReason}';
      case SessionSeat.free:
        return timing.joinReason;
    }
  }

  bool get _isEnrolled => _enrollmentStatus?['is_enrolled'] == true;
  bool get _hasAccess => _accessStatus?.hasAccess ?? _session?.isFree ?? true;

  /// Only package subscribers may join and this student is not one (and has
  /// not paid for the session either).
  bool get _needsSubscription =>
      (_session?.needsSubscription ?? false) && !(_accessStatus?.hasAccess ?? false);

  void _showSubscriptionSheet([SessionAccessException? refusal]) {
    if (!mounted) return;
    showSubscriptionRequiredSheet(
      context,
      packageNames: refusal?.packageNames ?? _session?.accessPackageNames ?? 'package',
      packageId: refusal?.packageId ?? _session?.accessPackageId,
    );
  }

  Future<void> _loadSessionDetails() async {
    // A pull-to-refresh keeps the session on screen; only the first load
    // shows the placeholder.
    final isRefresh = _session != null;
    try {
      setState(() {
        if (!isRefresh) _isLoading = true;
        _error = null;
      });

      final session = await _dashboardService.getSessionDetails(widget.sessionId);

      if (mounted) {
        setState(() {
          _session = session;
          _fetchedAt = ServerClock.now();
          _isLoading = false;
        });

        _tick();

        // Load additional data in parallel
        _checkAccessStatus();
        _checkEnrollmentStatus();
        _loadUpcomingSessions();
      }
    } catch (e) {
      if (!mounted) return;
      if (isRefresh) {
        // Old details stay; say why they did not update.
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(friendlyErrorMessage(e)),
          action: SnackBarAction(label: 'Retry', onPressed: _loadSessionDetails),
        ));
        return;
      }
      setState(() {
        _error = friendlyErrorMessage(e);
        _isLoading = false;
      });
    }
  }

  Future<void> _checkAccessStatus() async {
    if (_session == null) return;

    // A session with a package rule always asks the server (free for one
    // student is not free for another).
    if (_session!.isFree && !_session!.hasAccessRule) {
      setState(() {
        _accessStatus = SessionAccessStatus(
          hasAccess: true,
          isFree: true,
          price: 0,
        );
        _accessResolved = true;
      });
      _maybeAutoJoin();
      return;
    }

    try {
      setState(() => _isCheckingAccess = true);
      final accessStatus = await _purchaseService.checkSessionAccess(widget.sessionId);
      if (mounted) {
        setState(() {
          _accessStatus = accessStatus;
          _isCheckingAccess = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isCheckingAccess = false);
    } finally {
      _accessResolved = true;
      _maybeAutoJoin();
    }
  }

  Future<void> _checkEnrollmentStatus() async {
    if (_session == null) return;
    try {
      final status = await _purchaseService.checkEnrollmentStatus(widget.sessionId);
      if (mounted) setState(() => _enrollmentStatus = status);
    } catch (e) {
      debugPrint('Error checking enrollment: $e');
    } finally {
      _enrollmentResolved = true;
      _maybeAutoJoin();
    }
  }

  Future<void> _loadUpcomingSessions() async {
    if (_session?.subjectId == null) return;
    try {
      final sessions = await _dashboardService.getLiveSessions(
        upcomingOnly: true,
        subjectId: _session!.subjectId,
        limit: 5,
      );
      final filtered = sessions.where((s) => s.sessionId != widget.sessionId).toList();
      if (mounted) {
        setState(() {
          _upcomingSessions = filtered;
          _upcomingFetchedAt = ServerClock.now();
        });
      }
    } catch (e) {
      debugPrint('Error loading upcoming sessions: $e');
    }
  }

  Future<void> _enrollForFree() async {
    final ok = await _enroll();
    if (ok && mounted) {
      showAppDialog(context, message: 'Successfully enrolled!', type: AppDialogType.success);
    }
  }

  /// Registers the student (a free session, or one included with their
  /// package). True once the server has them registered, also when they
  /// already were (a stale answer, another device). Refusals are shown
  /// here. One request at a time: a second tap waits for nothing.
  Future<bool> _enroll() async {
    if (_session == null || _isEnrolling) return false;
    setState(() => _isEnrolling = true);
    try {
      await _purchaseService.enrollInSession(widget.sessionId);
      if (!mounted) return false;
      // The server said yes: registered even if the status check below fails.
      _enrollmentStatus = {...?_enrollmentStatus, 'is_enrolled': true};
      await Future.wait([
        _checkEnrollmentStatus(),
        _checkAccessStatus(),
      ]);
      return mounted;
    } on SessionAccessException catch (e) {
      if (!mounted) return false;
      if (e.subscriptionRequired) {
        _showSubscriptionSheet(e);
      } else {
        _showError(e.message);
      }
      return false;
    } catch (e) {
      if (!mounted) return false;
      // "Already enrolled" (409) or a lost answer: ask the server which.
      await _checkEnrollmentStatus();
      if (mounted && _isEnrolled) return true;
      if (mounted) _showError('Failed to enroll: $e');
      return false;
    } finally {
      if (mounted) setState(() => _isEnrolling = false);
    }
  }

  /// "Click here to join" for a student the class is free for but who has
  /// not registered: registers, then joins at once (no second step).
  Future<void> _registerThenJoin() async {
    if (_launchInFlight || _isJoiningZoom) return;
    final ok = await _enroll();
    if (!ok || !mounted || _session == null) return;
    final timing = sessionTiming(_session!, fetchedAt: _fetchedAt);
    if (timing.canJoin) {
      await _launchMeeting();
    } else {
      // Joining closed while registering (a class that just ended).
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("You're registered. ${timing.joinReason}")));
    }
  }

  bool _paymentFlowActive = false;

  /// One payment flow at a time: a second tap while the billing details
  /// load used to open a second address sheet.
  Future<void> _initiatePayment() async {
    if (_paymentFlowActive) return;
    _paymentFlowActive = true;
    try {
      await _runPaymentFlow();
    } finally {
      _paymentFlowActive = false;
    }
  }

  Future<void> _runPaymentFlow() async {
    if (_session == null) return;
    // Kept for the confirmation, which finishes even if the student leaves.
    final sessionId = widget.sessionId;
    final title = _session!.title;

    // iOS: redirect to web store to avoid Apple IAP requirement
    if (WebStoreLauncher.shouldUseWebStore) {
      WebStoreLauncher.openProductPage(
        context,
        productType: 'sessions',
        productId: widget.sessionId,
      );
      return;
    }

    // Show billing address bottom sheet before payment
    Address? savedAddress;
    try {
      final user = await UserService().getProfile();
      if (user.billingAddress != null && user.billingAddress!.isNotEmpty) {
        savedAddress = Address.fromJson(user.billingAddress!);
      }
    } catch (_) {}

    if (!mounted) return;

    final addressResult = await showAddressSheet(
      context,
      initialAddress: savedAddress,
      couponPurchaseType: 'session',
      couponProductId: widget.sessionId,
    );

    if (addressResult == null || !mounted) return;
    final billingAddress = addressResult['billing']!;
    final couponCode = addressResult['coupon_code'] as String?;
    final termsAccepted = addressResult['terms_accepted'] as bool?;

    setState(() => _isPurchasing = true);

    try {
      final paymentSession = await _purchaseService.initSession(
        widget.sessionId,
        billingAddress: billingAddress.toJson(),
        couponCode: couponCode,
        termsAccepted: termsAccepted,
      );

      if (!mounted) return;

      // The payment page opens on top: its own "Leave payment?" takes over.
      _paymentGuard.currentState?.closeQuestion();
      final result = await Navigator.of(context, rootNavigator: true).push<GatewayResponse>(
        MaterialPageRoute(
          builder: (context) => GatewayWidget(
            paymentSession: paymentSession,
            onPaymentComplete: (response) {
              Navigator.pop(context, response);
            },
            onCancel: () {
              Navigator.pop(context);
            },
          ),
          fullscreenDialog: true,
        ),
      );

      if (result != null) {
        if (result.isSuccess) {
          // Confirmed even if this page has gone meanwhile (a link replaced
          // the screens): a payment is never left unconfirmed.
          await _handlePaymentSuccess(result, sessionId: sessionId, title: title);
        } else if (!mounted) {
          return;
        } else if (result.isFailed) {
          _showError('Payment failed: ${result.errorMessage ?? "Unknown error"}');
        } else if (result.isCancelled) {
          _showInfo('Payment cancelled');
        }
      }
    } catch (e) {
      if (mounted) _showError('Error initiating payment: $e');
    } finally {
      if (mounted) setState(() => _isPurchasing = false);
    }
  }

  Future<void> _handlePaymentSuccess(
    GatewayResponse response, {
    required String sessionId,
    required String title,
  }) async {
    final messenger = _messenger;
    if (mounted) setState(() => _confirmingPayment = true);
    try {
      final verification = await _purchaseService.confirmSession(
        sessionId: sessionId,
        paymentSessionId: response.paymentSessionId!,
        paymentId: response.paymentId!,
        signature: response.signature,
      );

      // The answer is in: an open "Leave payment?" gives way to it.
      _paymentGuard.currentState?.closeQuestion();
      if (!mounted) {
        _tellAfterLeaving(messenger, confirmed: verification.success, title: title);
        return;
      }
      if (mounted) {
        if (verification.success) {
          await Future.wait([
            _checkAccessStatus(),
            _checkEnrollmentStatus(),
          ]);
          showAppDialog(context, message: Platform.isIOS ? 'You now have access. You can now join the session.' : 'Payment successful! You can now join the session.', type: AppDialogType.success);
        } else {
          _showError(Platform.isIOS ? 'Verification failed. Please contact support.' : 'Payment verification failed. Please contact support.');
        }
      }
    } catch (e) {
      _paymentGuard.currentState?.closeQuestion();
      if (mounted) {
        _showError('Error verifying payment: $e');
      } else {
        _tellAfterLeaving(messenger, confirmed: false, title: title);
      }
    } finally {
      if (mounted) setState(() => _confirmingPayment = false);
    }
  }

  /// The student left during the confirmation ("Leave" on "Leave payment?"):
  /// says how it ended on whatever screen they are on now.
  static void _tellAfterLeaving(ScaffoldMessengerState? messenger, {required bool confirmed, required String title}) {
    if (messenger == null || !messenger.mounted) return;
    final String text;
    if (confirmed) {
      text = Platform.isIOS ? 'You now have access to $title.' : 'Payment confirmed. You now have access to $title.';
    } else {
      text = Platform.isIOS
          ? 'We could not confirm your access to $title. Please contact support.'
          : 'We could not confirm your payment for $title. Please contact support.';
    }
    messenger.showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 8)));
  }

  void _showError(String message) {
    if (!mounted) return;
    showAppDialog(context, message: message.replaceAll('Exception: ', ''));
  }

  void _showInfo(String message) {
    if (!mounted) return;
    showAppDialog(context, message: message, type: AppDialogType.info);
  }

  Future<void> _launchMeeting() async {
    if (_session == null || _launchInFlight || _isJoiningZoom) return;
    setState(() => _launchInFlight = true);
    try {
      await _runLaunchMeeting();
    } finally {
      if (mounted) setState(() => _launchInFlight = false);
    }
  }

  Future<void> _runLaunchMeeting() async {
    if (_session == null) return;

    // iOS: re-check access right before joining in case user purchased
    // externally and state is stale.
    if (Platform.isIOS && !_hasAccess && !_isEnrolled) {
      setState(() => _isJoiningZoom = true);
      await Future.wait([
        _checkAccessStatus(),
        _checkEnrollmentStatus(),
      ]);
      if (mounted) setState(() => _isJoiningZoom = false);
    }

    if (_needsSubscription) {
      _showSubscriptionSheet();
      return;
    }

    if (!_hasAccess && !_isEnrolled) {
      showAppDialog(context, message: 'Please purchase or enroll in this session to join');
      return;
    }

    try {
      await _purchaseService.joinSession(widget.sessionId);

      if (_session!.platform.toLowerCase() == 'zoom') {
        await _joinZoomInApp();
      } else {
        if (mounted) {
          _showZoomErrorModal(
            ZoomJoinException(
              type: ZoomErrorType.unknown,
              message: 'Only Zoom meetings are supported in-app. Please contact support.',
            ),
          );
        }
      }
    } on SessionAccessException catch (e) {
      if (!mounted) return;
      if (e.subscriptionRequired) {
        _showSubscriptionSheet(e);
      } else {
        _showError(e.message);
      }
    } catch (e) {
      if (mounted) {
        // The server refused the join (e.g. no class right now; its message
        // names the next class) or could not be reached. Retry goes through
        // the server again, never straight into the meeting.
        _showZoomErrorModal(
          ZoomJoinException(
            type: ZoomErrorType.unknown,
            message: 'Failed to join meeting: ${e.toString().replaceAll('Exception: ', '')}',
          ),
          onRetry: _launchMeeting,
        );
        // The server knows the class times better than this screen's copy.
        _refreshQuietly();
      }
    }
  }

  Future<void> _joinZoomInApp({bool isRetry = false}) async {
    if (_isJoiningZoom) return;
    setState(() => _isJoiningZoom = true);

    // iOS safety: force-reset the joining flag after 45 seconds so the UI
    // never stays stuck on the spinner indefinitely.
    Timer? safetyTimer;
    if (Platform.isIOS) {
      safetyTimer = Timer(const Duration(seconds: 45), () {
        if (mounted && _isJoiningZoom) {
          setState(() => _isJoiningZoom = false);
          _showZoomErrorModal(
            ZoomJoinException(
              type: ZoomErrorType.timeout,
              message: 'Joining the meeting took too long. Please try again.',
            ),
          );
        }
      });
    }

    try {
      await _zoomService.joinMeeting(
        sessionId: widget.sessionId,
        displayName: 'PGME Student',
      );
    } on ZoomServerRefusedException catch (e) {
      // The server refused (class not open, no meeting, no access): say why.
      // No SDK reset or retry; that crashed MobileRTC on iOS.
      if (mounted) _showZoomErrorModal(e);
    } on ZoomJoinException catch (e) {
      // iOS: if first attempt fails, reset SDK and retry once
      if (Platform.isIOS && !isRetry) {
        safetyTimer?.cancel();
        debugPrint('Zoom join failed on iOS, resetting SDK and retrying...');
        await _zoomService.resetSDK();
        if (mounted) {
          setState(() => _isJoiningZoom = false);
          _joinZoomInApp(isRetry: true);
        }
        return;
      }
      if (mounted) {
        _showZoomErrorModal(e);
      }
    } catch (e) {
      // iOS: if first attempt fails with unknown error, reset and retry once
      if (Platform.isIOS && !isRetry) {
        safetyTimer?.cancel();
        debugPrint('Zoom join error on iOS, resetting SDK and retrying...');
        await _zoomService.resetSDK();
        if (mounted) {
          setState(() => _isJoiningZoom = false);
          _joinZoomInApp(isRetry: true);
        }
        return;
      }
      if (mounted) {
        _showZoomErrorModal(
          ZoomJoinException(
            type: ZoomErrorType.unknown,
            message: 'An unexpected error occurred while joining the meeting.',
            technicalDetails: e.toString(),
          ),
        );
      }
    } finally {
      safetyTimer?.cancel();
      if (mounted) setState(() => _isJoiningZoom = false);
    }
  }

  void _showZoomErrorModal(ZoomJoinException error, {VoidCallback? onRetry}) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (context) => _ZoomErrorDialog(
        error: error,
        onRetry: () {
          Navigator.of(context).pop();
          (onRetry ?? _joinZoomInApp)();
        },
        onCancel: () {
          Navigator.of(context).pop();
        },
      ),
    );
  }

  String _formatPlatformName(String platform) {
    switch (platform.toLowerCase()) {
      case 'zoom':
        return 'Zoom';
      case 'teams':
        return 'Microsoft Teams';
      case 'google_meet':
        return 'Google Meet';
      default:
        return platform;
    }
  }

  String _formatPrice(num price) {
    if (Platform.isIOS) return '';
    return formatInr(price.toInt());
  }

  /// "[label] - <price>", or just [label] where no price is shown (iOS):
  /// never a dangling " - ".
  String _labelWithPrice(String label, num price) {
    final text = _formatPrice(price);
    return text.isEmpty ? label : '$label - $text';
  }

  /// The session's state now (worked out on the spot before the first tick).
  SessionTiming get _now => _timing ?? sessionTiming(_session!, fetchedAt: _fetchedAt);

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;
    final themeProvider = Provider.of<ThemeProvider>(context);
    final isDark = themeProvider.isDarkMode;
    final backgroundColor = isDark ? AppColors.darkBackground : Colors.white;
    final textColor = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondaryTextColor = isDark ? AppColors.darkTextSecondary : const Color(0xFF666666);
    final cardBgColor = isDark ? AppColors.darkCardBackground : const Color(0xFFE4F4FF);
    final surfaceColor = isDark ? AppColors.darkSurface : Colors.white;
    final iconColor = isDark ? const Color(0xFF00BEFA) : const Color(0xFF2470E4);
    final buttonColor = isDark ? const Color(0xFF0047CF) : const Color(0xFF0000D1);

    // Back is held from Buy until the payment is confirmed or refused, like
    // the other checkouts; pressing it asks "Leave payment?" instead.
    return PaymentBackGuard(
      key: _paymentGuard,
      busy: _isPurchasing,
      confirming: _confirmingPayment,
      child: Scaffold(
        backgroundColor: backgroundColor,
        body: _isLoading
            ? SkeletonDetail(header: _buildHeader(topPadding, textColor))
            : _error != null
                ? Column(
                    children: [
                      _buildHeader(topPadding, textColor),
                      Expanded(child: _buildErrorState(textColor, iconColor)),
                    ],
                  )
                : _buildContent(
                    topPadding, isDark, backgroundColor, textColor,
                    secondaryTextColor, cardBgColor, surfaceColor, iconColor, buttonColor,
                  ),
      ),
    );
  }

  Widget _buildErrorState(Color textColor, Color iconColor) {
    return AppErrorState(
      message: _error ?? 'Failed to load session',
      onRetry: _loadSessionDetails,
      // Opened from a link to something gone or not visible: a way out.
      secondaryLabel: 'Go back',
      onSecondary: _goBack,
    );
  }

  /// The on-screen back: the same as Android's Back, so it asks the payment
  /// guard first (a plain `context.pop()` skipped it), then closes the page,
  /// or goes Home when nothing is under it (as before).
  void _goBack() => AppBack.back(context);

  /// The title bar, shared by the loading, error and loaded states. The
  /// arrow keeps its look and gets a 44 pt touch area and a "Back" label.
  Widget _buildHeader(double topPadding, Color textColor) {
    final isTablet = ResponsiveHelper.isTablet(context);
    return ScreenTitleBar(
      title: 'Session Details',
      onBack: _goBack,
      color: textColor,
      topInset: topPadding,
      horizontalPadding: isTablet ? ResponsiveHelper.horizontalPadding(context) : 16.0,
      fontSize: isTablet ? 26 : 20,
      arrowSize: isTablet ? 30 : 24,
    );
  }

  Widget _buildContent(
    double topPadding, bool isDark, Color backgroundColor, Color textColor,
    Color secondaryTextColor, Color cardBgColor, Color surfaceColor,
    Color iconColor, Color buttonColor,
  ) {
    final isTablet = ResponsiveHelper.isTablet(context);
    final hPadding = isTablet ? ResponsiveHelper.horizontalPadding(context) : 16.0;
    final isFree = _session?.isFree ?? true;
    final price = _session?.price ?? 0;

    return RefreshIndicator(
      onRefresh: _loadSessionDetails,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: ResponsiveHelper.getMaxContentWidth(context)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              _buildHeader(topPadding, textColor),

              // Session Info Box
              Padding(
                padding: EdgeInsets.symmetric(horizontal: hPadding),
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: cardBgColor,
                    borderRadius: BorderRadius.circular(isTablet ? 28 : 20),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      // Thumbnail
                      AspectRatio(
                        aspectRatio: 16 / 9,
                        child: _session?.thumbnailUrl != null
                            ? Image.network(
                                _session!.thumbnailUrl!,
                                width: double.infinity, height: double.infinity, fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => _buildThumbnailPlaceholder(surfaceColor, iconColor),
                              )
                            : _buildThumbnailPlaceholder(surfaceColor, iconColor),
                      ),
                      Padding(
                        padding: EdgeInsets.all(isTablet ? 24 : 16),
                        child: Column(
                          children: [
                            Opacity(
                              opacity: 0.5,
                              child: Text(
                                'LIVE SESSION',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                                  fontSize: isTablet ? 13 : 10, letterSpacing: 0.05, color: textColor,
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),

                            Text(
                              _session?.title ?? 'Loading...',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                                fontSize: isTablet ? 26 : 20, height: 1.2, letterSpacing: -0.5, color: textColor,
                              ),
                              maxLines: 2, overflow: TextOverflow.ellipsis,
                            ),
                            if (_session?.facultyName != null) ...[
                              const SizedBox(height: 9),

                              // Faculty
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Container(
                                    width: isTablet ? 32 : 24, height: isTablet ? 32 : 24,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: isDark ? AppColors.darkDivider : const Color(0xFFE0E0E0),
                                    ),
                                    child: ClipOval(
                                      child: _session?.facultyPhotoUrl != null
                                          ? Image.network(
                                              _session!.facultyPhotoUrl!,
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, __, ___) => Icon(Icons.person, size: 16, color: secondaryTextColor),
                                            )
                                          : Icon(Icons.person, size: 16, color: secondaryTextColor),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      _session!.facultyName!,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: 'Poppins', fontWeight: FontWeight.w400,
                                        fontSize: isTablet ? 17 : 14, color: textColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 16),

                            // Badges
                            Wrap(
                              spacing: 12, runSpacing: 8,
                              alignment: WrapAlignment.center,
                              children: [
                                // LIVE (the beam) only while the server says
                                // the class is live; otherwise what is true.
                                if (_session != null)
                                  SessionStatusBadge(
                                    timing: _now,
                                    uppercase: true,
                                    fontSize: isTablet ? 13 : 10,
                                    borderRadius: 41,
                                    padding: EdgeInsets.symmetric(
                                      horizontal: isTablet ? 16 : 12,
                                      vertical: 6,
                                    ),
                                  ),
                                if (_session?.isRepeating == true)
                                  _buildBadge('WEEKLY', iconColor, icon: Icons.repeat),
                                if (_session != null && _now.durationText.isNotEmpty)
                                  _buildBadge(
                                    _session!.isRepeating
                                        ? '${_now.durationText.toUpperCase()} A CLASS'
                                        : _now.durationText.toUpperCase(),
                                    iconColor,
                                  ),
                                if (_session?.includedForYou == true)
                                  _buildBadge('INCLUDED', Colors.green, icon: Icons.workspace_premium_outlined)
                                else if (_needsSubscription)
                                  _buildBadge('SUBSCRIBERS ONLY', iconColor, icon: Icons.lock)
                                else if (!isFree)
                                  _buildBadge(
                                    // iOS shows no prices: the badge still says why it is locked.
                                    _hasAccess
                                        ? 'PURCHASED'
                                        : (_formatPrice(price).isEmpty ? 'PAID' : _formatPrice(price)),
                                    _hasAccess ? Colors.green : Colors.orange,
                                    icon: _hasAccess ? Icons.check_circle : Icons.lock,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 24),

              // Pricing / Action Section
              _buildPricingSection(isDark, textColor, secondaryTextColor, surfaceColor, iconColor, buttonColor),

              const SizedBox(height: 24),

              // Description
              if (_session?.description != null && _session!.description!.isNotEmpty) ...[
                Padding(
                  padding: EdgeInsets.only(left: hPadding),
                  child: Text(
                    'About This Session',
                    style: TextStyle(
                      fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                      fontSize: isTablet ? 26 : 20, height: 1.0, letterSpacing: -0.5, color: textColor,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: hPadding),
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: cardBgColor,
                      borderRadius: BorderRadius.circular(isTablet ? 30 : 24),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(isTablet ? 28 : 20),
                      child: Text(
                        _session!.description!,
                        style: TextStyle(
                          fontFamily: 'Poppins', fontWeight: FontWeight.w400,
                          fontSize: isTablet ? 17 : 14, height: 1.5, color: textColor,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
              ],

              // Meeting Instructions
              Padding(
                padding: EdgeInsets.only(left: hPadding),
                child: Text(
                  'Meeting Instructions',
                  style: TextStyle(
                    fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                    fontSize: isTablet ? 26 : 20, height: 1.0, letterSpacing: -0.5, color: textColor,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: hPadding),
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: cardBgColor,
                    borderRadius: BorderRadius.circular(isTablet ? 30 : 24),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(isTablet ? 28 : 20),
                    child: Column(
                      children: [
                        _buildInstructionItem('Ensure your Student ID is visible in your profile name.', textColor, iconColor),
                        const SizedBox(height: 16),
                        _buildInstructionItem('Mute your microphone upon entry to avoid echo.', textColor, iconColor),
                        const SizedBox(height: 16),
                        _buildInstructionItem('Q&A session will follow the primary content.', textColor, iconColor),
                        const SizedBox(height: 16),
                        _buildInstructionItem('Recording will be available 24 hours after the session.', textColor, iconColor),
                      ],
                    ),
                  ),
                ),
              ),

              // Upcoming Sessions
              if (_upcomingSessions.isNotEmpty) ...[
                const SizedBox(height: 24),
                Padding(
                  padding: EdgeInsets.only(left: hPadding),
                  child: Text(
                    'Upcoming Sessions',
                    style: TextStyle(
                      fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                      fontSize: isTablet ? 26 : 20, height: 1.0, letterSpacing: -0.5, color: textColor,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                ...(_upcomingSessions.map((session) => Padding(
                  padding: EdgeInsets.symmetric(horizontal: hPadding, vertical: 4),
                  child: _buildUpcomingSessionCard(session, isDark, textColor, secondaryTextColor, cardBgColor, iconColor),
                ))),
              ],

              const SizedBox(height: 120),
            ],
          ),
        ),
      ),
      ),
    );
  }

  // ============================================================================
  // SESSION SCHEDULE SECTION
  // ============================================================================

  /// The schedule rows, in IST with "IST":
  /// - a weekly session: the schedule ("Every Wednesday, 7:00 PM to 9:00 PM
  ///   IST", with "May run until 10:00 PM IST" under it), the next class (or
  ///   the class on now), "Class 3 of 9", the class length and the run;
  /// - a programme entered as one long session (old data): its dates only;
  /// - any other session: the date and time and the length, as before but
  ///   in hours ("2 hours") instead of raw minutes.
  Widget _buildScheduleInfo(Color iconColor, Color textColor, Color secondaryTextColor) {
    if (_session == null) return const SizedBox.shrink();
    final t = _now;
    final rows = <Widget>[];
    void row(IconData icon, String label, String? value, {String? secondary}) {
      if (value == null || value.isEmpty) return;
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 12));
      rows.add(_buildScheduleRow(icon, label, value, iconColor, textColor, secondaryTextColor, secondary: secondary));
    }

    if (_session!.isRepeating) {
      row(Icons.repeat, 'Schedule', t.scheduleText ?? 'Weekly classes', secondary: t.overtimeText);
      final classLabel = switch (t.phase) {
        SessionPhase.live || SessionPhase.overtime => 'Class now',
        SessionPhase.completed || SessionPhase.seriesCompleted || SessionPhase.cancelled => 'Last class',
        _ => 'Next class',
      };
      row(Icons.event, classLabel, t.classTimeText ?? (t.phase == SessionPhase.betweenClasses ? 'To be confirmed' : null));
      row(Icons.format_list_numbered, 'Class', t.classCountText);
      row(Icons.schedule, 'Duration', t.durationText.isEmpty ? null : '${t.durationText} a class');
      row(Icons.date_range, 'Runs', t.dateRangeText);
    } else if (t.phase == SessionPhase.programme || t.dateRangeText != null) {
      row(Icons.date_range, 'Dates', t.dateRangeText ?? 'To be confirmed');
    } else {
      final start = t.classStart;
      final end = t.classEnd;
      row(Icons.calendar_today, 'Date & Time', start != null ? istWhen(start, now: t.now) : 'TBD');
      final window = start != null && end != null ? ' (${formatIstTime(start)} to ${istClock(end)})' : '';
      row(Icons.schedule, 'Duration', t.durationText.isEmpty ? null : '${t.durationText}$window',
          secondary: t.overtimeText);
    }
    row(Icons.videocam, 'Platform', _formatPlatformName(_session!.platform));

    return Column(children: rows);
  }

  Widget _buildScheduleRow(
    IconData icon, String label, String value,
    Color iconColor, Color textColor, Color secondaryTextColor, {String? secondary}
  ) {
    final isTablet = ResponsiveHelper.isTablet(context);
    return Row(
      crossAxisAlignment: secondary == null ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Icon(icon, size: isTablet ? 26 : 20, color: iconColor),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'Poppins', fontWeight: FontWeight.w400,
                  fontSize: isTablet ? 15 : 12, color: secondaryTextColor,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                  fontSize: isTablet ? 17 : 14, color: textColor,
                ),
              ),
              if (secondary != null) ...[
                const SizedBox(height: 2),
                Text(
                  secondary,
                  style: TextStyle(
                    fontFamily: 'Poppins', fontWeight: FontWeight.w400,
                    fontSize: isTablet ? 15 : 12, color: secondaryTextColor,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ============================================================================
  // PRICING SECTION
  // ============================================================================

  Widget _buildPricingSection(
    bool isDark, Color textColor, Color secondaryTextColor,
    Color surfaceColor, Color iconColor, Color buttonColor,
  ) {
    final isTablet = ResponsiveHelper.isTablet(context);
    final hPadding = isTablet ? ResponsiveHelper.horizontalPadding(context) : 16.0;
    final isFree = _session?.isFree ?? true;
    final isUserEnrolled = _isEnrolled;
    final hasUserAccess = _hasAccess;

    String sectionTitle;
    if (_needsSubscription) {
      sectionTitle = 'Who Can Join';
    } else if (isFree) {
      sectionTitle = isUserEnrolled ? 'Session Access' : (Platform.isIOS ? 'Access' : 'Enroll');
    } else {
      sectionTitle = hasUserAccess ? 'Session Access' : (Platform.isIOS ? 'Access' : 'Get Access');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(left: hPadding),
          child: Text(
            sectionTitle,
            style: TextStyle(
              fontFamily: 'Poppins', fontWeight: FontWeight.w500,
              fontSize: isTablet ? 26 : 20, height: 1.0, letterSpacing: -0.5, color: textColor,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPadding),
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: surfaceColor,
              borderRadius: BorderRadius.circular(isTablet ? 30 : 24),
              boxShadow: isDark
                  ? [BoxShadow(color: Colors.black.withValues(alpha: 0.3), blurRadius: 10, offset: const Offset(0, 6))]
                  : const [
                      BoxShadow(color: Color(0x4D000000), blurRadius: 3, offset: Offset(0, 2)),
                      BoxShadow(color: Color(0x26000000), blurRadius: 10, spreadRadius: 4, offset: Offset(0, 6)),
                    ],
            ),
            child: Padding(
              padding: EdgeInsets.all(isTablet ? 32 : 24),
              child: _buildPricingContent(isDark, textColor, secondaryTextColor, iconColor, buttonColor),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPricingContent(
    bool isDark, Color textColor, Color secondaryTextColor,
    Color iconColor, Color buttonColor,
  ) {
    final isFree = _session?.isFree ?? true;
    final isUserEnrolled = _isEnrolled;
    final hasUserAccess = _hasAccess;

    // Case 0: only package subscribers can join, and this student is not one
    if (_needsSubscription) {
      return _buildSubscriptionRequiredContent(textColor, secondaryTextColor, iconColor, buttonColor);
    }

    // Case 1: Free + Enrolled OR Paid + Purchased
    if ((isFree && isUserEnrolled) || (!isFree && hasUserAccess)) {
      return _buildAccessGrantedContent(isDark, textColor, secondaryTextColor, iconColor, buttonColor);
    }

    // Case 2: Free + Not Enrolled
    if (isFree && !isUserEnrolled) {
      return _buildFreeEnrollContent(isDark, textColor, secondaryTextColor, iconColor);
    }

    // Case 3: Paid + Not Purchased
    return _buildPaidContent(isDark, textColor, secondaryTextColor, iconColor);
  }

  Widget _buildAccessGrantedContent(
    bool isDark, Color textColor, Color secondaryTextColor,
    Color iconColor, Color buttonColor,
  ) {
    final isTablet = ResponsiveHelper.isTablet(context);
    final timing = _now;
    // Join now when joining is open (10 minutes before the class until it
    // closes, or whenever the server says so); otherwise disabled with why.
    final bool isButtonEnabled = timing.canJoin;
    final bool busy = _isJoiningZoom || _launchInFlight;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.green.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.green.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Icon(Icons.check_circle, color: Colors.green, size: isTablet ? 30 : 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _session?.isFree == true ? "You're Enrolled" : 'Access Granted',
                      style: TextStyle(
                        fontFamily: 'Poppins', fontWeight: FontWeight.w600,
                        fontSize: isTablet ? 17 : 14, color: textColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    if (_session?.includedForYou == true) ...[
                      Text(
                        'Included with your ${_session!.includedPackageName} subscription',
                        style: TextStyle(
                          fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                          fontSize: isTablet ? 15 : 12, color: Colors.green,
                        ),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      timing.joinReason,
                      style: TextStyle(
                        fontFamily: 'Poppins', fontWeight: FontWeight.w400,
                        fontSize: isTablet ? 15 : 12, color: secondaryTextColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        _buildScheduleInfo(iconColor, textColor, secondaryTextColor),
        const SizedBox(height: 24),

        Semantics(
          button: true,
          enabled: isButtonEnabled && !busy,
          label: busy ? 'Joining' : timing.joinLabel,
          excludeSemantics: true,
          child: GestureDetector(
            onTap: (isButtonEnabled && !busy) ? _launchMeeting : null,
            child: Container(
              width: double.infinity,
              height: isTablet ? 60 : 48,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: busy
                    ? Colors.grey
                    : (isButtonEnabled ? buttonColor : Colors.grey),
                borderRadius: BorderRadius.circular(isTablet ? 28 : 22),
              ),
              child: Center(
                child: busy
                    ? SizedBox(
                        width: isTablet ? 30 : 24, height: isTablet ? 30 : 24,
                        child: const CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation<Color>(Colors.white)),
                      )
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          timing.joinLabel,
                          maxLines: 1,
                          style: TextStyle(
                            fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                            fontSize: isTablet ? 20 : 16, height: 1.11, letterSpacing: 0.09, color: Colors.white,
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The disabled enroll/buy button's text once the session is over.
  Widget _closedLabel(bool isTablet) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          _now.joinLabel.toUpperCase(),
          maxLines: 1,
          style: TextStyle(
            fontFamily: 'Poppins', fontWeight: FontWeight.w500,
            fontSize: isTablet ? 20 : 16, height: 1.11, letterSpacing: 0.09, color: Colors.white,
          ),
        ),
      );

  Widget _buildFreeEnrollContent(
    bool isDark, Color textColor, Color secondaryTextColor, Color iconColor,
  ) {
    final isTablet = ResponsiveHelper.isTablet(context);
    // Enrolling stays open until the last class ends.
    final closed = _now.isOver;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: iconColor.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: iconColor.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Icon(Icons.card_giftcard, color: iconColor, size: isTablet ? 30 : 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _session?.includedForYou == true
                          ? 'Included with your ${_session!.includedPackageName} subscription'
                          : 'This session is free!',
                      style: TextStyle(
                        fontFamily: 'Poppins', fontWeight: FontWeight.w600,
                        fontSize: isTablet ? 17 : 14, color: textColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      closed
                          ? _now.joinReason
                          : (Platform.isIOS ? 'Register now to secure your spot' : 'Enroll now to secure your spot'),
                      style: TextStyle(
                        fontFamily: 'Poppins', fontWeight: FontWeight.w400,
                        fontSize: isTablet ? 15 : 12, color: secondaryTextColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        _buildScheduleInfo(iconColor, textColor, secondaryTextColor),
        const SizedBox(height: 24),

        GestureDetector(
          onTap: (closed || _isEnrolling) ? null : _enrollForFree,
          child: Container(
            width: double.infinity,
            height: isTablet ? 60 : 48,
            decoration: BoxDecoration(
              color: (closed || _isEnrolling) ? Colors.grey : Colors.green,
              borderRadius: BorderRadius.circular(isTablet ? 28 : 22),
            ),
            child: Center(
              child: closed
                  ? _closedLabel(isTablet)
                  : _isEnrolling
                  ? SizedBox(
                      width: isTablet ? 30 : 24, height: isTablet ? 30 : 24,
                      child: const CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation<Color>(Colors.white)),
                    )
                  : Text(
                      Platform.isIOS ? 'ACCESS FOR FREE' : 'ENROLL FOR FREE',
                      style: TextStyle(
                        fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                        fontSize: isTablet ? 20 : 16, height: 1.11, letterSpacing: 0.09, color: Colors.white,
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPaidContent(
    bool isDark, Color textColor, Color secondaryTextColor, Color iconColor,
  ) {
    final isTablet = ResponsiveHelper.isTablet(context);
    final price = _session?.price ?? 0;
    final compareAtPrice = _session?.compareAtPrice ?? _accessStatus?.compareAtPrice;
    // Buying stays open until the last class ends; after that (or once
    // cancelled) the button stays, disabled, and says why.
    final closed = _now.isOver;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // iOS shows no prices: no empty price line above the text.
        if (_formatPrice(price).isNotEmpty) ...[
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 12,
          children: [
            Text(
              _formatPrice(price),
              style: TextStyle(
                fontFamily: 'Poppins', fontWeight: FontWeight.w700,
                fontSize: isTablet ? 36 : 28, color: textColor,
              ),
            ),
            if (compareAtPrice != null && compareAtPrice > price) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  _formatPrice(compareAtPrice),
                  style: TextStyle(
                    fontFamily: 'Poppins', fontWeight: FontWeight.w400,
                    fontSize: isTablet ? 22 : 18, color: secondaryTextColor,
                    decoration: TextDecoration.lineThrough,
                    decorationColor: secondaryTextColor,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        ],

        Text(
          closed ? _now.joinReason : (Platform.isIOS ? 'Access this live session' : 'Get access to this live session'),
          style: TextStyle(
            fontFamily: 'Poppins', fontWeight: FontWeight.w400,
            fontSize: isTablet ? 17 : 14, color: secondaryTextColor,
          ),
        ),
        if (_session?.isFreeForSubscribers == true && _session?.includedForYou != true) ...[
          const SizedBox(height: 8),
          GestureDetector(
            onTap: () => openAccessPackage(context, _session?.accessPackageId),
            child: Row(
              children: [
                const Icon(Icons.workspace_premium_outlined, color: Colors.green, size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Free for ${_session!.accessPackageNames} subscribers',
                    style: TextStyle(
                      fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                      fontSize: isTablet ? 15 : 13, color: Colors.green,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),

        _buildScheduleInfo(iconColor, textColor, secondaryTextColor),
        const SizedBox(height: 24),

        GestureDetector(
          onTap: (closed || _isPurchasing || _isCheckingAccess) ? null : _initiatePayment,
          child: Container(
            width: double.infinity,
            height: isTablet ? 60 : 48,
            decoration: BoxDecoration(
              color: (closed || _isPurchasing || _isCheckingAccess) ? Colors.grey : Colors.orange,
              borderRadius: BorderRadius.circular(isTablet ? 28 : 22),
            ),
            child: Center(
              child: closed
                  ? _closedLabel(isTablet)
                  : (_isPurchasing || _isCheckingAccess)
                  ? SizedBox(
                      width: isTablet ? 30 : 24, height: isTablet ? 30 : 24,
                      child: const CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation<Color>(Colors.white)),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          WebStoreLauncher.shouldUseWebStore ? Icons.open_in_new : Icons.shopping_cart,
                          color: Colors.white, size: 20,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              WebStoreLauncher.shouldUseWebStore
                                  ? _labelWithPrice('GET ACCESS', price)
                                  : (Platform.isIOS ? 'LEARN MORE' : _labelWithPrice('BUY NOW', price)),
                              maxLines: 1,
                              style: TextStyle(
                                fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                                fontSize: isTablet ? 20 : 16, height: 1.11, letterSpacing: 0.09, color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ],
    );
  }

  /// Only package subscribers can join: names the package and opens it.
  Widget _buildSubscriptionRequiredContent(
    Color textColor, Color secondaryTextColor, Color iconColor, Color buttonColor,
  ) {
    final isTablet = ResponsiveHelper.isTablet(context);
    final names = _session?.accessPackageNames ?? 'package';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: iconColor.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: iconColor.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Icon(Icons.workspace_premium_outlined, color: iconColor, size: isTablet ? 30 : 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'For $names subscribers',
                      style: TextStyle(
                        fontFamily: 'Poppins', fontWeight: FontWeight.w600,
                        fontSize: isTablet ? 17 : 14, color: textColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Only subscribers of $names can register and join',
                      style: TextStyle(
                        fontFamily: 'Poppins', fontWeight: FontWeight.w400,
                        fontSize: isTablet ? 15 : 12, color: secondaryTextColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        _buildScheduleInfo(iconColor, textColor, secondaryTextColor),
        const SizedBox(height: 24),

        GestureDetector(
          onTap: () => openAccessPackage(context, _session?.accessPackageId),
          child: Container(
            width: double.infinity,
            height: isTablet ? 60 : 48,
            decoration: BoxDecoration(
              color: buttonColor,
              borderRadius: BorderRadius.circular(isTablet ? 28 : 22),
            ),
            child: Center(
              child: Text(
                'VIEW PACKAGE',
                style: TextStyle(
                  fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                  fontSize: isTablet ? 20 : 16, height: 1.11, letterSpacing: 0.09, color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ============================================================================
  // UPCOMING SESSIONS
  // ============================================================================

  Widget _buildUpcomingSessionCard(
    LiveSessionModel session, bool isDark, Color textColor,
    Color secondaryTextColor, Color cardBgColor, Color iconColor,
  ) {
    final isTablet = ResponsiveHelper.isTablet(context);
    return GestureDetector(
      onTap: () => context.push('/session/${session.sessionId}'),
      child: Container(
        padding: EdgeInsets.all(isTablet ? 18 : 12),
        decoration: BoxDecoration(
          color: cardBgColor,
          borderRadius: BorderRadius.circular(isTablet ? 22 : 16),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(isTablet ? 16 : 12),
              child: session.thumbnailUrl != null
                  ? Image.network(
                      session.thumbnailUrl!,
                      width: isTablet ? 80 : 60, height: isTablet ? 45 : 34, fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => _buildSmallPlaceholder(iconColor),
                    )
                  : _buildSmallPlaceholder(iconColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    session.title,
                    style: TextStyle(
                      fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                      fontSize: isTablet ? 17 : 14, color: textColor,
                    ),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                  ),
                  if (session.facultyName != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      session.facultyName!,
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Poppins', fontWeight: FontWeight.w400,
                        fontSize: isTablet ? 15 : 12, color: secondaryTextColor,
                      ),
                    ),
                  ],
                  const SizedBox(height: 2),
                  SessionTimingBuilder(
                    session: session,
                    fetchedAt: _upcomingFetchedAt,
                    builder: (context, timing) => Text(
                      timing.cardLine,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Poppins', fontWeight: FontWeight.w400,
                        fontSize: isTablet ? 14 : 11,
                        color: timing.showsLiveBeam ? const Color(0xFFE53935) : iconColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (session.isFree)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'FREE',
                  style: TextStyle(
                    fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                    fontSize: 10, color: Colors.green,
                  ),
                ),
              )
            else
              Text(
                _formatPrice(session.price),
                style: TextStyle(
                  fontFamily: 'Poppins', fontWeight: FontWeight.w600,
                  fontSize: 13, color: textColor,
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ============================================================================
  // SHARED WIDGETS
  // ============================================================================

  Widget _buildBadge(String text, Color color, {IconData? icon}) {
    final isTablet = ResponsiveHelper.isTablet(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: isTablet ? 16 : 12, vertical: 6),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(41),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null)
            Icon(icon, size: 12, color: Colors.white)
          else
            Container(
              width: isTablet ? 10 : 8, height: isTablet ? 10 : 8,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
            ),
          const SizedBox(width: 6),
          Text(
            text,
            style: TextStyle(
              fontFamily: 'Poppins', fontWeight: FontWeight.w500,
              fontSize: isTablet ? 13 : 10, color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildThumbnailPlaceholder(Color surfaceColor, Color iconColor) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Icon(Icons.play_circle_outline, size: 50, color: iconColor),
    );
  }

  Widget _buildSmallPlaceholder(Color iconColor) {
    final isTablet = ResponsiveHelper.isTablet(context);
    return Container(
      width: isTablet ? 80 : 60, height: isTablet ? 45 : 34,
      decoration: BoxDecoration(
        color: iconColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(isTablet ? 16 : 12),
      ),
      child: Icon(Icons.play_circle_outline, size: 28, color: iconColor),
    );
  }

  Widget _buildInstructionItem(String text, Color textColor, Color iconColor) {
    final isTablet = ResponsiveHelper.isTablet(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.check_circle_outline, size: isTablet ? 26 : 20, color: iconColor),
        const SizedBox(width: 12),
        Expanded(
          child: Opacity(
            opacity: 0.7,
            child: Text(
              text,
              style: TextStyle(
                fontFamily: 'Poppins', fontWeight: FontWeight.w500,
                fontSize: isTablet ? 17 : 14, height: 1.43, letterSpacing: -0.5, color: textColor,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Custom error dialog for Zoom SDK failures
class _ZoomErrorDialog extends StatelessWidget {
  final ZoomJoinException error;
  final VoidCallback onRetry;
  final VoidCallback onCancel;

  const _ZoomErrorDialog({
    required this.error,
    required this.onRetry,
    required this.onCancel,
  });

  IconData _getErrorIcon() {
    switch (error.type) {
      case ZoomErrorType.hostNotJoined:
        return Icons.hourglass_empty;
      case ZoomErrorType.networkError:
        return Icons.wifi_off;
      case ZoomErrorType.timeout:
        return Icons.access_time;
      case ZoomErrorType.meetingEnded:
        return Icons.event_busy;
      default:
        return Icons.error_outline;
    }
  }

  Color _getErrorColor() {
    switch (error.type) {
      case ZoomErrorType.hostNotJoined:
        return Colors.orange;
      case ZoomErrorType.networkError:
        return Colors.red;
      case ZoomErrorType.timeout:
        return Colors.amber;
      case ZoomErrorType.meetingEnded:
        return Colors.grey;
      default:
        return AppColors.error;
    }
  }

  String _getErrorTitle() {
    switch (error.type) {
      case ZoomErrorType.hostNotJoined:
        return 'Waiting for Host';
      case ZoomErrorType.networkError:
        return 'Connection Error';
      case ZoomErrorType.timeout:
        return 'Connection Timeout';
      case ZoomErrorType.meetingEnded:
        return 'Meeting Ended';
      case ZoomErrorType.authenticationFailed:
        return 'Authentication Failed';
      case ZoomErrorType.joinFailed:
        return 'Failed to Join';
      default:
        return 'Unable to Join Meeting';
    }
  }

  bool _shouldShowRetry() {
    // Don't show retry for meeting ended
    return error.type != ZoomErrorType.meetingEnded;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isTablet = ResponsiveHelper.isTablet(context);
    final errorColor = _getErrorColor();

    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurface : Colors.white,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Error Icon
            Container(
              width: isTablet ? 100 : 80,
              height: isTablet ? 100 : 80,
              decoration: BoxDecoration(
                color: errorColor.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                _getErrorIcon(),
                size: isTablet ? 50 : 40,
                color: errorColor,
              ),
            ),
            const SizedBox(height: 20),

            // Error Title
            Text(
              _getErrorTitle(),
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: isTablet ? 26 : 20,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : AppColors.textPrimary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),

            // Error Message
            Text(
              error.message,
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: isTablet ? 17 : 14,
                color: isDark ? Colors.white70 : Colors.black54,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),

            // Action Buttons
            Row(
              children: [
                // Cancel Button
                Expanded(
                  child: OutlinedButton(
                    onPressed: onCancel,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      side: BorderSide(
                        color: isDark ? Colors.white30 : Colors.black26,
                      ),
                    ),
                    child: Text(
                      'Cancel',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                  ),
                ),

                if (_shouldShowRetry()) ...[
                  const SizedBox(width: 12),

                  // Retry Button
                  Expanded(
                    child: ElevatedButton(
                      onPressed: onRetry,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: errorColor,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 0,
                      ),
                      child: const Text(
                        'Retry',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
