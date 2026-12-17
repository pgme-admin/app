import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Android Back for every screen inside the app's ShellRoute (the tabs and
/// the screens that hide the bottom nav: PDF/EPUB reader, profile,
/// downloads...).
///
///  * A page pushed on top can be popped: go_router pops it (and that page's
///    own PopScope, e.g. the PDF reader closing its search bar, still runs).
///  * Nothing to pop: the page's own PopScope is asked first, as on any other
///    screen (Theory/Practical step back to their landing page, a form asks
///    before dropping changes). go_router never asks it when nothing can pop.
///  * Then, on a screen other than Home: go to Home.
///  * Home with nothing to pop: leave the app (unchanged; there is no "press
///    Back again to exit").
///
/// Two separate problems made this necessary:
///  * go_router 13's popRoute returns false when nothing can pop without
///    asking any PopScope, so the old handler inside AppScaffold never ran and
///    Back on a non-Home tab closed the app.
///  * With predictive back (`enableOnBackInvokedCallback="true"`), Android
///    only sends Back to Flutter while some route says it handles it. The
///    hidden-nav screens had no PopScope at shell level, so on Android 13+
///    Back there sent the app to the background instead of going back.
///    The `PopScope(canPop: false)` here keeps Back in Flutter on every screen.
///
/// This is the only BackButtonListener in the shell: a listener on a page
/// keeps priority while other pages are pushed over it, and used to swallow
/// Back meant for them (Theory tab, then a lecture: Back changed the hidden
/// Theory page instead of closing the lecture).
class ShellBackHandler extends StatelessWidget {
  final bool isHome;
  final Widget child;

  /// The shell's own navigator (AppRouter.shellNavigatorKey).
  final GlobalKey<NavigatorState>? shellNavigatorKey;

  const ShellBackHandler({
    super.key,
    required this.isHome,
    required this.child,
    this.shellNavigatorKey,
  });

  /// Asks the only page in the shell (nothing under it) to handle Back
  /// through its PopScope. True when it did.
  Future<bool> _askPage() async {
    final shell = shellNavigatorKey?.currentState;
    if (shell == null || shell.canPop()) return false;
    return shell.maybePop();
  }

  /// Returns true when Back was handled here.
  Future<bool> _handleBack(BuildContext context) async {
    final router = GoRouter.of(context);
    if (router.canPop()) return false; // go_router pops the top page
    if (await _askPage()) return true;
    if (!context.mounted) return true;
    if (!isHome) {
      context.go('/home');
      return true;
    }
    return false; // Home: let the app close
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // Only reached when the root navigator itself is asked to pop this
        // shell (it was opened over another page).
        if (await _askPage()) return;
        if (!context.mounted) return;
        final router = GoRouter.of(context);
        if (router.canPop()) {
          router.pop();
        } else if (!isHome) {
          context.go('/home');
        }
      },
      child: BackButtonListener(
        onBackButtonPressed: () => _handleBack(context),
        child: child,
      ),
    );
  }
}
