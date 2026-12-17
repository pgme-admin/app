import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/widgets/app_dialog.dart';
import 'package:pgme/core/widgets/tappable.dart';
import 'package:pgme/features/auth/providers/auth_provider.dart';

/// The app's one back button: the iOS-style chevron on every screen, the same
/// on Android and iOS (owner's choice, 28 Nov: "uniform back navigation").
///
/// Look:
/// * [glyph] at [glyphSize] (22) inside a [defaultBoxSize] (24) box, so it
///   takes the place of the old 24 pt arrows without moving a title. 22, not
///   24: the chevron fills more of its box than the old arrow did, so at 22
///   it already stands about 18 pt tall (the old 24 pt arrow was 16 pt),
///   close to the iOS navigation bar chevron, and does not outweigh a 20 pt
///   title. One size on phones and tablets, as on iPadOS.
/// * A touch area of at least [minTouchTarget] (44 pt), grown around the box
///   without moving anything (see [Tappable] for how far it can grow), "Back"
///   for TalkBack and VoiceOver, and a "Back" tooltip on long press.
/// * The theme's ink colour (black, or white in dark mode) unless [color] is
///   given, e.g. white over a video, a photo or the blue sign-in header.
///
/// Pressing it does what Android's Back does on the same screen
/// ([AppBack.back]); [onPressed] replaces that for screens with steps of
/// their own. Either way a second press while the screen is still moving is
/// ignored (see [AppBack.press]).
class AppBackButton extends StatelessWidget {
  const AppBackButton({
    super.key,
    this.onPressed,
    this.color,
    this.boxSize = defaultBoxSize,
    this.height,
    this.semanticLabel = 'Back',
    this.tooltip = 'Back',
  });

  /// The only back glyph in the app. test/back_glyph_scan_test.dart fails
  /// when another one appears in lib/core or lib/features.
  static const IconData glyph = Icons.arrow_back_ios_new_rounded;
  static const double glyphSize = 22;
  static const double defaultBoxSize = 24;
  static const double minTouchTarget = 44;

  /// Runs instead of [AppBack.back], e.g. going back one step inside a
  /// screen. Pressing twice quickly still runs it once.
  final VoidCallback? onPressed;

  /// Glyph colour; the theme's ink when null.
  final Color? color;

  /// The box the glyph is centred in (its layout size). Grows to fill a
  /// slot with tight constraints, such as an AppBar's leading slot.
  final double boxSize;

  /// Layout height when it differs from [boxSize]: headers that used to
  /// hold a 44 pt tile or circle keep their height (and the full height as
  /// touch area) with the plain glyph.
  final double? height;

  final String semanticLabel;

  /// Long-press hint; null for none.
  final String? tooltip;

  /// Ink of the screen headers: black, or white in dark mode.
  static Color inkOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? AppColors.darkTextPrimary
          : AppColors.textPrimary;

  @override
  Widget build(BuildContext context) {
    Widget icon = SizedBox(
      width: boxSize,
      height: height ?? boxSize,
      child: Center(
        child: Icon(glyph, size: glyphSize, color: color ?? inkOf(context)),
      ),
    );
    final hint = tooltip;
    if (hint != null) {
      // Inside the Tappable: HitSlop has to stay the outermost render box,
      // or touches in the grown area would be turned away (see Tappable).
      icon = Tooltip(message: hint, excludeFromSemantics: true, child: icon);
    }
    return Tappable(
      onTap: () => AppBack.press(context, onPressed),
      semanticLabel: semanticLabel,
      excludeChildSemantics: true,
      minTargetSize: minTouchTarget,
      child: icon,
    );
  }
}

/// Back navigation shared by the on-screen [AppBackButton], the screens' own
/// PopScope guards and the routes (see app_router.dart, app_page.dart and
/// shell_back_handler.dart), so the button, Android's Back (button, gesture,
/// predictive back) and the iOS edge swipe end up in the same place.
abstract final class AppBack {
  /// A press this soon after the previous one is ignored. Longer than the
  /// slowest page transition (iOS, 500 ms): while a page slides away it lets
  /// touches through to the page under it, whose back button sits in the
  /// same spot, so a quick double tap used to close two screens.
  static const Duration repeatGuard = Duration(milliseconds: 600);

  static final Stopwatch _sinceLastPress = Stopwatch();

  static bool get _tooSoon =>
      _sinceLastPress.isRunning && _sinceLastPress.elapsed < repeatGuard;

  /// An on-screen back press: [custom] when given, otherwise [back].
  /// Ignored when the screen is covered (a sheet or dialog on top), is
  /// already leaving, or within [repeatGuard] of the previous press.
  static void press(BuildContext context, [VoidCallback? custom]) {
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    if (_tooSoon) return;
    _sinceLastPress
      ..reset()
      ..start();
    if (custom != null) {
      custom();
    } else {
      back(context);
    }
  }

