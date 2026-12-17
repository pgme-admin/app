import 'package:flutter/material.dart';
import 'package:pgme/core/widgets/app_back_button.dart';
import 'package:pgme/core/widgets/app_dialog.dart';

/// Holds Back while a payment runs (from setting it up until the server has
/// confirmed or refused it) on every checkout: session detail, package
/// access, book checkout and workshop detail. It never traps the student:
/// Back (the on-screen button through [AppBack.back], Android's Back and
/// predictive back) asks "Leave payment?" in the app's dialog style, and
/// Leave goes. A payment that went through keeps being confirmed after the
/// student leaves, and [tellAfterLeaving] says how it ended.
///
/// Written by appsessions for session detail (round 6) and moved here from
/// features/sessions/widgets (which re-exports it) once all checkouts used
/// it.
///
/// While [busy], the route's PopScope says no, so Flutter turns the iOS edge
/// swipe off by itself and it cannot skip the question.
///
/// The payment page itself (GatewayWidget) sits above this screen and asks
/// its own "Leave payment?"; this guard covers the moments before it opens
/// and after it closes, while the payment is being confirmed.
class PaymentBackGuard extends StatefulWidget {
  const PaymentBackGuard({
    super.key,
    required this.busy,
    required this.child,
    this.confirming = false,
    this.onLeave,
    this.startingText,
  });

  /// A payment is being set up, made or confirmed.
  final bool busy;

  /// The payment went through and the server is confirming it.
  final bool confirming;

  final Widget child;

  /// Where Leave goes; [AppBack.leave] by default.
  final void Function(BuildContext context)? onLeave;

  /// The question's text while the payment is set up, for a screen other
  /// than a session (see [startingMessageFor]); [startingMessage] when null.
  final String? startingText;

  /// The question's text while the payment is set up (nothing charged yet).
  static const String startingMessage =
      'Your payment is still being set up and nothing has been charged. '
      'If you leave now, you can start again from this session later.';

  /// [startingMessage] for another checkout: where the student can start
  /// again from, e.g. 'this package', 'your cart', 'this workshop'.
  static String startingMessageFor(String place) =>
      'Your payment is still being set up and nothing has been charged. '
      'If you leave now, you can start again from $place later.';

  /// Tells how a payment confirmed after the student left ended, on
  /// whatever screen they are on now. [messenger] is the app-wide one, kept
  /// while the checkout was still on screen.
  static void tellAfterLeaving(ScaffoldMessengerState? messenger, String text) {
    if (messenger == null || !messenger.mounted) return;
    messenger.showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 8)));
  }

  /// After the payment page returned a payment that went through: asks the
  /// server to confirm it exactly once ([verify] is called once), whether or
  /// not the checkout is still on screen. The student may have chosen Leave
  /// on "Leave payment?", or a link or notification may have replaced the
  /// screens while the payment page was open; either way the payment is
  /// confirmed now, not left to the webhook.
  ///
  /// * Still on screen ([onScreen]): returns the server's answer for the
  ///   checkout's own handling (its success screen or error dialog); a
  ///   failure is rethrown to the checkout's catch.
  /// * Gone: says how it ended in a SnackBar ([tellAfterLeaving] with
  ///   [afterLeavingText] and the app-wide [messenger] kept while the
  ///   checkout was on screen), runs [onConfirmedAfterLeaving] when it was
  ///   confirmed, and returns null. No BuildContext is used.
  ///
  /// An open "Leave payment?" ([guard]) is closed when the answer is in.
  static Future<T?> confirmPaid<T>({
    required Future<T> Function() verify,
    required bool Function(T answer) confirmed,
    required bool Function() onScreen,
    required ScaffoldMessengerState? messenger,
    required String Function(bool confirmed) afterLeavingText,
    PaymentBackGuardState? Function()? guard,
    void Function()? onConfirmedAfterLeaving,
  }) async {
    final T answer;
    try {
      answer = await verify();
    } catch (_) {
      guard?.call()?.closeQuestion();
      if (onScreen()) rethrow;
      tellAfterLeaving(messenger, afterLeavingText(false));
      return null;
    }
    guard?.call()?.closeQuestion();
    if (onScreen()) return answer;
    final ok = confirmed(answer);
    tellAfterLeaving(messenger, afterLeavingText(ok));
    if (ok) onConfirmedAfterLeaving?.call();
    return null;
  }

  /// The question's text while a payment that went through is confirmed.
  static const String confirmingMessage =
      'Your payment went through and is being confirmed. Stay to see the result. '
      'If you leave, it is still confirmed, and a message tells you when it is done.';

  @override
  State<PaymentBackGuard> createState() => PaymentBackGuardState();
}

class PaymentBackGuardState extends State<PaymentBackGuard> {
  bool _asking = false;
  bool _closedByResult = false;

  /// "Leave payment?" is on screen.
  bool get isAsking => _asking;

  /// Closes an open "Leave payment?" without leaving: the payment moved on
  /// (the payment page is about to open, or the result is in) and its own
  /// message comes next. Does nothing when the question is not open.
  void closeQuestion() {
    if (!_asking || !mounted) return;
    _closedByResult = true;
    _asking = false;
    Navigator.of(context, rootNavigator: true).pop();
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    _closedByResult = false;
    var leave = false;
    await showAppDialog(
      context,
      title: 'Leave payment?',
      message: widget.confirming
          ? PaymentBackGuard.confirmingMessage
          : widget.startingText ?? PaymentBackGuard.startingMessage,
      type: AppDialogType.warning,
      actionLabel: 'Leave',
      buttonText: 'Stay',
      onAction: () => leave = true,
    );
    final closedByResult = _closedByResult;
    _asking = false;
    if (!leave || closedByResult || !mounted) return;
    final onLeave = widget.onLeave;
    if (onLeave != null) {
      onLeave(context);
    } else {
      AppBack.leave(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !widget.busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.busy) _ask();
      },
      child: widget.child,
    );
  }
}
