/// What a Home button for a live session says, and what one tap does
/// (Aviraj, 28 Nov: "click here, it directly enters the session").
///
/// One place for the Live now card, the promo carousel's session banners and
/// the session page's `?join=1` / `?register=1` handling, so the words and
/// the behaviour never drift apart. The access rules are the round 4 ones
/// (`sessionAccess.service` on the backend; `LiveSessionModel.accessMode`,
/// `includedForYou`, `isFree`, `price`, and `SessionAccessStatus` here).
library;

import 'package:pgme/core/models/live_session_model.dart';
import 'package:pgme/core/models/session_access_model.dart';
import 'package:pgme/features/sessions/session_schedule.dart';

/// The client's words (28 Nov meeting).
const String kClickToJoin = 'Click here to join';
const String kClickToRegister = 'Click here to register';

/// A banner that is not about a session, or whose state is not known yet.
const String kViewDetails = 'View Details';

/// iOS sells nothing in the app (App Store rule): the session page's own
/// iOS words for a paid seat and for a package-only session.
const String kIosPaidSession = 'Get access';

/// A package-only session on iOS, for a student who is not a subscriber.
/// It read "View package", which made a live session look like a package
/// (Aviraj, 28 Nov 2026). The button opens the session page, which says who
/// can join and links the package from there.
const String kIosPackageSession = kViewDetails;

/// Where this student stands with one session, as far as joining goes.
enum SessionSeat {
  /// Can join with no further step: a paid seat they bought, or a free
  /// session they are registered for.
  ready,

  /// Free for this student (a free session, or one included with their
  /// package): registering costs nothing and takes one tap.
  free,

  /// Must buy a seat first. The app never charges without the student's own
  /// tap on the session page.
  pay,

  /// Only subscribers of a package can register and join, and this student
  /// is not one.
  needsPackage,
}

/// The seat from the session page's own answers: the same rules as its
/// buttons (Who Can Join / Enroll / Get Access / Join now).
SessionSeat seatFor(LiveSessionModel s, {SessionAccessStatus? access, bool enrolled = false}) {
  if (s.needsSubscription && !(access?.hasAccess ?? false)) return SessionSeat.needsPackage;
  if (s.isFree) return enrolled ? SessionSeat.ready : SessionSeat.free;
  final hasAccess = access?.hasAccess ?? s.isFree;
  return hasAccess ? SessionSeat.ready : SessionSeat.pay;
}

/// The seat from a session list entry (Home), which says nothing about
/// registration. [reasonCode] is the list's `access_reason_code` for a
/// signed-in student (FREE, INCLUDED, PURCHASED, PAYMENT_REQUIRED,
/// SUBSCRIPTION_REQUIRED); older servers do not send it, and the session's
/// own fields decide.
SessionSeat seatFromListing(LiveSessionModel s, {String? reasonCode}) {
  switch (reasonCode) {
    case 'SUBSCRIPTION_REQUIRED':
      return SessionSeat.needsPackage;
    case 'PAYMENT_REQUIRED':
      return SessionSeat.pay;
    case 'FREE':
    case 'INCLUDED':
    case 'PURCHASED':
    case 'ADMIN_ADDED':
      // As the session page decides: a free session still wants a
      // registration, a paid one they may join is ready.
      return s.isFree ? SessionSeat.free : SessionSeat.ready;
  }
  if (s.needsSubscription) return SessionSeat.needsPackage;
  final paid = !s.includedForYou && !s.isFree && s.price > 0;
  return paid ? SessionSeat.pay : SessionSeat.free;
}

enum SessionCtaKind {
  /// Opens the session page and joins at once (registering first when that
  /// is free).
  join,

  /// Opens the session page to register: free ones register at once, paid
  /// or package-only ones show how (never an automatic charge).
  register,

  /// Opens the session page, nothing more.
  details,
}

class SessionCta {
  final SessionCtaKind kind;
  final String label;
  final String route;

  const SessionCta(this.kind, this.label, this.route);

  @override
  String toString() => 'SessionCta($kind, $label, $route)';
}

String sessionPageRoute(String sessionId, {SessionOpenIntent intent = SessionOpenIntent.none}) {
  final base = '/session/${Uri.encodeComponent(sessionId)}';
  switch (intent) {
    case SessionOpenIntent.join:
      return '$base?join=1';
    case SessionOpenIntent.register:
      return '$base?register=1';
    case SessionOpenIntent.none:
      return base;
  }
}

