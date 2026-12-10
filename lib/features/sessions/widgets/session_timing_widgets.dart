import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pgme/core/models/live_session_model.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/widgets/live_label.dart';
import 'package:pgme/features/sessions/server_clock.dart';
import 'package:pgme/features/sessions/session_schedule.dart';

/// Rebuilds [builder] with a session's [SessionTiming] whenever what it shows
/// changes: at a class boundary, every minute of a countdown, when the app
/// comes back to the foreground. It never rebuilds on a tick that changes
/// nothing. Cards and banners use it; the session page keeps its own timer.
class SessionTimingBuilder extends StatefulWidget {
  final LiveSessionModel session;

  /// When [session] was fetched (on [ServerClock]); see [sessionTiming].
  final DateTime? fetchedAt;

  final Widget Function(BuildContext context, SessionTiming timing) builder;

  const SessionTimingBuilder({super.key, required this.session, this.fetchedAt, required this.builder});

  @override
  State<SessionTimingBuilder> createState() => _SessionTimingBuilderState();
}

class _SessionTimingBuilderState extends State<SessionTimingBuilder> with WidgetsBindingObserver {
  late SessionTiming _timing;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    ServerClock.attach(ApiService().dio);
    WidgetsBinding.instance.addObserver(this);
    _timing = _compute();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant SessionTimingBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session) || oldWidget.fetchedAt != widget.fetchedAt) {
      _timing = _compute();
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _tick();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  SessionTiming _compute() => sessionTiming(widget.session, fetchedAt: widget.fetchedAt);

  void _tick() {
    if (!mounted) return;
    final next = _compute();
    if (next.signature != _timing.signature) {
      setState(() => _timing = next);
    } else {
      _timing = next;
    }
    _schedule();
  }

  /// Next wake-up: every second during a countdown, else the next boundary,
  /// at most 30 seconds away (the clock may be changed by hand).
  void _schedule() {
    _timer?.cancel();
    _timer = Timer(timingTickDelay(_timing), _tick);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _timing);
}

/// How long until [timing] should be worked out again.
Duration timingTickDelay(SessionTiming timing) {
  if (timing.isCountingDown) return const Duration(seconds: 1);
  final next = timing.nextChangeAt;
  var delay = next == null ? const Duration(seconds: 30) : next.difference(timing.now) + const Duration(milliseconds: 250);
  if (delay < const Duration(seconds: 1)) delay = const Duration(seconds: 1);
  if (delay > const Duration(seconds: 30)) delay = const Duration(seconds: 30);
  return delay;
}

/// The status pill on a session: the pulsing LIVE beam only while the server
/// says the class is live; otherwise what is true ("Starts in 7 min",
/// "Upcoming", "Overtime", "Scheduled", "Completed", "Cancelled"), never
/// the word LIVE.
class SessionStatusBadge extends StatelessWidget {
  final SessionTiming timing;
  final double fontSize;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool uppercase;

  const SessionStatusBadge({
    super.key,
    required this.timing,
    this.fontSize = 10,
    this.borderRadius = 6,
    this.padding,
    this.uppercase = false,
  });

  static const _blue = Color(0xFF2470E4);
  static const _grey = Color(0xFF6B7280);
  static const _red = Color(0xFFB91C1C);
  static const _amber = Color(0xFFB45309);

  @override
  Widget build(BuildContext context) {
    if (timing.showsLiveBeam) {
      return Semantics(
        label: timing.isRunningOver ? 'Live, running over time' : 'Live now',
        excludeSemantics: true,
        child: LiveLabel(isLive: true, fontSize: fontSize, borderRadius: borderRadius, padding: padding),
      );
    }
    final Color color;
    switch (timing.phase) {
      case SessionPhase.completed:
      case SessionPhase.seriesCompleted:
        color = _grey;
        break;
      case SessionPhase.cancelled:
        color = _red;
        break;
      case SessionPhase.overtime:
        color = _amber;
        break;
      default:
        color = _blue;
    }
    final text = uppercase ? timing.badgeText.toUpperCase() : timing.badgeText;
    return Container(
      padding: padding ?? EdgeInsets.symmetric(horizontal: fontSize * 0.85, vertical: fontSize * 0.32),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(borderRadius)),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: 'Poppins',
          fontWeight: FontWeight.w600,
          fontSize: fontSize,
          color: Colors.white,
          letterSpacing: uppercase ? 0.5 : 0,
        ),
      ),
    );
  }
}
