import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';

import 'package:pgme/core/widgets/app_back_button.dart';

/// How a page arrives.
enum AppTransition {
  /// Slides in from the right: an ordinary screen pushed on top.
  slide,

  /// Slides up from the bottom: a full-screen task (plan choice, video, map).
  slideUp,

  /// Fades in: roots (splash, onboarding, Home) and end-of-flow screens.
  fade,
}

/// What Back does on a page outside the tab shell when nothing is under it
/// (opened from a link or a notification, or after a purchase replaced the
/// stack). The tab shell has its own handler (ShellBackHandler).
enum AloneBack {
  /// Back is left alone: sign-in and onboarding roots, where leaving the
  /// app is right.
  none,

  /// Back goes Home (see [AppBack.rootLocation]) instead of closing the app;
  /// a PopScope of the page's own that holds Back still comes first (see
  /// [AloneBackScope]).
  goRoot,
}

/// The page every route in app_router.dart builds.
///
/// * **Android:** exactly the transitions the app had (go_router's
///   [CustomTransitionPage], 300 ms).
/// * **iOS, [AppTransition.slide]:** the native iOS push, with the edge
///   swipe back (a plain CustomTransitionPage has none), unless
///   [iosSwipeBack] is false. Flutter also turns the swipe off by itself
///   while the page has a PopScope with `canPop: false` (unsaved changes,
///   steps inside the page), so a guard can never be swiped past.
/// * **iOS, [AppTransition.slideUp] and [AppTransition.fade]:** unchanged and
///   without a swipe (a page that slides up is closed from its own button,
///   as on iOS).
class AppPage<T> extends CustomTransitionPage<T> {
  AppPage({
    required LocalKey super.key,
    required Widget child,
    this.transition = AppTransition.slide,
    this.iosSwipeBack = true,
    this.aloneBack = AloneBack.none,
    super.name,
  }) : super(
          child: aloneBack == AloneBack.none
              ? child
              : AloneBackScope(child: child),
          transitionsBuilder: _transitions[transition]!,
        );

  final AppTransition transition;

  /// iOS only: whether a swipe from the left edge goes back. Off where the
  /// swipe would fight the page's own horizontal gestures (page turns in
  /// the readers) or must not close it (an active payment, full-screen video).
  final bool iosSwipeBack;

  final AloneBack aloneBack;

  /// iOS uses the native push for slide pages. Overridable in tests through
  /// `debugDefaultTargetPlatformOverride`.
  bool get _cupertino =>
      transition == AppTransition.slide &&
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Route<T> createRoute(BuildContext context) =>
      _cupertino ? _CupertinoSwipeRoute<T>(this) : super.createRoute(context);

  static final Map<AppTransition, RouteTransitionsBuilder> _transitions = {
    AppTransition.slide: (context, animation, secondaryAnimation, child) =>
        SlideTransition(
          position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
              .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        ),
    AppTransition.slideUp: (context, animation, secondaryAnimation, child) =>
        SlideTransition(
          position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
              .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        ),
    AppTransition.fade: (context, animation, secondaryAnimation, child) =>
        FadeTransition(opacity: animation, child: child),
  };
}

/// The iOS route of a slide [AppPage]: the native push transition and back
/// swipe ([CupertinoRouteTransitionMixin]), with the swipe switchable per page.
class _CupertinoSwipeRoute<T> extends PageRoute<T>
    with CupertinoRouteTransitionMixin<T> {
  _CupertinoSwipeRoute(AppPage<T> page) : super(settings: page);

  AppPage<T> get _page => settings as AppPage<T>;

  @override
  Widget buildContent(BuildContext context) => _page.child;

  @override
  String? get title => null;

  @override
  bool get maintainState => _page.maintainState;

  @override
  bool get fullscreenDialog => false;

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      CupertinoPageTransition.delegatedTransition;

  @override
  bool get popGestureEnabled => _page.iosSwipeBack && super.popGestureEnabled;

  @override
  String get debugLabel => '${super.debugLabel}(${_page.name})';
}

/// Back for a page outside the tab shell that has nothing under it: goes to
/// [AppBack.rootLocation] instead of closing the app (Android) or leaving
/// nothing to go back to (the on-screen button).
///
/// Two parts, both needed:
/// * a pop entry (what PopScope registers) that holds the pop only while the
///   page is alone. It keeps Android's Back inside the app (with predictive
///   back, Android only hands Back to Flutter while some route says it will
///   handle it), and the on-screen [AppBackButton] reaches it through
///   `maybePop`;
/// * a BackButtonListener, because go_router does not ask a page's PopScope
///   when nothing can pop: it reports "not handled" and Android closes the
///   app. The listener asks the page (`maybePop`), so every PopScope on it
///   runs.
///
/// When another PopScope on the page also holds the pop (a step back inside
/// the page, "Discard changes?", leaving full-screen video, a purchase being
/// confirmed), that one decides and this does nothing; such guards end with
/// [AppBack.leave], which goes Home itself when nothing is under the page.
class AloneBackScope extends StatefulWidget {
  const AloneBackScope({super.key, required this.child});

  final Widget child;

  @override
  State<AloneBackScope> createState() => _AloneBackScopeState();
}

class _AloneBackScopeState extends State<AloneBackScope> {
  late final _AlonePopEntry _entry = _AlonePopEntry(_onPopBlocked);
  ModalRoute<dynamic>? _route;

  /// The page is current and nothing is under it.
  bool get _alone {
    final route = _route;
    return route != null && route.isCurrent && !route.canPop;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Also a dependency on canPop, so this runs again when a page is pushed
    // under or over this one.
    ModalRoute.canPopOf(context);
    final route = ModalRoute.of(context);
    if (route != _route) {
      _route?.unregisterPopEntry(_entry);
      _route = route;
      _route?.registerPopEntry(_entry);
    }
    _entry.canPopNotifier.value = !_alone;
  }

  @override
  void dispose() {
    _route?.unregisterPopEntry(_entry);
    _entry.canPopNotifier.dispose();
    super.dispose();
  }

  void _onPopBlocked() {
    final route = _route;
    if (!mounted || route == null || !_alone) return;
    // Does another PopScope on the page hold the pop too? Then it decides.
    _entry.canPopNotifier.value = true;
    final othersHold = route.popDisposition == RoutePopDisposition.doNotPop;
    _entry.canPopNotifier.value = false;
    if (othersHold) return;
    AppBack.goRoot(context);
  }

  Future<bool> _onBackButton() async {
    // Something to pop (or a dialog on top): go_router pops it.
    if (!mounted || !_alone) return false;
    await Navigator.of(context).maybePop();
    return true;
  }

  @override
  Widget build(BuildContext context) =>
      BackButtonListener(onBackButtonPressed: _onBackButton, child: widget.child);
}

/// The pop entry of [AloneBackScope] (what a PopScope registers).
class _AlonePopEntry extends PopEntry<Object?> {
  _AlonePopEntry(this._onBlocked);

  final VoidCallback _onBlocked;

  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier<bool>(true);

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (!didPop) _onBlocked();
  }
}
