/// Promo carousel banners that open a live session (Aviraj, 28 Nov: they
/// lose "View Details" and say "Click here to register" before the class
/// and "Click here to join" once it has started).
///
/// This file finds the session behind a banner's link and loads what the
/// button needs: the session (from the list Home already has, else one
/// small fetch), whether it is free, paid or package-only for this student,
/// and whether they are registered. The carousel draws "View Details" until
/// that is known, so its first paint never waits.
library;

import 'package:flutter/foundation.dart';
import 'package:pgme/core/models/live_session_model.dart';
import 'package:pgme/core/models/session_access_model.dart';
import 'package:pgme/core/routes/deep_links.dart';
import 'package:pgme/core/services/dashboard_service.dart';
import 'package:pgme/core/services/session_access_service.dart';
import 'package:pgme/features/home/logic/live_now.dart';
import 'package:pgme/features/sessions/server_clock.dart';
import 'package:pgme/features/sessions/session_cta.dart';
import 'package:pgme/features/sessions/session_schedule.dart';

/// The live session a banner opens, or null.
///
/// * App links `/session/<id>`, with or without a query (`?join=1`). The
///   backend builds these for "Live session" banners; an admin may also
///   type one.
/// * Web store links `https://<store>/sessions/<id>`, which the app opens as
///   the same screen (DeepLinks).
///
/// `/series-sessions/<id>` lists a whole series, not one session: it keeps
/// "View Details", as does every other link.
String? bannerSessionId({String? linkType, String? linkUrl}) {
  final raw = linkUrl?.trim();
  if (raw == null || raw.isEmpty || linkType == null || linkType == 'none') return null;
  final uri = Uri.tryParse(raw);
  if (uri == null) return null;
  String path;
  if (DeepLinks.isWebLink(uri)) {
    final target = DeepLinks.resolve(uri);
    if (target is! DeepLinkRoute) return null;
    path = Uri.tryParse(target.location)?.path ?? '';
  } else {
    path = uri.path;
  }
  final parts = path.split('/').where((p) => p.isNotEmpty).toList();
  if (parts.length != 2 || parts[0] != 'session') return null;
  final id = Uri.decodeComponent(parts[1]).trim();
  return id.isEmpty ? null : id;
}

/// What a session banner's button needs.
@immutable
class BannerSessionInfo {
  final LiveSessionModel session;

  /// When [session] arrived (server clock): see [sessionTiming].
  final DateTime? fetchedAt;

  final SessionSeat seat;

  /// For a free seat: registered or not; null when the answer did not come.
  /// For a paid seat: whether they bought it.
  final bool? registered;

  const BannerSessionInfo({
    required this.session,
    required this.seat,
    this.fetchedAt,
    this.registered,
  });

  /// The button now.
  SessionCta ctaAt({required bool isIOS, DateTime? now}) => sessionCta(
        sessionId: session.sessionId,
        timing: sessionTiming(session, now: now, fetchedAt: fetchedAt),
        seat: seat,
        registered: registered,
        isIOS: isIOS,
      );
}

/// Loads [id] for a banner. [known]: the same session from the list Home
/// already loaded (no extra fetch for it). Asks the same questions as the
/// session page (access unless it is free for everyone; registration for a
/// free seat), so both always agree. Null when the session cannot be loaded
/// (the banner then keeps "View Details").
Future<BannerSessionInfo?> loadBannerSession(
  String id, {
  HomeLiveSession? known,
  DashboardService? sessions,
  SessionAccessService? access,
}) async {
  final dashboard = sessions ?? DashboardService();
  final accessService = access ?? SessionAccessService();
  LiveSessionModel session;
  DateTime? fetchedAt;
  try {
    if (known != null) {
      session = known.session;
      fetchedAt = known.fetchedAt;
    } else {
      session = await dashboard.getSessionDetails(id);
      fetchedAt = ServerClock.now();
    }
  } catch (e) {
    debugPrint('Banner session $id could not be loaded: $e');
    return null;
  }

  SessionAccessStatus? status;
  if (!session.isFree || session.hasAccessRule) {
    try {
      status = await accessService.checkSessionAccess(id);
    } catch (_) {
      // Unknown: the session's own fields decide, the page settles it.
    }
  }

  bool? enrolled;
  if (session.isFree) {
    try {
      final answer = await accessService.checkEnrollmentStatus(id);
      // The server answers `is_enrolled: null` (not false) when the student
      // has no enrollment (`enrollment && ...` in enrollment.service). A
      // successful answer that is not true means "not registered".
      enrolled = answer['is_enrolled'] == true;
    } catch (_) {
      // Unknown: before the class the banner keeps "View Details".
    }
  }

  final seat = seatFor(session, access: status, enrolled: enrolled == true);
  return BannerSessionInfo(
    session: session,
    fetchedAt: fetchedAt,
    seat: seat,
    registered: session.isFree ? enrolled : seat == SessionSeat.ready,
  );
}