  /// Forgets the last press, so the next one is not taken for a double tap.
  @visibleForTesting
  static void debugResetRepeatGuard() {
    _sinceLastPress
      ..stop()
      ..reset();
  }

  /// What Android's Back does on the screen [context] is in:
  /// * the screen's own PopScope is asked first (a step back inside the
  ///   screen, a "Discard changes?" question, leaving full screen);
  /// * then the screen closes, back to the one under it;
  /// * with nothing under it (opened from a link or a notification, or after
  ///   a purchase replaced the stack) it goes to [rootLocation] instead of
  ///   leaving a blank screen or closing the app.
  static Future<void> back(BuildContext context) async {
    final navigator = Navigator.maybeOf(context);
    if (navigator != null && await navigator.maybePop()) return;
    if (!context.mounted) return;
    leave(context);
  }

  /// Closes the screen [context] is in without asking its PopScope again:
  /// for a guard that has already asked (or has nothing to ask). Goes to
  /// [rootLocation] when nothing is under the screen.
  static void leave(BuildContext context) {
    final route = ModalRoute.of(context);
    final navigator = Navigator.maybeOf(context);
    if (navigator != null &&
        (route == null || route.isCurrent) &&
        navigator.canPop()) {
      navigator.pop();
      return;
    }
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    // Nothing under the screen in its own navigator; one level up (the tab
    // shell opened over another page) may still have a page to return to.
    if (router.canPop()) {
      router.pop();
      return;
    }
    router.go(rootLocation(context));
  }

  /// Goes to [rootLocation].
  static void goRoot(BuildContext context) {
    GoRouter.maybeOf(context)?.go(rootLocation(context));
  }

  /// "Discard changes?" in the app's dialog style. True when the student
  /// chooses to leave; tapping outside or "Keep Editing" stays.
  static Future<bool> confirmDiscard(
    BuildContext context, {
    String message = 'What you entered on this screen has not been saved.',
  }) async {
    var discard = false;
    await showAppDialog(
      context,
      title: 'Discard changes?',
      message: message,
      type: AppDialogType.warning,
      actionLabel: 'Discard',
      buttonText: 'Keep Editing',
      onAction: () => discard = true,
    );
    return discard;
  }

  /// Where Back lands when nothing is under a screen: Home for a signed-in
  /// student, otherwise the step the splash screen would send them to
  /// (sign-in, the other-device question, subject selection).
  static String rootLocation(BuildContext context) {
    try {
      final auth = Provider.of<AuthProvider>(context, listen: false);
      if (!auth.isAuthenticated) return '/login';
      if (auth.hasMultipleSessions) return '/multiple-logins';
      if (!auth.onboardingCompleted) return '/subject-selection';
    } catch (_) {
      // No AuthProvider above this context (widget tests): Home.
    }
    return '/home';
  }
}

/// Asks "Discard changes?" before a screen with unsaved input closes, the
/// same for the on-screen back button, Android's Back (button, gesture,
/// predictive back) and the iOS swipe (which Flutter turns off while there
/// is something to lose, so it can never skip the question).
///
/// * [hasChanges] is read when Back is pressed, and again whenever
///   [listenable] (the form's text controllers) changes, so typing alone
///   arms the guard without a rebuild of the screen.
/// * [onLeave] is where leaving goes; [AppBack.leave] by default.
/// * [interceptAlways]: Back is always handled here, even with nothing to
///   lose, for a screen whose Back is not a plain pop (sign-up goes to the
///   phone number screen).
class UnsavedChangesGuard extends StatelessWidget {
  const UnsavedChangesGuard({
    super.key,
    required this.hasChanges,
    required this.child,
    this.listenable,
    this.onLeave,
    this.interceptAlways = false,
    this.message,
  });

  final bool Function() hasChanges;
  final Widget child;
  final Listenable? listenable;
  final void Function(BuildContext context)? onLeave;
  final bool interceptAlways;

  /// Body of the question; a general line when null.
  final String? message;

  Future<void> _onBlocked(BuildContext context) async {
    if (hasChanges()) {
      final text = message;
      final discard = text == null
          ? await AppBack.confirmDiscard(context)
          : await AppBack.confirmDiscard(context, message: text);
      if (!discard || !context.mounted) return;
    }
    final leave = onLeave;
    if (leave != null) {
      leave(context);
    } else {
      AppBack.leave(context);
    }
  }

  Widget _scope(BuildContext context, Widget child) => PopScope(
        canPop: !interceptAlways && !hasChanges(),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _onBlocked(context);
        },
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final changes = listenable;
    if (changes == null) return _scope(context, child);
    return ListenableBuilder(
      listenable: changes,
      builder: (context, child) => _scope(context, child!),
      child: child,
    );
  }
}
