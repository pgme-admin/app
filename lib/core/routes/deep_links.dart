/// Web-store links (universal links on iOS, App Links on Android) that open
/// the app.
///
/// Expiry emails and other messages link to the web store, e.g.
/// `https://pgmeessentials.com/packages/<id>?tier=1`. When the app is
/// installed the system hands that link to the app instead of the browser
/// (see `store-frontend/DEEP_LINKS.md`); this file says which app screen it
/// opens. The router asks [DeepLinks.resolve] for every location it is given
/// and [DeepLinkPending] keeps the link while the app starts or the student
/// signs in.
///
/// The paths here must match the ones the app claims:
/// `store-frontend/public/.well-known/apple-app-site-association`, and the
/// App Links intent filter in `android/app/src/main/AndroidManifest.xml`.
library;

/// The web store's hosts. Links to any other host are opened in the browser.
const Set<String> kWebStoreHosts = {
  'pgmeessentials.com',
  'www.pgmeessentials.com',
};

/// What the app does with a web link.
sealed class DeepLinkTarget {
  const DeepLinkTarget();
}

/// Open this app location (a path with query, as the router knows it).
class DeepLinkRoute extends DeepLinkTarget {
  const DeepLinkRoute(this.location);
  final String location;

  @override
  bool operator ==(Object other) =>
      other is DeepLinkRoute && other.location == location;
  @override
  int get hashCode => location.hashCode;
  @override
  String toString() => 'DeepLinkRoute($location)';
}

/// A link the app has no screen for: open it in the browser. Never a path
/// the app claims, so the browser does not send it straight back.
class DeepLinkWeb extends DeepLinkTarget {
  const DeepLinkWeb(this.uri);
  final Uri uri;

  @override
  bool operator ==(Object other) => other is DeepLinkWeb && other.uri == uri;
  @override
  int get hashCode => uri.hashCode;
  /// Without the query: a store link can carry a one-time sign-in token.
  @override
  String toString() => 'DeepLinkWeb(${uri.host}${uri.path})';
}

/// The app's own path that could not be read (a broken id): the home screen.
class DeepLinkHome extends DeepLinkTarget {
  const DeepLinkHome();

  @override
  bool operator ==(Object other) => other is DeepLinkHome;
  @override
  int get hashCode => 0;
  @override
  String toString() => 'DeepLinkHome()';
}

class DeepLinks {
  DeepLinks._();

  static final RegExp _id = RegExp(r'^[a-fA-F0-9]{24}$');

  /// Web pages that are app screens too, under the same path.
  static const Map<String, String> _samePages = {
    'about': '/about',
    'careers': '/careers',
    'terms-and-conditions': '/terms-and-conditions',
    'privacy-policy': '/privacy-policy',
    'refund-policy': '/refund-policy',
  };

