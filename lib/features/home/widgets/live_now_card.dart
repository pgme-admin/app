import 'dart:async';
import 'dart:io' show Platform;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:pgme/features/home/logic/for_you_plan.dart' show isDrawableImageUrl;
import 'package:pgme/features/home/logic/live_now.dart';
import 'package:pgme/features/home/providers/dashboard_provider.dart';
import 'package:pgme/features/home/widgets/home_ui.dart';
import 'package:pgme/features/sessions/session_cta.dart' show SessionSeat;

/// Keeps the Live now answer current while the home screen is open:
/// re-evaluates every 30 seconds (countdown, class end), refetches when a
/// class boundary passes (10 minutes before, start, normal end, joining
/// closes), every 5 minutes, and when the app comes back to the foreground.
/// Pull to refresh refetches through the dashboard.
class LiveNowScope extends StatefulWidget {
  final Widget child;

  const LiveNowScope({super.key, required this.child});

  /// The state for the screen below (nothing when there is no scope).
  static LiveNowState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_LiveNowInherited>()?.state ?? LiveNowState.none;

  /// The time the state was decided for (server time when known).
  static DateTime nowOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_LiveNowInherited>()?.now ?? DateTime.now().toUtc();

  @override
  State<LiveNowScope> createState() => _LiveNowScopeState();
}

class _LiveNowScopeState extends State<LiveNowScope> with WidgetsBindingObserver {
  static const _tickEvery = Duration(seconds: 30);
  static const _softRefreshTicks = 10; // 10 x 30 s = 5 minutes
  static const _minRefetchGap = Duration(seconds: 15);
  // While only the server can settle the state (a class should have started,
  // may be running over), ask again this often: as the session page does.
  static const _serverCheckEvery = Duration(minutes: 2);

