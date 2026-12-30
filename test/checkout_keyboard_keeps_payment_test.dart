// 30 Dec 2026: on the package payment page, tapping Zoho's "Enter your mobile
// number" field opened the keyboard, the payment page was built again from
// scratch, the checkout reloaded and the student landed back on the order
// summary ("payment is not proceeding, falling back to the same page").
//
// These tests open the real payment page with a stand-in web view that counts
// how often a page is created and loaded, then open and close the keyboard.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/models/gateway_models.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/utils/upi_links.dart';
import 'package:pgme/features/purchase/widgets/checkout_payment_page.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

void main() {
  late _CountingWebViewPlatform platform;

  setUp(() {
    platform = _CountingWebViewPlatform();
    WebViewPlatform.instance = platform;
  });

  GatewaySession session() => GatewaySession(
        paymentSessionId: '2000000099001',
        amount: 3510.5,
        currency: 'INR',
        referenceNumber: 'PGME-TEST',
      );

  Future<void> openPaymentPage(WidgetTester tester, {CheckoutSummary? summary}) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => ThemeProvider(),
        child: MaterialApp(
          home: CheckoutPaymentPage(
            session: session(),
            summary: summary,
            onPaymentComplete: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> keyboard(WidgetTester tester, {required bool open}) async {
    tester.view.viewInsets = open ? const FakeViewPadding(bottom: 320) : FakeViewPadding.zero;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('the keyboard opening and closing never reloads the payment page',
      (tester) async {
    await openPaymentPage(
      tester,
      summary: const CheckoutSummary(title: 'FMT Practical Package', detail: '6 months'),
    );
    expect(platform.controllersCreated, 1);
    expect(platform.pagesLoaded, 1);
    expect(platform.webPagesBuilt, 1);
    expect(find.text('FMT Practical Package'), findsOneWidget);
    expect(find.text('Total incl. GST'), findsOneWidget);

    // The student taps Zoho's mobile number field.
    await keyboard(tester, open: true);
    expect(platform.controllersCreated, 1, reason: 'a new web view means a reload');
    expect(platform.pagesLoaded, 1, reason: 'the checkout must not load again');
    expect(platform.webPagesBuilt, 1, reason: 'the page on screen must be the same one');
    // The summary bar steps aside so the form keeps its room.
    expect(find.text('Total incl. GST'), findsNothing);

    // Done typing; and the same again (UPI id, then card number).
    await keyboard(tester, open: false);
    await keyboard(tester, open: true);
    await keyboard(tester, open: false);
    expect(platform.controllersCreated, 1);
    expect(platform.pagesLoaded, 1);
    expect(platform.webPagesBuilt, 1);
    expect(find.text('Total incl. GST'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without a summary (tester-free, no plan) the page is also kept',
      (tester) async {
    await openPaymentPage(tester);
    await keyboard(tester, open: true);
    await keyboard(tester, open: false);
    expect(platform.controllersCreated, 1);
    expect(platform.pagesLoaded, 1);
    expect(platform.webPagesBuilt, 1);
  });

  testWidgets('the checkout opened is the backend page for this session', (tester) async {
    await openPaymentPage(tester);
    final url = platform.lastLoaded!;
    expect(url.path, '/checkout');
    expect(url.queryParameters['session_id'], '2000000099001');
    expect(url.queryParameters['amount'], '3510.5');
  });

  group('UPI app links that do not open', () {
    test('Google Pay: its tez link, then any UPI app', () {
      expect(
        upiLaunchFallbacks('gpay://upi/pay?pa=pgme@icici&pn=PGME&am=3510.50&cu=INR&tr=ZP123'),
        [
          'tez://upi/pay?pa=pgme@icici&pn=PGME&am=3510.50&cu=INR&tr=ZP123',
          'upi://pay?pa=pgme@icici&pn=PGME&am=3510.50&cu=INR&tr=ZP123',
        ],
      );
    });

    test('other apps: any UPI app, same payment', () {
      expect(upiLaunchFallbacks('phonepe://pay?pa=pgme@icici&am=1&tr=ZP1'),
          ['upi://pay?pa=pgme@icici&am=1&tr=ZP1']);
      expect(upiLaunchFallbacks('paytmmp://cash_wallet?pa=pgme@icici&am=1&featuretype=money_transfer'),
          ['upi://pay?pa=pgme@icici&am=1&featuretype=money_transfer']);
      expect(upiLaunchFallbacks('Tnupi://pay?tr=1&pa=x@y'), ['upi://pay?tr=1&pa=x@y']);
    });

    test('nothing for a plain upi link, a web page, or a link with no payee', () {
      expect(upiLaunchFallbacks('upi://pay?pa=pgme@icici&am=1'), isEmpty);
      expect(upiLaunchFallbacks('https://pay.example.com/?pa=x@y'), isEmpty);
      expect(upiLaunchFallbacks('intent://pay?pa=x@y#Intent;scheme=upi;end'), isEmpty);
      expect(upiLaunchFallbacks('whatsapp://send?text=hello'), isEmpty);
      expect(upiLaunchFallbacks('gpay://upi/pay'), isEmpty);
      expect(upiLaunchFallbacks('gpay://upi/pay?pa='), isEmpty);
      expect(upiLaunchFallbacks('not a link'), isEmpty);
    });
  });
}

/// A web view that only counts: controllers made, pages loaded, and native
/// views placed on screen (a new one there is what the student saw as a reload).
class _CountingWebViewPlatform extends WebViewPlatform {
  int controllersCreated = 0;
  int pagesLoaded = 0;
  int webPagesBuilt = 0;
  Uri? lastLoaded;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    controllersCreated++;
    return _CountingController(params, this);
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) =>
      _QuietNavigationDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) =>
      _CountingWebViewWidget(params, this);
}

class _CountingController extends PlatformWebViewController {
  _CountingController(super.params, this.owner) : super.implementation();
  final _CountingWebViewPlatform owner;

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    owner.pagesLoaded++;
    owner.lastLoaded = params.uri;
  }

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> setOnConsoleMessage(
    void Function(JavaScriptConsoleMessage consoleMessage) onConsoleMessage,
  ) async {}

  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams javaScriptChannelParams) async {}

  @override
  Future<void> setPlatformNavigationDelegate(PlatformNavigationDelegate handler) async {}
}

class _QuietNavigationDelegate extends PlatformNavigationDelegate {
  _QuietNavigationDelegate(super.params) : super.implementation();

  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback onNavigationRequest) async {}

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async {}

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async {}

  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback onWebResourceError) async {}
}

class _CountingWebViewWidget extends PlatformWebViewWidget {
  _CountingWebViewWidget(super.params, this.owner) : super.implementation();
  final _CountingWebViewPlatform owner;

  @override
  Widget build(BuildContext context) => _NativeViewStandIn(owner: owner);
}

class _NativeViewStandIn extends StatefulWidget {
  const _NativeViewStandIn({required this.owner});
  final _CountingWebViewPlatform owner;

  @override
  State<_NativeViewStandIn> createState() => _NativeViewStandInState();
}

class _NativeViewStandInState extends State<_NativeViewStandIn> {
  @override
  void initState() {
    super.initState();
    widget.owner.webPagesBuilt++;
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Color(0xFFEEEEEE));
}