  /// True for an http(s) link, i.e. one that came from outside the app's
  /// own navigation (the app navigates by path only).
  static bool isWebLink(Uri uri) =>
      (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty;

  /// Where [uri] goes, or null when it is not a web link (an app path, or the
  /// `pgme://` scheme): the router then handles it as before.
  static DeepLinkTarget? resolve(Uri uri) {
    if (!isWebLink(uri)) return null;
    if (!kWebStoreHosts.contains(uri.host.toLowerCase())) {
      return DeepLinkWeb(uri);
    }
    final parts = [
      for (final s in uri.pathSegments)
        if (s.isNotEmpty) s
    ];
    final query = uri.queryParameters;
    if (parts.isEmpty || (parts.length == 1 && parts.first == 'home')) {
      return const DeepLinkHome();
    }
    final first = parts.first.toLowerCase();
    final id = parts.length > 1 ? parts[1] : null;
    final validId = id != null && _id.hasMatch(id);

    switch (first) {
      case 'packages':
        if (parts.length == 1) return const DeepLinkRoute('/all-packages');
        if (parts.length == 2 && validId) {
          return DeepLinkRoute(_location('/package-access', {
            'packageId': id,
            'tier': _tier(query['tier']),
            'intent': query['intent'] == 'renew' ? 'renew' : null,
          }));
        }
        return const DeepLinkHome();
      case 'sessions':
        if (parts.length == 2 && validId) return DeepLinkRoute('/session/$id');
        return const DeepLinkHome();
      case 'workshops':
        if (parts.length == 1) return const DeepLinkRoute('/workshops');
        if (parts.length == 2 && validId) return DeepLinkRoute('/workshop/$id');
        return const DeepLinkHome();
      case 'ebooks':
        if (parts.length == 1) return const DeepLinkRoute('/ebook-store');
        if (parts.length == 2 && validId) {
          return DeepLinkRoute(_location('/ebook-store', {'bookId': id}));
        }
        if (parts.length == 3 && validId && parts[2] == 'sample') {
          return DeepLinkRoute(_location('/ebook-sample', {'bookId': id}));
        }
        return const DeepLinkHome();
    }
    final same = parts.length == 1 ? _samePages[first] : null;
    if (same != null) return DeepLinkRoute(same);
    // Checkout, payment results, sign-in, forms, purchases: web only.
    return DeepLinkWeb(uri);
  }

  /// A plan position from `?tier=`, or null when it is not a small number.
  static String? _tier(String? raw) {
    final n = int.tryParse(raw ?? '');
    return n != null && n >= 0 && n < 100 ? '$n' : null;
  }

  static String _location(String path, Map<String, String?> params) {
    final kept = {
      for (final e in params.entries)
        if (e.value != null && e.value!.isNotEmpty) e.key: e.value!
    };
    return Uri(path: path, queryParameters: kept.isEmpty ? null : kept)
        .toString();
  }

  /// Adds `open=web`, which the app's link claims exclude, so the browser
  /// keeps a link to one of the web store's hosts.
  static Uri forBrowser(Uri uri) {
    if (!kWebStoreHosts.contains(uri.host.toLowerCase())) return uri;
    return uri.replace(
        queryParameters: {...uri.queryParameters, 'open': 'web'});
  }
}

/// A link that arrived before the app could show it: while starting, while
/// signed out, during onboarding. Shown when the student reaches Home, as
/// long as that is soon after the link was tapped.
class DeepLinkPending {
  DeepLinkPending._();

  static const Duration maxAge = Duration(minutes: 30);

  static String? _location;
  static DateTime? _at;

  static DateTime Function() clock = DateTime.now;

  static bool get hasLink => _location != null;

  static void hold(String location) {
    _location = location;
    _at = clock();
  }

  /// The held link (once), or null when there is none or it is too old.
  static String? take() {
    final location = _location;
    final at = _at;
    _location = null;
    _at = null;
    if (location == null || at == null) return null;
    if (clock().difference(at) > maxAge) return null;
    return location;
  }

  static void clear() {
    _location = null;
    _at = null;
  }
}

/// What the router does with a web link right now.
class DeepLinkDecision {
  const DeepLinkDecision({required this.redirect, this.hold, this.openInBrowser});

  /// Where the router goes now.
  final String redirect;

  /// The app location to keep for later ([DeepLinkPending]).
  final String? hold;

  /// A page to open in the browser.
  final Uri? openInBrowser;
}

/// The student's state, as far as a link cares.
class DeepLinkSession {
  const DeepLinkSession({
    required this.signedIn,
    required this.onboarded,
    required this.otherDeviceCheckPending,
  });

  final bool signedIn;
  final bool onboarded;

  /// Signed in on another device: the app asks which device to keep first.
  final bool otherDeviceCheckPending;

  bool get canOpen => signedIn && onboarded && !otherDeviceCheckPending;
}

/// Decides where a web link goes, given the screen on show ([current], empty
/// before the first screen) and the student's [session].
///
/// * Still starting (nothing shown yet, or the splash screen): keep the link
///   and stay on the splash, which carries on to Home, where it is opened.
/// * Signed out, onboarding, or choosing a device: keep the link and stay;
///   it opens after sign-in, when Home is reached.
/// * Otherwise: go Home, which opens the link on top (so Back returns Home).
DeepLinkDecision decideDeepLink(
    DeepLinkTarget target, String current, DeepLinkSession? session) {
  final starting = current.isEmpty || current == '/';
  final stay = starting ? '/' : current;
  switch (target) {
    case DeepLinkWeb(:final uri):
      return DeepLinkDecision(
          redirect: stay, openInBrowser: DeepLinks.forBrowser(uri));
    case DeepLinkHome():
      return DeepLinkDecision(
          redirect: !starting && (session?.canOpen ?? false) ? '/home' : stay);
    case DeepLinkRoute(:final location):
      if (starting || !(session?.canOpen ?? false)) {
        return DeepLinkDecision(redirect: stay, hold: location);
      }
      return DeepLinkDecision(redirect: '/home', hold: location);
  }
}