  Timer? _ticker;
  Timer? _boundaryTimer;
  DateTime? _boundaryScheduledFor;
  DateTime? _lastRefetch;
  DateTime? _lastServerCheck;
  int _ticks = 0;
  String _lastSignature = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = Timer.periodic(_tickEvery, (_) => _tick());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _boundaryTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      // A class may have started or ended while the app was in the
      // background: re-evaluate at once, then refetch.
      if (mounted) setState(() {});
      _refetch(force: true);
    }
  }

  void _tick() {
    if (!mounted) return;
    _ticks++;
    final provider = context.read<DashboardProvider>();
    final state = resolveLiveNow(provider.liveSessions, provider.serverNow);
    final now = DateTime.now();
    final checkDue = state.needsServerCheck &&
        (_lastServerCheck == null || now.difference(_lastServerCheck!) >= _serverCheckEvery);
    if (checkDue) _lastServerCheck = now;
    if (checkDue || state.signature != _lastSignature || _ticks % _softRefreshTicks == 0) {
      _refetch();
    }
    setState(() {});
  }

  void _refetch({bool force = false}) {
    if (!mounted) return;
    final now = DateTime.now();
    final last = _lastRefetch;
    if (!force && last != null && now.difference(last) < _minRefetchGap) return;
    _lastRefetch = now;
    context.read<DashboardProvider>().refreshLiveSessions();
  }

  void _scheduleBoundary(DateTime? boundary, DateTime now) {
    if (boundary == _boundaryScheduledFor) return;
    _boundaryScheduledFor = boundary;
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    if (boundary == null) return;
    // A second after the boundary, so the server agrees it has passed.
    final wait = boundary.difference(now) + const Duration(seconds: 1);
    if (wait > const Duration(hours: 6)) return; // the ticker covers it
    _boundaryTimer = Timer(wait.isNegative ? Duration.zero : wait, () {
      if (!mounted) return;
      _boundaryScheduledFor = null;
      setState(() {});
      _refetch(force: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<DashboardProvider>();
    final now = provider.serverNow;
    final state = resolveLiveNow(provider.liveSessions, now);
    _lastSignature = state.signature;
    _scheduleBoundary(state.nextBoundary, now);
    return _LiveNowInherited(state: state, now: now, child: widget.child);
  }
}

class _LiveNowInherited extends InheritedWidget {
  final LiveNowState state;
  final DateTime now;

  const _LiveNowInherited({required this.state, required this.now, required super.child});

  // Rebuilt at most every 30 s (and on new data): the countdown text must
  // follow the clock, not only changes of state.
  @override
  bool updateShouldNotify(_LiveNowInherited old) => true;
}

/// The fixed hero card shown while a class is live or about to start. Not a
/// carousel slide: it stays put, and its one big button joins.
class LiveNowCard extends StatefulWidget {
  final LiveNowState state;
  final DateTime now;
  final bool isDark;

  /// Null: the platform the app runs on.
  final bool? isIOS;

  /// Null: `context.push(route)`.
  final void Function(String route)? onOpen;

  const LiveNowCard({
    super.key,
    required this.state,
    required this.now,
    required this.isDark,
    this.isIOS,
    this.onOpen,
  });

  @override
  State<LiveNowCard> createState() => _LiveNowCardState();
}

class _LiveNowCardState extends State<LiveNowCard> {
  final _guard = HomeTapGuard();

  void _open(HomeLiveSession e) {
    if (!_guard.allow()) return;
    homeHaptic();
    final route = liveNowRoute(e);
    final open = widget.onOpen;
    if (open != null) {
      open(route);
      return;
    }
    DashboardProvider? provider;
    try {
      provider = context.read<DashboardProvider>();
    } catch (_) {
      // No home above (a test): nothing to refresh.
    }
    // Back from the session page (registered, bought, joined): the card's
    // words follow at once instead of at the next 30 s tick.
    context.push(route).whenComplete(() {
      if (mounted) provider?.refreshLiveSessions();
    });
  }

  @override
  Widget build(BuildContext context) {
    final primary = widget.state.primary;
    if (primary == null) return const SizedBox.shrink();
    final isIOS = widget.isIOS ?? Platform.isIOS;
    final e = primary.entry;
    final s = e.session;
    final pad = HomeTokens.cardPadding(context);
    final radius = HomeTokens.heroRadius(context);
    const onCard = Colors.white;
    final soft = Colors.white.withValues(alpha: 0.78);
    final faint = Colors.white.withValues(alpha: 0.62);
    final cta = liveNowCtaLabel(s, isIOS: isIOS, reasonCode: e.accessReasonCode);
    final status = liveNowStatusLine(primary, widget.now);
    // "Every Wednesday, 7:00 PM to 9:00 PM IST  |  Class 3 of 8": the shared
    // session texts (always with IST), else what the server sent.
    final scheduleText = primary.timing.scheduleText ?? e.scheduleLabel;
    final classText = primary.timing.classCountText ?? e.classLine;
    final scheduleBits = [
      if (scheduleText != null) scheduleText,
      if (classText != null) classText,
    ];
    final others = widget.state.others;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: HomeTokens.gutter(context)),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: widget.isDark
                ? const [Color(0xFF0B1030), Color(0xFF151C55)]
                : const [HomeTokens.ink, Color(0xFF1A1F7A)],
          ),
          border: Border.all(
            color: (primary.showsBeam ? HomeTokens.liveRed : HomeTokens.sky)
                .withValues(alpha: widget.isDark ? 0.45 : 0.30),
          ),
          boxShadow: widget.isDark
              ? const []
              : [
                  BoxShadow(
                    color: HomeTokens.cobalt.withValues(alpha: 0.22),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
        ),
        child: Padding(
          padding: EdgeInsets.all(pad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Beam (only on the server's live signal) or a quiet chip.
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (primary.showsBeam)
                    const LiveBeam()
                  else
                    _QuietChip(label: _chipLabel(primary.phase)),
                  Text(status, style: HomeTokens.caption(context, soft)),
                ],
              ),
              SizedBox(height: pad * 0.75),
              Semantics(
                header: true,
                child: Text(
                  s.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: HomeTokens.cardTitle(context, onCard).copyWith(fontSize: _titleSize(context)),
                ),
              ),
              if (scheduleBits.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  scheduleBits.join('  |  '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: HomeTokens.caption(context, faint, weight: FontWeight.w400),
                ),
              ],
              if ((s.facultyName ?? '').trim().isNotEmpty) ...[
                SizedBox(height: pad * 0.75),
                _FacultyRow(
                  name: s.facultyName!.trim(),
                  photoUrl: s.facultyPhotoUrl,
                  detail: s.facultySpecialization,
                ),
              ],
              SizedBox(height: pad),
              // Full width on phones; capped on tablets and in landscape.
              Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: _JoinButton(
                    label: cta,
                    // A camera when the tap joins; a sign-up mark when it
                    // opens the page to pay or get the package first.
                    icon: (e.seat == SessionSeat.pay || e.seat == SessionSeat.needsPackage)
                        ? Icons.how_to_reg_rounded
                        : Icons.videocam_rounded,
                    semanticLabel: '$cta, ${s.title}',
                    onTap: () => _open(e),
                  ),
                ),
              ),
              for (final other in others.take(2)) ...[
                const SizedBox(height: 12),
                Divider(height: 1, color: Colors.white.withValues(alpha: 0.12)),
                _AlsoRow(
                  item: other,
                  now: widget.now,
                  onTap: () => _open(other.entry),
                ),
              ],
              if (others.length > 2) ...[
                const SizedBox(height: 4),
                Text(
                  '${others.length - 2} more ${others.length - 2 == 1 ? 'class' : 'classes'} on now',
                  style: HomeTokens.caption(context, faint, weight: FontWeight.w400),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  double _titleSize(BuildContext context) => MediaQuery.of(context).size.shortestSide >= 600 ? 24 : 19;

  static String _chipLabel(LiveNowPhase p) {
    switch (p) {
      case LiveNowPhase.startingSoon:
        return 'Starting soon';
      case LiveNowPhase.startedAwaitingSignal:
        return 'Class time';
      case LiveNowPhase.overtimeBuffer:
        return 'Over time';
      case LiveNowPhase.live:
        return 'Live';
    }
  }
}

/// Red LIVE pill with a pulsing dot. Static when the system asks for
/// reduced motion.
class LiveBeam extends StatefulWidget {
  const LiveBeam({super.key});

  @override
  State<LiveBeam> createState() => _LiveBeamState();
}

class _LiveBeamState extends State<LiveBeam> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (HomeTokens.animate(context)) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
      _pulse.value = 1;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fs = MediaQuery.of(context).size.shortestSide >= 600 ? 13.0 : 11.0;
    return Semantics(
      label: 'Live now',
      excludeSemantics: true,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: fs * 0.8, vertical: fs * 0.35),
        decoration: BoxDecoration(
          color: HomeTokens.liveRed,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FadeTransition(
              opacity: Tween<double>(begin: 0.3, end: 1).animate(_pulse),
              child: Container(
                width: fs * 0.7,
                height: fs * 0.7,
                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              ),
            ),
            SizedBox(width: fs * 0.45),
            Text(
              'LIVE',
              style: TextStyle(
                fontFamily: 'Poppins',
                fontWeight: FontWeight.w700,
                fontSize: fs,
                height: 1.2,
                letterSpacing: 0.8,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuietChip extends StatelessWidget {
  final String label;
  const _QuietChip({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: HomeTokens.sky.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: HomeTokens.sky.withValues(alpha: 0.45)),
      ),
      child: Text(label, style: HomeTokens.caption(context, Colors.white, weight: FontWeight.w600)),
    );
  }
}

class _FacultyRow extends StatelessWidget {
  final String name;
  final String? photoUrl;
  final String? detail;

  const _FacultyRow({required this.name, this.photoUrl, this.detail});

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size.shortestSide >= 600 ? 44.0 : 36.0;
    final initials = name
        .replaceAll(RegExp(r'^(dr\.?|prof\.?)\s+', caseSensitive: false), '')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      color: HomeTokens.sky.withValues(alpha: 0.25),
      child: Text(initials.isEmpty ? '?' : initials,
          style: HomeTokens.caption(context, Colors.white, weight: FontWeight.w600)),
    );
    final d = detail?.trim();
    return Row(
      children: [
        ExcludeSemantics(
          child: ClipOval(
            child: SizedBox(
              width: size,
              height: size,
              child: isDrawableImageUrl(photoUrl)
                  ? CachedNetworkImage(
                      imageUrl: photoUrl!.trim(),
                      width: size,
                      height: size,
                      fit: BoxFit.cover,
                      placeholder: (_, __) => fallback,
                      errorWidget: (_, __, ___) => fallback,
                    )
                  : fallback,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HomeTokens.body(context, Colors.white, weight: FontWeight.w500)),
              if (d != null && d.isNotEmpty)
                Text(d,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HomeTokens.caption(context, Colors.white.withValues(alpha: 0.62), weight: FontWeight.w400)),
            ],
          ),
        ),
      ],
    );
  }
}

class _JoinButton extends StatelessWidget {
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;
  final IconData icon;

  const _JoinButton({
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    this.icon = Icons.videocam_rounded,
  });

  @override
  Widget build(BuildContext context) {
    final tablet = MediaQuery.of(context).size.shortestSide >= 600;
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(HomeTokens.controlRadius),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(HomeTokens.controlRadius),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: tablet ? 60 : 52, minWidth: double.infinity),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: HomeTokens.cobalt, size: tablet ? 26 : 22),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontWeight: FontWeight.w600,
                        fontSize: tablet ? 19 : 16,
                        height: 1.25,
                        color: HomeTokens.cobalt,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AlsoRow extends StatelessWidget {
  final LiveNowItem item;
  final DateTime now;
  final VoidCallback onTap;

  const _AlsoRow({required this.item, required this.now, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final lead = item.phase == LiveNowPhase.startingSoon
        ? 'Also starting soon'
        : (item.showsBeam ? 'Also live now' : 'Also on now');
    return Semantics(
      button: true,
      label: '$lead: ${item.entry.session.title}',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: item.showsBeam ? HomeTokens.liveRed : HomeTokens.sky,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(lead,
                          style: HomeTokens.caption(context, Colors.white.withValues(alpha: 0.62), weight: FontWeight.w400)),
                      Text(
                        item.entry.session.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: HomeTokens.body(context, Colors.white, weight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.chevron_right_rounded, color: Colors.white.withValues(alpha: 0.8)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