/// The words for a seat that needs registering. Free registration says
/// "Click here to register" on both platforms; anything that costs money
/// uses the session page's iOS words there (no price, no "Buy").
String registerLabel(SessionSeat seat, {required bool isIOS}) {
  if (!isIOS) return kClickToRegister;
  switch (seat) {
    case SessionSeat.pay:
      return kIosPaidSession;
    case SessionSeat.needsPackage:
      return kIosPackageSession;
    case SessionSeat.ready:
    case SessionSeat.free:
      return kClickToRegister;
  }
}

/// The button while joining is open (the Live now card shows only then).
String joinWindowLabel(SessionSeat seat, {required bool isIOS}) {
  switch (seat) {
    case SessionSeat.ready:
    case SessionSeat.free:
      return kClickToJoin;
    case SessionSeat.pay:
    case SessionSeat.needsPackage:
      return registerLabel(seat, isIOS: isIOS);
  }
}

/// What a Home button for this session says and opens.
///
/// * [seat] null: not known yet (the banner shows "View Details" until it is).
/// * [registered]: for a free seat before the class, whether the student is
///   already registered (null: not known, which reads "View Details").
///
/// While joining is open (10 minutes before the start until joining closes,
/// [SessionTiming.canJoin]): "Click here to join" when it is free for this
/// student, else "Click here to register" (iOS: the page's words), both
/// opening the page with `?join=1`, which joins, registers then joins, or
/// shows the buy or package action.
///
/// Before the class: "Click here to register" while the student is not
/// registered (`?register=1`); "View Details" once they are.
///
/// Over, cancelled, or an old programme without class times: "View Details".
SessionCta sessionCta({
  required String sessionId,
  required SessionTiming timing,
  required SessionSeat? seat,
  bool? registered,
  required bool isIOS,
}) {
  final details = SessionCta(SessionCtaKind.details, kViewDetails, sessionPageRoute(sessionId));
  if (seat == null || timing.isOver || timing.phase == SessionPhase.programme) return details;
  if (timing.canJoin) {
    final label = joinWindowLabel(seat, isIOS: isIOS);
    final kind = (seat == SessionSeat.ready || seat == SessionSeat.free)
        ? SessionCtaKind.join
        : SessionCtaKind.register;
    return SessionCta(kind, label, sessionPageRoute(sessionId, intent: SessionOpenIntent.join));
  }
  switch (seat) {
    case SessionSeat.ready:
      return details;
    case SessionSeat.free:
      if (registered != false) return details;
      return SessionCta(SessionCtaKind.register, kClickToRegister,
          sessionPageRoute(sessionId, intent: SessionOpenIntent.register));
    case SessionSeat.pay:
    case SessionSeat.needsPackage:
      return SessionCta(SessionCtaKind.register, registerLabel(seat, isIOS: isIOS),
          sessionPageRoute(sessionId, intent: SessionOpenIntent.register));
  }
}

// ---------------------------------------------------------------------------
// The session page, opened from such a button
// ---------------------------------------------------------------------------

/// Why the session page was opened: `?join=1` (a join button) or
/// `?register=1` (a register button).
enum SessionOpenIntent { none, join, register }

SessionOpenIntent openIntentOf(Map<String, String> query) {
  if (query['join'] == '1') return SessionOpenIntent.join;
  if (query['register'] == '1') return SessionOpenIntent.register;
  return SessionOpenIntent.none;
}

/// What the session page does, once, after its answers are in.
enum SessionOpenStep {
  /// Start joining (the student may join now).
  join,

  /// Register (free for this student), then join at once.
  registerThenJoin,

  /// Register (free for this student); joining is not open, or was not asked.
  register,

  /// Do nothing on its own; say why (pay, package, not open, over).
  explain,
}

/// [registrationClosed]: the session is over or cancelled (the page's
/// enroll button is disabled then too).
SessionOpenStep decideOpenStep({
  required SessionOpenIntent intent,
  required bool joinOpen,
  required SessionSeat seat,
  required bool registrationClosed,
}) {
  switch (intent) {
    case SessionOpenIntent.none:
      return SessionOpenStep.explain;
    case SessionOpenIntent.join:
      if (joinOpen && seat == SessionSeat.ready) return SessionOpenStep.join;
      if (joinOpen && seat == SessionSeat.free && !registrationClosed) {
        return SessionOpenStep.registerThenJoin;
      }
      return SessionOpenStep.explain;
    case SessionOpenIntent.register:
      if (seat == SessionSeat.free && !registrationClosed) return SessionOpenStep.register;
      return SessionOpenStep.explain;
  }
}
