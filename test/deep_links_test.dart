import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/routes/deep_links.dart';

const pkg = '64b7f0c2a1b2c3d4e5f60718';
const other = '0123456789abcdef01234567';

DeepLinkTarget? at(String url) => DeepLinks.resolve(Uri.parse(url));

const signedIn = DeepLinkSession(
    signedIn: true, onboarded: true, otherDeviceCheckPending: false);
const signedOut = DeepLinkSession(
    signedIn: false, onboarded: false, otherDeviceCheckPending: false);

void main() {
  group('web path to app route', () {
    test('a package, with the tier and the renew intent', () {
      expect(at('https://pgmeessentials.com/packages/$pkg?tier=1&intent=renew'),
          const DeepLinkRoute(
              '/package-access?packageId=$pkg&tier=1&intent=renew'));
      expect(at('https://pgmeessentials.com/packages/$pkg?tier=0'),
          const DeepLinkRoute('/package-access?packageId=$pkg&tier=0'));
      expect(at('https://pgmeessentials.com/packages/$pkg'),
          const DeepLinkRoute('/package-access?packageId=$pkg'));
    });

    test('the expiry email link (www, trailing slash, upper-case host)', () {
      expect(at('https://www.pgmeessentials.com/packages/$pkg/?tier=2'),
          const DeepLinkRoute('/package-access?packageId=$pkg&tier=2'));
      expect(at('https://PGMEessentials.com/packages/$pkg'),
          const DeepLinkRoute('/package-access?packageId=$pkg'));
    });

    test('a tier that is not a small number, or another intent, is dropped', () {
      expect(at('https://pgmeessentials.com/packages/$pkg?tier=abc&intent=buy'),
          const DeepLinkRoute('/package-access?packageId=$pkg'));
      expect(at('https://pgmeessentials.com/packages/$pkg?tier=-1'),
          const DeepLinkRoute('/package-access?packageId=$pkg'));
      expect(at('https://pgmeessentials.com/packages/$pkg?tier=500'),
          const DeepLinkRoute('/package-access?packageId=$pkg'));
    });

    test('the sign-in token and other store parameters never reach the app', () {
      final target =
          at('https://pgmeessentials.com/packages/$pkg?token=secret&tier=1&utm_source=email');
      expect(target, const DeepLinkRoute('/package-access?packageId=$pkg&tier=1'));
      expect(target.toString(), isNot(contains('secret')));
    });

    test('sessions, workshops and e-books', () {
      expect(at('https://pgmeessentials.com/sessions/$other'),
          const DeepLinkRoute('/session/$other'));
      expect(at('https://pgmeessentials.com/workshops/$other'),
          const DeepLinkRoute('/workshop/$other'));
      expect(at('https://pgmeessentials.com/workshops'),
          const DeepLinkRoute('/workshops'));
      expect(at('https://pgmeessentials.com/packages'),
          const DeepLinkRoute('/all-packages'));
      expect(at('https://pgmeessentials.com/ebooks'),
          const DeepLinkRoute('/ebook-store'));
      expect(at('https://pgmeessentials.com/ebooks/$other'),
          const DeepLinkRoute('/ebook-store?bookId=$other'));
      expect(at('https://pgmeessentials.com/ebooks/$other/sample'),
          const DeepLinkRoute('/ebook-sample?bookId=$other'));
    });

    test('web pages that are app pages too', () {
      expect(at('https://pgmeessentials.com/privacy-policy'),
          const DeepLinkRoute('/privacy-policy'));
      expect(at('https://pgmeessentials.com/refund-policy'),
          const DeepLinkRoute('/refund-policy'));
    });

    test('a broken id on a path the app claims opens Home', () {
      expect(at('https://pgmeessentials.com/packages/not-an-id'),
          const DeepLinkHome());
      expect(at('https://pgmeessentials.com/sessions'), const DeepLinkHome());
      expect(at('https://pgmeessentials.com/sessions/$other/extra'),
          const DeepLinkHome());
      expect(at('https://pgmeessentials.com/ebooks/$other/reviews'),
          const DeepLinkHome());
      expect(at('https://pgmeessentials.com/'), const DeepLinkHome());
      expect(at('https://pgmeessentials.com/home'), const DeepLinkHome());
    });

    test('checkout, payment results, sign-in and forms stay on the web', () {
      for (final path in [
        '/checkout/package/$pkg',
        '/payment/success?order=1',
        '/payment-success',
        '/login',
        '/forms?id=1',
        '/my-purchases',
        '/invoices',
      ]) {
        expect(at('https://pgmeessentials.com$path'), isA<DeepLinkWeb>(),
            reason: path);
      }
    });

    test('other hosts go to the browser; app paths and pgme:// are not web links', () {
      expect(at('https://example.com/packages/$pkg'), isA<DeepLinkWeb>());
      expect(at('https://store-frontend-ivory.vercel.app/packages/$pkg'),
          isA<DeepLinkWeb>());
      expect(at('/package-access?packageId=$pkg'), isNull);
      expect(at('/home'), isNull);
      expect(at('pgme:///success'), isNull);
    });

    test('opening on the website adds open=web, which the app does not claim', () {
      final uri = DeepLinks.forBrowser(
          Uri.parse('https://pgmeessentials.com/checkout/package/$pkg?a=1'));
      expect(uri.queryParameters, {'a': '1', 'open': 'web'});
      final foreign = Uri.parse('https://example.com/x');
      expect(DeepLinks.forBrowser(foreign), foreign);
    });
  });

  group('when the link opens', () {
    const route = DeepLinkRoute('/session/$other');

    test('cold start: kept, and the splash carries on (to Home, which opens it)', () {
      for (final current in ['', '/']) {
        final d = decideDeepLink(route, current, signedIn);
        expect(d.redirect, '/');
        expect(d.hold, '/session/$other');
      }
      // Providers not there yet.
      expect(decideDeepLink(route, '', null).redirect, '/');
    });

    test('warm start, signed in: Home, with the link opened on top', () {
      final d = decideDeepLink(route, '/your-notes', signedIn);
      expect(d.redirect, '/home');
      expect(d.hold, '/session/$other');
    });

    test('signed out: stays on sign-in and opens after it', () {
      final d = decideDeepLink(route, '/login', signedOut);
      expect(d.redirect, '/login');
      expect(d.hold, '/session/$other');
      final otp = decideDeepLink(route, '/otp-verification', signedOut);
      expect(otp.redirect, '/otp-verification');
    });

    test('onboarding or choosing a device first: stays, kept for later', () {
      const onboarding = DeepLinkSession(
          signedIn: true, onboarded: false, otherDeviceCheckPending: false);
      expect(decideDeepLink(route, '/subject-selection', onboarding).redirect,
          '/subject-selection');
      const devices = DeepLinkSession(
          signedIn: true, onboarded: true, otherDeviceCheckPending: true);
      final d = decideDeepLink(route, '/multiple-logins', devices);
      expect(d.redirect, '/multiple-logins');
      expect(d.hold, '/session/$other');
    });

    test('a web-only page opens in the browser and the app stays where it is', () {
      final d = decideDeepLink(
          DeepLinkWeb(Uri.parse('https://pgmeessentials.com/checkout/x/y')),
          '/home',
          signedIn);
      expect(d.redirect, '/home');
      expect(d.hold, isNull);
      expect(d.openInBrowser?.queryParameters['open'], 'web');
    });

    test('a broken link opens Home when signed in, else stays', () {
      expect(decideDeepLink(const DeepLinkHome(), '/workshops', signedIn).redirect,
          '/home');
      expect(decideDeepLink(const DeepLinkHome(), '/login', signedOut).redirect,
          '/login');
      expect(decideDeepLink(const DeepLinkHome(), '', signedIn).redirect, '/');
    });
  });

  group('held link', () {
    tearDown(() {
      DeepLinkPending.clock = DateTime.now;
      DeepLinkPending.clear();
    });

    test('given once', () {
      DeepLinkPending.hold('/workshop/$other');
      expect(DeepLinkPending.take(), '/workshop/$other');
      expect(DeepLinkPending.take(), isNull);
    });

    test('the newest link wins', () {
      DeepLinkPending.hold('/workshop/$other');
      DeepLinkPending.hold('/session/$other');
      expect(DeepLinkPending.take(), '/session/$other');
    });

    test('a link from long ago is not opened at a later sign-in', () {
      var now = DateTime(2026, 11, 27, 9);
      DeepLinkPending.clock = () => now;
      DeepLinkPending.hold('/session/$other');
      now = now.add(const Duration(minutes: 31));
      expect(DeepLinkPending.take(), isNull);
    });
  });

  group('the claims on the web store match the app', () {
    final store = Directory('../store-frontend/public/.well-known');

    test('every path the iPhone app claims is mapped to a screen', () {
      final file = File('${store.path}/apple-app-site-association');
      if (!file.existsSync()) {
        markTestSkipped('store-frontend is not next to the app');
        return;
      }
      final aasa = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final details = (aasa['applinks']['details'] as List).single as Map;
      expect(details['appIDs'], ['27JJ9L3WUB.com.pgme.app']);
      final components = (details['components'] as List).cast<Map>();
      // The app's own web-store hand-off (token) stays in Safari.
      expect(components.first['?'], {'token': '?*'});
      expect(components.first['exclude'], true);
      for (final c in components.where((c) => c['exclude'] != true)) {
        final pattern = c['/'] as String;
        final sample = pattern.replaceAll('*', other);
        expect(at('https://pgmeessentials.com$sample'), isA<DeepLinkRoute>(),
            reason: pattern);
      }
    });

    test('the Android filter claims the same paths', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      for (final p in [
        'android:path="/packages"',
        'android:pathPrefix="/packages/"',
        'android:pathPrefix="/sessions/"',
        'android:path="/workshops"',
        'android:pathPrefix="/workshops/"',
        'android:path="/ebooks"',
        'android:pathPrefix="/ebooks/"',
        'android:host="pgmeessentials.com"',
        'android:host="www.pgmeessentials.com"',
        'android:autoVerify="true"',
      ]) {
        expect(manifest, contains(p));
      }
      final entitlements =
          File('ios/Runner/Runner.entitlements').readAsStringSync();
      for (final host in kWebStoreHosts) {
        expect(entitlements, contains('applinks:$host'));
      }
    });
  });
}
