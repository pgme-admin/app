import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/models/gateway_models.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/purchase_display.dart';
import 'package:pgme/core/widgets/gateway_widget.dart';

/// What the student is paying for, shown under the payment page so the plan
/// (6 or 12 months, a renewal, an upgrade) is in view while they pay.
class CheckoutSummary {
  /// Package name.
  final String title;

  /// "12 months", "Renewal · 12 months", "Upgrade to 12 months", ...
  final String? detail;

  const CheckoutSummary({required this.title, this.detail});
}

/// Opens the payment page for [session] and returns the gateway's answer.
///
/// The same as pushing [GatewayWidget] directly, plus a summary of the order
/// underneath it, and the tester price when the server set one.
Future<GatewayResponse?> openPaymentPage(
  BuildContext context, {
  required GatewaySession session,
  CheckoutSummary? summary,
}) {
  return Navigator.of(context, rootNavigator: true).push<GatewayResponse>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (routeContext) => CheckoutPaymentPage(
        session: session,
        summary: summary,
        onPaymentComplete: (response) => Navigator.pop(routeContext, response),
      ),
    ),
  );
}

class CheckoutPaymentPage extends StatefulWidget {
  final GatewaySession session;
  final CheckoutSummary? summary;
  final ValueChanged<GatewayResponse> onPaymentComplete;

  const CheckoutPaymentPage({
    super.key,
    required this.session,
    required this.onPaymentComplete,
    this.summary,
  });

  @override
  State<CheckoutPaymentPage> createState() => _CheckoutPaymentPageState();
}

class _CheckoutPaymentPageState extends State<CheckoutPaymentPage> {
  /// One payment page for as long as this screen is open.
  ///
  /// 30 Dec 2026: the payment page sat at a different place in the tree with
  /// the keyboard up than with it down, so Flutter built a new web view each
  /// time the keyboard opened (Zoho's mobile number, a UPI id, a card number).
  /// That reloaded the checkout and dropped the student back on the order
  /// summary, so no payment that needed typing could go through. The page now
  /// keeps one place in the tree, and this key keeps the same web view even
  /// if the layout around it changes again.
  final GlobalKey _gatewayKey = GlobalKey(debugLabel: 'checkout-gateway');

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final summary = widget.summary;
    final gateway = GatewayWidget(
      key: _gatewayKey,
      paymentSession: session,
      onPaymentComplete: widget.onPaymentComplete,
    );
    if (summary == null && session.testerPrice == null) return gateway;

    // The bar steps aside while the keyboard is up (UPI id, card number), so
    // the payment form keeps all the room it had before. Only the bar comes
    // and goes: the payment page itself never moves.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    return Material(
      color: isDark ? AppColors.darkSurface : Colors.white,
      child: Column(
        children: [
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeBottom: !keyboardOpen,
              child: gateway,
            ),
          ),
          if (!keyboardOpen)
            CheckoutSummaryBar(session: session, summary: summary, isDark: isDark),
        ],
      ),
    );
  }
}

/// The order line under the payment page: what, which plan, and the total.
class CheckoutSummaryBar extends StatelessWidget {
  final GatewaySession session;
  final CheckoutSummary? summary;
  final bool isDark;

  const CheckoutSummaryBar({
    super.key,
    required this.session,
    required this.isDark,
    this.summary,
  });

  @override
  Widget build(BuildContext context) {
    final text = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondary = isDark ? AppColors.darkTextSecondary : const Color(0xFF666666);
    final border = isDark ? AppColors.darkDivider : const Color(0xFFE8EEF4);
    final tester = session.testerPrice;

    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      summary?.title ?? 'Your order',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: text,
                      ),
                    ),
                    if (summary?.detail?.isNotEmpty ?? false)
                      Text(
                        summary!.detail!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontFamily: 'Poppins', fontSize: 12, color: secondary),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (tester != null)
                      TesterPriceTag(price: tester, isDark: isDark, alignEnd: true)
                    else
                      Text(
                        formatRupees(session.amount),
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: text,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    Text(
                      // A tester's order is charged exactly the test price,
                      // with no GST and no invoice.
                      tester != null
                          ? (session.amount == tester.amount
                              ? 'Test order'
                              : 'Total ${formatRupees(session.amount)}')
                          : 'Total incl. GST',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: 'Poppins', fontSize: 11, color: secondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Tester price: ₹1" with the real price struck through after it.
///
/// Shown only for orders the server priced for a tester; a normal student
/// never sees it.
class TesterPriceTag extends StatelessWidget {
  final TesterPrice price;
  final bool isDark;
  final double fontSize;
  final bool alignEnd;

  const TesterPriceTag({
    super.key,
    required this.price,
    required this.isDark,
    this.fontSize = 15,
    this.alignEnd = false,
  });

  @override
  Widget build(BuildContext context) {
    final accent = isDark ? const Color(0xFF00BEFA) : const Color(0xFF1847A2);
    final secondary = isDark ? AppColors.darkTextSecondary : const Color(0xFF666666);
    final struck = price.struckAmount;
    return Semantics(
      label: struck == null
          ? price.label
          : '${price.label}, regular price ${formatRupees(struck)}',
      excludeSemantics: true,
      child: Wrap(
        alignment: alignEnd ? WrapAlignment.end : WrapAlignment.start,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        children: [
          Text(
            price.label,
            style: TextStyle(
              fontFamily: 'Poppins',
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              color: accent,
            ),
          ),
          if (struck != null)
            Text(
              formatRupees(struck),
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: fontSize - 2,
                color: secondary,
                decoration: TextDecoration.lineThrough,
                decorationColor: secondary,
              ),
            ),
        ],
      ),
    );
  }
}
