import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/models/package_model.dart';
import 'package:pgme/core/services/dashboard_service.dart';
import 'package:pgme/core/widgets/address_bottom_sheet.dart';
import 'package:pgme/core/models/address_model.dart';
import 'package:pgme/core/services/user_service.dart';
import 'package:pgme/features/home/providers/dashboard_provider.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/utils/web_store_launcher.dart';
import 'package:pgme/core/utils/package_pricing.dart';
import 'package:pgme/core/utils/package_type_slug.dart';
import 'package:pgme/features/purchase/widgets/plan_picker.dart';
import 'package:pgme/features/purchase/widgets/combo_offer_card.dart';
import 'package:pgme/features/purchase/widgets/combo_upgrade_sheet.dart';
import 'package:pgme/features/purchase/widgets/tier_change_sheet.dart';
import 'package:pgme/features/purchase/widgets/upgrade_options_sheet.dart';
import 'package:pgme/features/purchase/widgets/checkout_payment_page.dart';
import 'package:pgme/features/purchase/widgets/purchase_states.dart';
import 'package:pgme/core/widgets/app_dialog.dart';
import 'package:pgme/core/widgets/app_back_button.dart';
import 'package:pgme/core/widgets/payment_back_guard.dart';

class PackageAccessScreen extends StatefulWidget {
  final String? packageId;
  final String? packageType; // 'Theory' or 'Practical'

  /// Server tier index to pre-select (e.g. the plan picked in a series
  /// screen's popup). Falls back to the owned plan, then the first.
  final int? initialTierIndex;

  /// How a payment confirmed after the student left this page ended (the
  /// SnackBar; session detail's words, and iOS does not say "payment").
  static String afterLeavingText(bool confirmed, String title) {
    if (confirmed) {
      return Platform.isIOS
          ? 'You now have access to $title.'
          : 'Payment confirmed. You now have access to $title.';
    }
    return Platform.isIOS
        ? 'We could not confirm your access to $title. Please contact support.'
        : 'We could not confirm your payment for $title. Please contact support.';
  }

  const PackageAccessScreen({
    super.key,
    this.packageId,
    this.packageType,
    this.initialTierIndex,
  });

  @override
  State<PackageAccessScreen> createState() => _PackageAccessScreenState();
}

class _PackageAccessScreenState extends State<PackageAccessScreen>
    with WidgetsBindingObserver {
  bool _isProcessing = false;

  // While a payment runs, Back asks "Leave payment?" (PaymentBackGuard, the
  // same as on session detail); the question closes itself when the
  // payment moves on.
  final GlobalKey<PaymentBackGuardState> _paymentGuard = GlobalKey<PaymentBackGuardState>();
  bool _confirmingPayment = false;

  /// True from the first tap on a buy / renew / upgrade action until its
  /// flow (popup, address sheet, payment) is over, so a second tap while the
  /// profile or the order is loading cannot open a second checkout.
  bool _checkoutBusy = false;
  bool _isLoading = true;
  PackageModel? _package;
  String? _error;

  /// The package asked for is not in the store any more (or never was, for
  /// this student): a link to it opens this state, not another package.
  bool _unavailable = false;

  /// Position of the selected plan in [PackageModel.planOptions]. Send
  /// [_selectedServerTierIndex] to the backend, not this.
  int _selectedTierIndex = 0;

  /// Theory / Practical / Combo packages of the same subject, for the
  /// "Choose your package" switcher.
  List<PackageModel> _siblings = const [];

  /// Resolved contents of every combo we know about, keyed by package id.
  Map<String, List<BundledItem>> _bundleContents = const {};

  /// Every package from the last list load, for resolving combo contents.
  List<PackageModel> _known = const [];
  final DashboardService _dashboardService = DashboardService();

  int? get _selectedServerTierIndex {
    final options = _package?.planOptions ?? const <PackageTier>[];
    if (options.isEmpty) return null;
    return options[_selectedTierIndex.clamp(0, options.length - 1)].index;
  }

  @override
  void initState() {
    super.initState();
    if (Platform.isIOS) WidgetsBinding.instance.addObserver(this);
    _loadPackageData();
  }

  @override
  void dispose() {
    if (Platform.isIOS) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed &&
        WebStoreLauncher.awaitingExternalPurchase) {
      WebStoreLauncher.clearAwaitingPurchase();
      _loadPackageData();
      // Refresh the dashboard so the home screen shows the new purchase
      // status without requiring a manual pull-to-refresh.
      if (mounted) {
        context.read<DashboardProvider>().refresh();
      }
    }
  }

  Future<void> _loadPackageData() async {
    if (widget.packageId == null && widget.packageType == null && _package == null) {
      // No packageId or packageType: show the first package of the home list
      // at once, then confirm it from the server below. The home list can be
      // older than the student's purchases (or an admin reset), so it is
      // never the last word, and a pull to refresh always asks the server.
      final dashboardProvider = context.read<DashboardProvider>();
      if (dashboardProvider.packages.isNotEmpty) {
        final first = dashboardProvider.packages.first;
        setState(() {
          _package = first;
          _selectedTierIndex = first.initialPlanPosition(requestedTierIndex: widget.initialTierIndex);
          _isLoading = false;
        });
      }
    }

    // A refresh keeps the page on screen; only the first load shows the
    // skeleton. A failed refresh keeps what was there.
    final hadPackage = _package != null;
    setState(() {
      _isLoading = !hadPackage;
      _error = null;
      _unavailable = false;
    });

    try {
      // Use primary subject to filter packages when no specific packageId is given
      final dashboardProvider = context.read<DashboardProvider>();
      final primarySubjectId = dashboardProvider.primarySubject?.subjectId;

      // Load packages filtered by subject when looking up by type. Always
      // from the server: ownership may have changed since the last visit (a
      // purchase, a refund, an admin reset), and a stale "owned" or "buy"
      // here is exactly the bug to avoid.
      final packages = await _dashboardService.getPackages(
        subjectId: widget.packageId == null ? primarySubjectId : null,
        forceRefresh: true,
      );

      if (mounted) {
        PackageModel? foundPackage;
        if (widget.packageId != null) {
          // Find by packageId. A link (email, message) can name a package
          // that is gone or hidden: say so rather than show another one.
          foundPackage = packages
              .where((p) => p.packageId == widget.packageId)
              .firstOrNull;
          if (foundPackage == null) {
            setState(() {
              _unavailable = true;
              _isLoading = false;
            });
            return;
          }
        } else if (widget.packageType != null) {
          // Find by packageType (Theory or Practical) within the subject-filtered
          // results. Matched on the stable slug so a renamed type still works.
          final wanted = PackageTypeSlug.derive(widget.packageType);
          foundPackage = packages.firstWhere(
            (p) => p.typeSlug == wanted,
            orElse: () => packages.isNotEmpty ? packages.first : throw Exception('No packages available'),
          );
        } else if (packages.isNotEmpty) {
          foundPackage = packages.first;
        }

        final keepPlan = hadPackage && _package?.packageId == foundPackage?.packageId;
        setState(() {
          _package = foundPackage;
          if (!keepPlan) {
            _selectedTierIndex = foundPackage?.initialPlanPosition(requestedTierIndex: widget.initialTierIndex) ?? 0;
          } else {
            final count = foundPackage?.planOptions.length ?? 0;
            _selectedTierIndex = count == 0 ? 0 : _selectedTierIndex.clamp(0, count - 1);
          }
          _isLoading = false;
        });
        if (foundPackage != null) unawaited(_loadExtras(foundPackage, packages));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = hadPackage ? null : e.toString();
          _isLoading = false;
        });
        if (hadPackage) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('Could not refresh. Showing the last loaded details.')),
          );
        }
      }
    }
  }

  /// Sibling packages, combo contents and the owned plan's expiry. None of
  /// it blocks the page: on failure the page simply shows less.
  Future<void> _loadExtras(PackageModel pkg, List<PackageModel> known) async {
    // Same-subject Theory / Practical / Combo packages, theory first.
    const order = [PackageTypeSlug.theory, PackageTypeSlug.practical, PackageTypeSlug.combo];
    final siblings = pkg.subjectId == null
        ? <PackageModel>[pkg]
        : known
            .where((p) => p.subjectId == pkg.subjectId && order.contains(p.typeSlug))
            .toList();
    if (!siblings.any((p) => p.packageId == pkg.packageId)) siblings.insert(0, pkg);
    siblings.sort((a, b) {
      final ai = order.indexOf(a.typeSlug ?? '');
      final bi = order.indexOf(b.typeSlug ?? '');
      final byType = (ai < 0 ? 99 : ai).compareTo(bi < 0 ? 99 : bi);
      return byType != 0 ? byType : a.displayOrder.compareTo(b.displayOrder);
    });

    // Details carry `bundled_packages` (combos) and `current_tier` with the
    // expiry (owners). Fetch for this package and every sibling combo.
    final needDetails = <String>{
      pkg.packageId,
      for (final s in siblings)
        if (s.isCombo) s.packageId,
    };
    final details = <String, PackageModel>{};
    await Future.wait(needDetails.map((id) async {
      final d = await _dashboardService.getPackageDetails(id);
      if (d != null) details[id] = d;
    }));
    if (!mounted) return;
    _known = known;

    final contents = <String, List<BundledItem>>{};
    for (final entry in details.entries) {
      final items = resolveBundledItems(entry.value, known);
      if (items.isNotEmpty) contents[entry.key] = items;
    }

    setState(() {
      _siblings = siblings;
      _bundleContents = contents;
      final d = details[_package?.packageId];
      if (d != null && _package != null) {
        _package = _package!.copyWith(
          bundledPackages: d.bundledPackages,
          currentTier: d.currentTier,
        );
      }
    });
  }

  void _switchPackage(PackageModel pkg) {
    if (pkg.packageId == _package?.packageId) return;
    setState(() {
      _package = pkg;
      _selectedTierIndex = pkg.initialPlanPosition();
    });
    unawaited(_loadExtras(pkg, _known.isNotEmpty ? _known : _siblings));
  }

  String _formatPrice(int price) {
    if (Platform.isIOS) return '';
    return formatRupees(price);
  }

  String _formatDuration(int? days) => formatPlanDuration(days);

  int _calculateDiscount(int price, int? originalPrice) {
    if (originalPrice == null || originalPrice <= price) return 0;
    return ((originalPrice - price) * 100 / originalPrice).round();
  }

  /// Runs one checkout flow at a time; taps while one is open do nothing.
  Future<void> _guardCheckout(Future<void> Function() flow) async {
    if (_checkoutBusy || _isProcessing) return;
    setState(() => _checkoutBusy = true);
    try {
      await flow();
    } finally {
      if (mounted) setState(() => _checkoutBusy = false);
    }
  }

  Future<void> _showPaymentPopup() async {
    if (_package == null) return;

    // iOS: redirect to web store to avoid Apple IAP requirement
    if (WebStoreLauncher.shouldUseWebStore) {
      WebStoreLauncher.openProductPage(
        context,
        productType: 'packages',
        productId: _package!.packageId,
        tierIndex: _selectedServerTierIndex,
      );
      return;
    }

    final themeProvider = Provider.of<ThemeProvider>(context, listen: false);
    final isDark = themeProvider.isDarkMode;

    final shouldEnroll = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (dialogContext) => _buildEnrollmentDialog(dialogContext, isDark),
    );

    if (shouldEnroll == true && mounted) {
      await _processPayment();
    }
  }

  /// Close the purchase popup and open the credited combo checkout.
  void _takeComboOffer(Map<String, dynamic> offer) {
    final comboId = (offer['combo'] as Map<String, dynamic>?)?['package_id']?.toString();
    if (comboId == null) return;
    showComboUpgradeSheet(context, comboPackageId: comboId, quote: offer).then((done) {
      if (done == true && mounted) _loadPackageData();
    });
  }

  Widget _buildEnrollmentDialog(BuildContext dialogContext, bool isDark) {
    final isTablet = ResponsiveHelper.isTablet(context);
    final dialogBgColor = isDark ? AppColors.darkSurface : Colors.white;
    final textColor = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondaryTextColor = isDark ? AppColors.darkTextSecondary : const Color(0xFF666666);
    final boxBgColor = isDark ? AppColors.darkCardBackground : Colors.white;
    final borderColor = isDark ? AppColors.darkDivider : const Color(0xFFE0E0E0);
    final iconColor = isDark ? const Color(0xFF00BEFA) : const Color(0xFF2470E4);
    final buttonColor = isDark ? const Color(0xFF0047CF) : const Color(0xFF0000D1);
    final featureBgColor = isDark ? AppColors.darkCardBackground : const Color(0xFFE8F4FF);

    final package = _package!;
    final hasTiers = package.hasTiers && package.tiers != null && package.tiers!.isNotEmpty;

    // Tablet-scaled dimensions
    final dialogWidth = isTablet ? 560.0 : 356.0;
    final dialogRadius = isTablet ? 28.0 : 20.8;
    final closePad = isTablet ? 18.0 : 12.0;
    final closeSize = isTablet ? 32.0 : 24.0;
    final imgWidth = isTablet ? dialogWidth : 180.0;
    final imgHeight = isTablet ? 380.0 : 120.0;
    final titleSize = isTablet ? 26.0 : 16.0;
    final descSize = isTablet ? 17.0 : 12.0;
    final descPadH = isTablet ? 48.0 : 40.0;
    final boxMarginH = isTablet ? 32.0 : 18.0;
    final boxPad = isTablet ? 28.0 : 16.0;
    final boxRadius = isTablet ? 18.0 : 10.93;
    final pkgNameSize = isTablet ? 22.0 : 14.0;
    final featureIconSize = isTablet ? 26.0 : 16.0;
    final featureCheckSize = isTablet ? 16.0 : 10.0;
    final featureTextSize = isTablet ? 17.0 : 12.0;
    final featureGap = isTablet ? 14.0 : 8.0;
    final featureIconGap = isTablet ? 14.0 : 8.0;
    final priceSize = isTablet ? 36.0 : 24.0;
    final durationSize = isTablet ? 19.0 : 14.0;
    final saleSize = isTablet ? 17.0 : 12.0;
    final btnHeight = isTablet ? 58.0 : 48.0;
    final btnFontSize = isTablet ? 21.0 : 16.0;
    final btnRadius = isTablet ? 28.0 : 22.0;
    final btnPadH = isTablet ? 24.0 : 16.0;
    final btnPadV = isTablet ? 14.0 : 10.0;
    final fallbackIconSize = isTablet ? 100.0 : 60.0;
    final fallbackRadius = isTablet ? 22.0 : 12.0;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.symmetric(horizontal: isTablet ? 48 : 24, vertical: isTablet ? 60 : 40),
      child: Container(
        width: dialogWidth,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height - (isTablet ? 120 : 80),
        ),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: dialogBgColor,
          borderRadius: BorderRadius.circular(dialogRadius),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Image + Close button (stacked on tablet so close overlays image)
              if (isTablet)
                Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(dialogRadius),
                        topRight: Radius.circular(dialogRadius),
                      ),
                      child: Image.asset(
                        'assets/illustrations/enroll.png',
                        width: imgWidth,
                        height: imgHeight,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) {
                          return Container(
                            width: imgWidth,
                            height: imgHeight,
                            decoration: BoxDecoration(
                              color: featureBgColor,
                              borderRadius: BorderRadius.only(
                                topLeft: Radius.circular(dialogRadius),
                                topRight: Radius.circular(dialogRadius),
                              ),
                            ),
                            child: Icon(
                              Icons.play_circle_outline,
                              size: fallbackIconSize,
                              color: iconColor,
                            ),
                          );
                        },
                      ),
                    ),
                    Positioned(
                      top: closePad,
                      right: closePad,
                      child: GestureDetector(
                        onTap: () => Navigator.of(dialogContext).pop(false),
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: dialogBgColor.withValues(alpha: 0.7),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.close,
                            size: closeSize,
                            color: textColor,
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              else ...[
                // Close button (mobile)
                Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: EdgeInsets.only(top: closePad - 10, right: closePad - 10),
                    child: Semantics(
                      button: true,
                      label: 'Close',
                      child: GestureDetector(
                        onTap: () => Navigator.of(dialogContext).pop(false),
                        behavior: HitTestBehavior.opaque,
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: Center(
                            child: Icon(
                              Icons.close,
                              size: closeSize,
                              color: secondaryTextColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // Illustration (mobile)
                Image.asset(
                  'assets/illustrations/enroll.png',
                  width: imgWidth,
                  height: imgHeight,
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) {
                    return Container(
                      width: imgWidth,
                      height: imgHeight,
                      decoration: BoxDecoration(
                        color: featureBgColor,
                        borderRadius: BorderRadius.circular(fallbackRadius),
                      ),
                      child: Icon(
                        Icons.play_circle_outline,
                        size: fallbackIconSize,
                        color: iconColor,
                      ),
                    );
                  },
                ),
              ],

              // Content section - overlaps image on tablet
              Container(
                width: isTablet ? double.infinity : null,
                transform: isTablet ? Matrix4.translationValues(0, -50, 0) : null,
                decoration: isTablet
                    ? BoxDecoration(
                        color: dialogBgColor,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                      )
                    : null,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(height: isTablet ? 20 : 16),

              // Title
              Text(
                Platform.isIOS ? 'View ${package.type ?? ''}\nPackage' : 'Get the ${package.type ?? ''}\nPackage',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontWeight: FontWeight.w500,
                  fontSize: titleSize,
                  height: isTablet ? 1.25 : 1.1,
                  letterSpacing: -0.18,
                  color: textColor,
                ),
              ),

              SizedBox(height: isTablet ? 10 : 12),

              // Description
              if (package.description != null)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: descPadH),
                  child: Text(
                    package.description!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontWeight: FontWeight.w400,
                      fontSize: descSize,
                      height: isTablet ? 1.4 : 1.05,
                      letterSpacing: -0.18,
                      color: secondaryTextColor,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),

              SizedBox(height: isTablet ? 14 : 16),

              // Package details box
              Container(
                margin: EdgeInsets.symmetric(horizontal: boxMarginH),
                padding: EdgeInsets.all(boxPad),
                decoration: BoxDecoration(
                  color: boxBgColor,
                  borderRadius: BorderRadius.circular(boxRadius),
                  border: isTablet ? null : Border.all(
                    color: borderColor,
                    width: 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      package.name,
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontWeight: FontWeight.w600,
                        fontSize: pkgNameSize,
                        color: textColor,
                      ),
                    ),
                    SizedBox(height: isTablet ? 20 : 12),
                    if ((_bundleContents[package.packageId] ?? const []).isNotEmpty) ...[
                      BundleContents(
                        items: _bundleContents[package.packageId]!,
                        isDark: isDark,
                        isTablet: isTablet,
                      ),
                      SizedBox(height: isTablet ? 16 : 10),
                    ],
                    // Features
                    if (package.features != null && package.features!.isNotEmpty)
                      ...package.features!.take(4).map((feature) => Padding(
                        padding: EdgeInsets.only(bottom: featureGap),
                        child: _buildPopupFeatureItem(feature, isDark, textColor, iconColor, featureBgColor,
                          isTablet: isTablet,
                          iconSize: featureIconSize,
                          checkSize: featureCheckSize,
                          textSize: featureTextSize,
                          iconGap: featureIconGap,
                        ),
                      ))
                    else ...[
                      _buildPopupFeatureItem('Full access to ${package.type?.toLowerCase() ?? ''} content', isDark, textColor, iconColor, featureBgColor,
                        isTablet: isTablet, iconSize: featureIconSize, checkSize: featureCheckSize, textSize: featureTextSize, iconGap: featureIconGap),
                      SizedBox(height: featureGap),
                      _buildPopupFeatureItem('Expert faculty guidance', isDark, textColor, iconColor, featureBgColor,
                        isTablet: isTablet, iconSize: featureIconSize, checkSize: featureCheckSize, textSize: featureTextSize, iconGap: featureIconGap),
                      SizedBox(height: featureGap),
                      _buildPopupFeatureItem('24/7 doubt resolution support', isDark, textColor, iconColor, featureBgColor,
                        isTablet: isTablet, iconSize: featureIconSize, checkSize: featureCheckSize, textSize: featureTextSize, iconGap: featureIconGap),
                    ],
                    SizedBox(height: isTablet ? 24 : 16),
                    // Tier selector + price (wrapped in StatefulBuilder so price updates on tier change)
                    StatefulBuilder(
                      builder: (context, setDialogState) {
                        final selectedTier = hasTiers ? package.tiers![_selectedTierIndex] : null;
                        final dialogDisplayPrice = hasTiers
                            ? selectedTier!.effectivePrice
                            : (package.isOnSale && package.salePrice != null ? package.salePrice! : package.price);
                        final dialogDisplayDuration = hasTiers ? selectedTier!.durationDays : package.durationDays;

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (hasTiers) ...[
                              Divider(height: 1, thickness: 1, color: borderColor),
                              SizedBox(height: isTablet ? 16 : 12),
                              Text(
                                'Choose your plan',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontWeight: FontWeight.w600,
                                  fontSize: isTablet ? 16 : 13,
                                  color: textColor,
                                ),
                              ),
                              SizedBox(height: isTablet ? 12 : 8),
                              PlanPicker(
                                package: package,
                                selectedPosition: _selectedTierIndex,
                                isDark: isDark,
                                isTablet: isTablet,
                                onSelected: (i) {
                                  setState(() => _selectedTierIndex = i);
                                  setDialogState(() {});
                                },
                              ),
                              SizedBox(height: isTablet ? 16 : 12),
                            ],
                            Divider(height: 1, thickness: 1, color: borderColor),
                            SizedBox(height: isTablet ? 24 : 16),
                            // Price
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(
                                  _formatPrice(dialogDisplayPrice),
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontWeight: FontWeight.w400,
                                    fontSize: priceSize,
                                    height: 1.0,
                                    letterSpacing: -0.18,
                                    color: textColor,
                                  ),
                                ),
                                if (dialogDisplayDuration != null) ...[
                                  SizedBox(width: isTablet ? 12 : 8),
                                  Text(
                                    '/ ${_formatDuration(dialogDisplayDuration)}',
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontWeight: FontWeight.w400,
                                      fontSize: durationSize,
                                      color: textColor.withValues(alpha: 0.5),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            if (hasTiers && (selectedTier!.originalPrice ?? selectedTier.price) > selectedTier.effectivePrice) ...[
                              SizedBox(height: isTablet ? 4 : 2),
                              Text(
                                '${_formatPrice(selectedTier.originalPrice ?? selectedTier.price)} (${(((selectedTier.originalPrice ?? selectedTier.price) - selectedTier.effectivePrice) * 100 ~/ (selectedTier.originalPrice ?? selectedTier.price))}% off)',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontWeight: FontWeight.w400,
                                  fontSize: saleSize,
                                  color: const Color(0xFF4CAF50),
                                  decoration: TextDecoration.lineThrough,
                                  decorationColor: secondaryTextColor,
                                ),
                              ),
                            ] else if (package.isOnSale) ...[
                              SizedBox(height: isTablet ? 8 : 4),
                              Text(
                                'Limited Time Offer',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontWeight: FontWeight.w400,
                                  fontSize: saleSize,
                                  color: secondaryTextColor,
                                ),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                    SizedBox(height: isTablet ? 28 : 16),
                    // Credited combo offer — the better deal leads, since this
                    // is the moment the customer is choosing what to buy.
                    ComboOfferSection(
                      packageId: package.packageId,
                      isCombo: package.isCombo,
                      isPurchased: package.isPurchased,
                      isDark: isDark,
                      isTablet: isTablet,
                      onTake: (offer) {
                        Navigator.of(dialogContext).pop(false);
                        _takeComboOffer(offer);
                      },
                    ),
                    // Enroll Now button
                    SizedBox(
                      width: double.infinity,
                      height: btnHeight,
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.of(dialogContext).pop(true);
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: buttonColor,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(btnRadius),
                          ),
                          elevation: 0,
                          padding: EdgeInsets.symmetric(horizontal: btnPadH, vertical: btnPadV),
                        ),
                        child: Text(
                          Platform.isIOS ? 'Learn More' : 'Enroll Now',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            fontWeight: FontWeight.w500,
                            fontSize: btnFontSize,
                            letterSpacing: -0.18,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: isTablet ? 14 : 8),
                    // See All Packages button
                    SizedBox(
                      width: double.infinity,
                      height: btnHeight,
                      child: OutlinedButton(
                        onPressed: () {
                          Navigator.of(dialogContext).pop(false);
                          context.push('/all-packages');
                        },
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(
                            color: buttonColor,
                            width: isTablet ? 1.5 : 1,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(btnRadius),
                          ),
                          padding: EdgeInsets.symmetric(horizontal: btnPadH, vertical: btnPadV),
                        ),
                        child: Text(
                          'See All Packages',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            fontWeight: FontWeight.w500,
                            fontSize: btnFontSize,
                            letterSpacing: -0.18,
                            color: buttonColor,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              SizedBox(height: isTablet ? 0 : 24),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPopupFeatureItem(String text, bool isDark, Color textColor, Color iconColor, Color featureBgColor, {
    bool isTablet = false,
    double? iconSize,
    double? checkSize,
    double? textSize,
    double? iconGap,
  }) {
    final circleSize = iconSize ?? (isTablet ? 20.0 : 16.0);
    final checkIconSize = checkSize ?? (isTablet ? 13.0 : 10.0);
    final fontSize = textSize ?? (isTablet ? 15.0 : 12.0);
    final gap = iconGap ?? (isTablet ? 10.0 : 8.0);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: circleSize,
          height: circleSize,
          margin: EdgeInsets.only(top: isTablet ? 4 : 2),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: featureBgColor,
          ),
          child: Center(
            child: Icon(
              Icons.check,
              size: checkIconSize,
              color: iconColor,
            ),
          ),
        ),
        SizedBox(width: gap),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontFamily: 'Poppins',
              fontWeight: FontWeight.w400,
              fontSize: fontSize,
              height: isTablet ? 1.45 : 1.2,
              color: textColor,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _processPayment() async {
    if (_package == null) return;

    // Show billing address bottom sheet before payment
    Address? savedAddress;
    try {
      final user = await UserService().getProfile();
      if (user.billingAddress != null && user.billingAddress!.isNotEmpty) {
        savedAddress = Address.fromJson(user.billingAddress!);
      }
    } catch (_) {}

    if (!mounted) return;

    final hasTiers = _package!.hasTiers && _package!.tiers != null && _package!.tiers!.isNotEmpty;
    final addressResult = await showAddressSheet(
      context,
      initialAddress: savedAddress,
      couponPurchaseType: 'package',
      couponProductId: _package!.packageId,
      couponTierIndex: hasTiers ? _selectedServerTierIndex : null,
    );

    if (addressResult == null || !mounted) return;
    final billingAddress = addressResult['billing'] as Address;
    final couponCode = addressResult['coupon_code'] as String?;
    final termsAccepted = addressResult['terms_accepted'] as bool?;

    setState(() => _isProcessing = true);
    // Kept for a confirmation that ends after the student left this page.
    final messenger = ScaffoldMessenger.maybeOf(context);
    final dashboard = context.read<DashboardProvider>();
    final title = _package!.name;

    try {
      // Step 1: Create Zoho payment session
      final paymentSession = await _dashboardService.createPackagePaymentSession(
        _package!.packageId,
        billingAddress: billingAddress.toJson(),
        tierIndex: hasTiers ? _selectedServerTierIndex : null,
        couponCode: couponCode,
        termsAccepted: termsAccepted,
      );

      if (!mounted) return;

      // Step 2: Show the payment page, with what is being bought under it
      // (the plan, and whether it is a renewal) and the tester price when
      // the server set one. Its own "Leave payment?" takes over.
      _paymentGuard.currentState?.closeQuestion();
      final result = await openPaymentPage(
        context,
        session: paymentSession,
        summary: CheckoutSummary(
          title: _package!.name,
          detail: _planSummary(_package!),
        ),
      );

      // Step 3: Handle payment response. A payment that went through is
      // verified once even if this page has gone meanwhile (Leave, or a
      // link replaced the screens), as on session detail: a SnackBar then
      // says how it ended and Home's access refreshes.
      if (result != null) {
        if (result.isSuccess) {
          if (mounted) setState(() => _confirmingPayment = true);
          // Verify payment with backend
          final verification = await PaymentBackGuard.confirmPaid(
            verify: () => _dashboardService.verifyPackagePayment(
              paymentSessionId: result.paymentSessionId!,
              paymentId: result.paymentId!,
              signature: result.signature,
            ),
            confirmed: (answer) => answer.success,
            onScreen: () => mounted,
            messenger: messenger,
            afterLeavingText: (ok) => PackageAccessScreen.afterLeavingText(ok, title),
            guard: () => _paymentGuard.currentState,
            onConfirmedAfterLeaving: dashboard.refresh,
          );
          if (verification == null) return; // page gone: already reported
          if (verification.success && mounted) {
            setState(() => _isProcessing = false);
            // Navigate to congratulations screen with purchase ID
            context.go('/success?purchaseId=${verification.purchaseId}');
          } else if (mounted) {
            _showError('Payment verification failed. Please contact support.');
          }
        } else if (!mounted) {
          return;
        } else if (result.isFailed) {
          _showError(result.errorMessage?.isNotEmpty == true
              ? 'Payment failed: ${result.errorMessage}'
              : 'Payment failed. Please try again.');
        } else if (result.isCancelled) {
          _showInfo('Payment cancelled');
        }
      }
    } catch (e) {
      _paymentGuard.currentState?.closeQuestion();
      if (mounted) {
        _showError(e.toString().replaceAll('Exception: ', ''));
      }
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _confirmingPayment = false;
        });
      }
    }
  }

  /// The selected plan, as the checkout states it: "12 months", or
  /// "Renewal · 12 months" when the student already owns the package.
  String? _planSummary(PackageModel package) {
    final plan = package.hasPlanOptions
        ? tierDisplayTitle(package.planOptions[_selectedTierIndex.clamp(0, package.planOptions.length - 1)])
        : formatPlanDuration(package.durationDays);
    if (plan.isEmpty) return package.isPurchased ? 'Renewal' : null;
    return package.isPurchased ? 'Renewal · $plan' : plan;
  }

  void _showError(String message) {
    if (!mounted) return;
    showAppDialog(context, message: message.replaceAll('Exception: ', ''), type: AppDialogType.info);
  }

  void _showInfo(String message) {
    if (!mounted) return;
    showAppDialog(context, message: message, type: AppDialogType.info);
  }

  /// Bigger plan or the Combo for a package the student owns, with unused
  /// days credited (the web store's "Upgrade Plan").
  Future<void> _showUpgradeOptions(PackageModel package) async {
    final result = await showUpgradeOptionsSheet(
      context,
      packageId: package.packageId,
      currentTierIndex: package.ownedTierIndex,
    );
    if (result == true && mounted) {
      _loadPackageData();
      context.read<DashboardProvider>().refresh();
    }
  }

  Future<void> _showUpgradeSheet(PackageModel package) async {
    final currentIdx = package.currentTier?.tierIndex ?? package.currentTierIndex;
    if (currentIdx == null) return;

    final result = await showTierChangeSheet(
      context,
      package: package,
      currentTierIndex: currentIdx,
    );

    if (result == true && mounted) {
      // Reload package data to reflect the upgrade
      _loadPackageData();
      context.read<DashboardProvider>().refresh();
    }
  }

  /// The shared back button, as tall as the old tile so the header keeps
  /// its height. Pops, or goes Home when nothing is under this screen.
  Widget _buildBackButton(Color surfaceColor, Color borderColor, Color textColor, bool isTablet) {
    return AppBackButton(color: textColor, height: isTablet ? 54 : 44);
  }

  /// "Back" on the unavailable state: the same as the back button and
  /// Android's Back (asks this screen's PopScope first; Home when nothing is
  /// under it, as before).
  void _leave() => AppBack.press(context);

  Widget _buildUnavailable({
    required Color backgroundColor,
    required Color textColor,
    required Color secondaryTextColor,
    required Color buttonColor,
    required Color iconColor,
    required bool isTablet,
    required double hPadding,
  }) {
    return Scaffold(
      backgroundColor: backgroundColor,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: hPadding + 16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.inventory_2_outlined,
                    size: isTablet ? 60 : 48, color: secondaryTextColor),
                SizedBox(height: isTablet ? 20 : 16),
                Text(
                  'This package is not available',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: isTablet ? 22 : 18,
                    fontWeight: FontWeight.w600,
                    color: textColor,
                  ),
                ),
                SizedBox(height: isTablet ? 12 : 8),
                Text(
                  'It may have been replaced or is no longer offered. '
                  'Your current plans are under Manage Plans in your profile.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: isTablet ? 16 : 14,
                    color: secondaryTextColor,
                    height: 1.5,
                  ),
                ),
                SizedBox(height: isTablet ? 32 : 28),
                ElevatedButton(
                  onPressed: () => context.pushReplacement('/all-packages'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: buttonColor,
                    padding: EdgeInsets.symmetric(
                        horizontal: isTablet ? 40 : 32,
                        vertical: isTablet ? 16 : 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(
                    'See all packages',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: isTablet ? 18 : 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _leave,
                  child: Text(
                    'Go back',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: isTablet ? 16 : 14,
                      color: iconColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final themeProvider = Provider.of<ThemeProvider>(context);
    final isDark = themeProvider.isDarkMode;
    final isTablet = ResponsiveHelper.isTablet(context);

    // Theme-aware colors
    final backgroundColor = isDark ? AppColors.darkBackground : Colors.white;
    final textColor = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondaryTextColor = isDark ? AppColors.darkTextSecondary : const Color(0xFF666666);
    final cardBgColor = isDark ? AppColors.darkCardBackground : const Color(0xFFF8FAFC);
    final surfaceColor = isDark ? AppColors.darkSurface : Colors.white;
    final borderColor = isDark ? AppColors.darkDivider : const Color(0xFFE8EEF4);
    final iconBgColor = isDark ? const Color(0xFF1A3A5C) : const Color(0xFFDCEAF7);
    final iconColor = isDark ? const Color(0xFF00BEFA) : const Color(0xFF1847A2);
    final buttonColor = isDark ? const Color(0xFF0047CF) : const Color(0xFF0000D1);
    final priceColor = isDark ? const Color(0xFF00BEFA) : const Color(0xFF1847A2);

    final hPadding = isTablet ? ResponsiveHelper.horizontalPadding(context) : 16.0;

    if (_isLoading) {
      return Scaffold(
        backgroundColor: backgroundColor,
        body: PackageDetailSkeleton(
          isDark: isDark,
          isTablet: isTablet,
          topPadding: topPadding,
          hPadding: hPadding,
        ),
      );
    }

    if (_unavailable) {
      return _buildUnavailable(
        backgroundColor: backgroundColor,
        textColor: textColor,
        secondaryTextColor: secondaryTextColor,
        buttonColor: buttonColor,
        iconColor: iconColor,
        isTablet: isTablet,
        hPadding: hPadding,
      );
    }

    if (_error != null || _package == null) {
      return Scaffold(
        backgroundColor: backgroundColor,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: topPadding + (isTablet ? 20 : 16), left: hPadding, right: hPadding),
              child: _buildBackButton(surfaceColor, borderColor, textColor, isTablet),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _loadPackageData,
                child: PurchaseStateMessage(
                  icon: Icons.wifi_off_rounded,
                  title: 'Could not load this package',
                  message: 'Check your connection and try again.',
                  onAction: _loadPackageData,
                  isDark: isDark,
                  isTablet: isTablet,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final package = _package!;

    // A package whose earlier access ended (refund, dispute, admin action)
    // is shown exactly like one never bought: buyable, content locked, with
    // one quiet line about the earlier access further down.

    final hasTiers = package.hasTiers && package.tiers != null && package.tiers!.isNotEmpty;
    final selectedTier = hasTiers ? package.tiers![_selectedTierIndex] : null;
    final displayPrice = hasTiers
        ? selectedTier!.effectivePrice
        : (package.isOnSale && package.salePrice != null ? package.salePrice! : package.price);
    final displayDuration = hasTiers ? selectedTier!.durationDays : package.durationDays;
    final originalForDiscount = hasTiers ? (selectedTier!.originalPrice ?? selectedTier.price) : package.originalPrice;
    final discount = _calculateDiscount(displayPrice, originalForDiscount);

    // From "Buy" until the payment is confirmed, Back asks "Leave payment?"
    // (never a silent hold); the payment page itself asks on its own.
    return PaymentBackGuard(
      key: _paymentGuard,
      busy: _isProcessing,
      confirming: _confirmingPayment,
      startingText: PaymentBackGuard.startingMessageFor('this package'),
      child: Scaffold(
      backgroundColor: backgroundColor,
      body: Stack(
        children: [
          // Main scrollable content
          RefreshIndicator(
            onRefresh: _loadPackageData,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: ResponsiveHelper.getMaxContentWidth(context)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header with back button
                    Container(
                      padding: EdgeInsets.only(top: topPadding + (isTablet ? 20 : 16), left: hPadding, right: hPadding),
                      child: Row(
                        children: [
                          _buildBackButton(surfaceColor, borderColor, textColor, isTablet),
                          SizedBox(width: isTablet ? 20 : 16),
                          Expanded(
                            child: Text(
                              'Course Details',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: isTablet ? 25 : 20,
                                fontWeight: FontWeight.w600,
                                color: textColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    SizedBox(height: isTablet ? 30 : 24),

                    // Course Banner
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: hPadding),
                      child: Container(
                        width: double.infinity,
                        height: (isTablet ? 225 : 180) * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(isTablet ? 26 : 20),
                          gradient: LinearGradient(
                            begin: const Alignment(-0.85, 0),
                            end: const Alignment(0.85, 0),
                            colors: isDark
                                ? [const Color(0xFF0D2A5C), const Color(0xFF1A5A9E)]
                                : [const Color(0xFF1847A2), const Color(0xFF8EC6FF)],
                            stops: const [0.3469, 0.7087],
                          ),
                        ),
                        child: Stack(
                          children: [
                            // Background pattern
                            Positioned(
                              right: -20,
                              bottom: -20,
                              child: Opacity(
                                opacity: 0.1,
                                child: Icon(
                                  package.isPractical ? Icons.science : (package.isBundle ? Icons.workspaces_outline : Icons.school),
                                  size: isTablet ? 225 : 180,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            // Content
                            Padding(
                              padding: EdgeInsets.all(isTablet ? 26 : 20),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    padding: EdgeInsets.symmetric(horizontal: isTablet ? 16 : 12, vertical: isTablet ? 8 : 6),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Text(
                                      '${packageTypeLabel(package).toUpperCase()} PACKAGE',
                                      style: TextStyle(
                                        fontFamily: 'Poppins',
                                        fontSize: isTablet ? 14 : 11,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                        letterSpacing: 1,
                                      ),
                                    ),
                                  ),
                                  SizedBox(height: isTablet ? 16 : 12),
                                  Text(
                                    package.name,
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontSize: isTablet ? 30 : 24,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                      height: 1.2,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const Spacer(),
                                  Row(
                                    children: [
                                      if (displayDuration != null) ...[
                                        Icon(Icons.access_time, size: isTablet ? 20 : 16, color: Colors.white70),
                                        SizedBox(width: isTablet ? 8 : 6),
                                        Flexible(
                                          child: Text(
                                            '${_formatDuration(displayDuration)} Access',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontFamily: 'Poppins',
                                              fontSize: isTablet ? 16 : 13,
                                              color: Colors.white70,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    SizedBox(height: isTablet ? 30 : 24),

                    // Theory / Practical / Combo choice for this subject
                    if (_siblings.length > 1) ...[
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: hPadding),
                        child: Text(
                          'Choose your package',
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: isTablet ? 22 : 18,
                            fontWeight: FontWeight.w600,
                            color: textColor,
                          ),
                        ),
                      ),
                      SizedBox(height: isTablet ? 16 : 12),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: hPadding),
                        child: PackageTypeSwitcher(
                          packages: _siblings,
                          selectedPackageId: package.packageId,
                          bundleContents: _bundleContents,
                          isDark: isDark,
                          isTablet: isTablet,
                          onSelected: _switchPackage,
                        ),
                      ),
                      SizedBox(height: isTablet ? 22 : 16),
                    ],

                    // What a combo includes, from the server's bundle list
                    if ((_bundleContents[package.packageId] ?? const []).isNotEmpty) ...[
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: hPadding),
                        child: Container(
                          width: double.infinity,
                          padding: EdgeInsets.all(isTablet ? 20 : 16),
                          decoration: BoxDecoration(
                            color: cardBgColor,
                            borderRadius: BorderRadius.circular(isTablet ? 18 : 14),
                            border: Border.all(color: borderColor, width: 1),
                          ),
                          child: BundleContents(
                            items: _bundleContents[package.packageId]!,
                            isDark: isDark,
                            isTablet: isTablet,
                          ),
                        ),
                      ),
                      SizedBox(height: isTablet ? 22 : 16),
                    ],

                    // Plan (tier) selector
                    if (hasTiers) ...[
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: hPadding),
                        child: Text(
                          package.isPurchased ? 'Choose a plan to renew or extend' : 'Choose your plan',
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: isTablet ? 22 : 18,
                            fontWeight: FontWeight.w600,
                            color: textColor,
                          ),
                        ),
                      ),
                      SizedBox(height: isTablet ? 16 : 12),
                      PlanPicker(
                        package: package,
                        selectedPosition: _selectedTierIndex,
                        isDark: isDark,
                        isTablet: isTablet,
                        horizontal: true,
                        horizontalPadding: EdgeInsets.symmetric(horizontal: hPadding),
                        onSelected: (i) => setState(() => _selectedTierIndex = i),
                      ),
                      SizedBox(height: isTablet ? 16 : 12),
                    ],

                    // The plan the customer owns, when it ends, what a
                    // renewal does, and the way up (bigger plan or Combo).
                    if (package.isPurchased) ...[
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: hPadding),
                        child: _buildOwnedPlanNote(package, textColor, secondaryTextColor, isTablet),
                      ),
                      if (!WebStoreLauncher.shouldUseWebStore) ...[
                        SizedBox(height: isTablet ? 14 : 12),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: hPadding),
                          child: _buildUpgradeEntry(package, isDark, secondaryTextColor, isTablet),
                        ),
                      ],
                      SizedBox(height: isTablet ? 22 : 16),
                    ] else if (package.earlierAccessNote != null) ...[
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: hPadding),
                        child: EarlierAccessNote(
                          note: package.earlierAccessNote!,
                          isDark: isDark,
                          isTablet: isTablet,
                        ),
                      ),
                      SizedBox(height: isTablet ? 22 : 16),
                    ] else if (hasTiers)
                      SizedBox(height: isTablet ? 10 : 8),

                    // Course Overview
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: hPadding),
                      child: Text(
                        'Course Overview',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: isTablet ? 22 : 18,
                          fontWeight: FontWeight.w600,
                          color: textColor,
                        ),
                      ),
                    ),

                    SizedBox(height: isTablet ? 16 : 12),

                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: hPadding),
                      child: Text(
                        package.description ?? 'Master your medical education with our comprehensive ${package.type?.toLowerCase() ?? ''} package. This course covers all essential topics with expert faculty guidance and structured learning paths.',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: isTablet ? 17 : 14,
                          fontWeight: FontWeight.w400,
                          color: secondaryTextColor,
                          height: 1.5,
                        ),
                      ),
                    ),

                    SizedBox(height: isTablet ? 30 : 24),

                    // What's Included
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: hPadding),
                      child: Text(
                        'What\'s Included',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: isTablet ? 22 : 18,
                          fontWeight: FontWeight.w600,
                          color: textColor,
                        ),
                      ),
                    ),

                    SizedBox(height: isTablet ? 20 : 16),

                    // Feature Cards from package features
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: hPadding),
                      child: Column(
                        children: _buildFeatureCards(package, isDark, textColor, cardBgColor, borderColor, iconBgColor, iconColor, isTablet: isTablet),
                      ),
                    ),

                    SizedBox(height: isTablet ? 30 : 24),

                    // Space for bottom button
                    SizedBox(height: bottomPadding + (isTablet ? 150 : 120)),
                  ],
                ),
              ),
            ),
          ),
          ),

          // Loading overlay
          if (_isProcessing)
            Container(
              color: Colors.black.withValues(alpha: 0.5),
              child: const Center(
                child: CircularProgressIndicator(
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
            ),

          // Bottom Buy Section
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: EdgeInsets.only(
                left: isTablet ? 26 : 20,
                right: isTablet ? 26 : 20,
                top: isTablet ? 20 : 16,
                bottom: bottomPadding + (isTablet ? 20 : 16),
              ),
              decoration: BoxDecoration(
                color: surfaceColor,
                boxShadow: [
                  BoxShadow(
                    color: isDark ? Colors.black.withValues(alpha: 0.3) : Colors.black.withValues(alpha: 0.08),
                    blurRadius: 20,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: ResponsiveHelper.getMaxContentWidth(context)),
                  child: Row(
                    children: [
                      // Price, and the plan it buys
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    _formatPrice(displayPrice),
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontSize: isTablet ? 35 : 28,
                                      fontWeight: FontWeight.w400,
                                      color: priceColor,
                                    ),
                                  ),
                                  if (originalForDiscount != null && originalForDiscount > displayPrice) ...[
                                    SizedBox(width: isTablet ? 10 : 8),
                                    Padding(
                                      padding: EdgeInsets.only(bottom: isTablet ? 6 : 4),
                                      child: Text(
                                        _formatPrice(originalForDiscount),
                                        maxLines: 1,
                                        style: TextStyle(
                                          fontFamily: 'Poppins',
                                          fontSize: isTablet ? 20 : 16,
                                          fontWeight: FontWeight.w400,
                                          color: textColor.withValues(alpha: 0.4),
                                          decoration: TextDecoration.lineThrough,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (_planSummary(package) != null || discount > 0) ...[
                              SizedBox(height: isTablet ? 3 : 2),
                              Wrap(
                                spacing: 6,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (discount > 0) ...[
                                    Container(
                                      padding: EdgeInsets.symmetric(horizontal: isTablet ? 10 : 8, vertical: isTablet ? 3 : 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF4CAF50).withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(isTablet ? 6 : 4),
                                      ),
                                      child: Text(
                                        '$discount% OFF',
                                        style: TextStyle(
                                          fontFamily: 'Poppins',
                                          fontSize: isTablet ? 14 : 11,
                                          fontWeight: FontWeight.w600,
                                          color: const Color(0xFF4CAF50),
                                        ),
                                      ),
                                    ),
                                  ],
                                  if (_planSummary(package) != null)
                                    Text(
                                      _planSummary(package)!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: 'Poppins',
                                        fontSize: isTablet ? 14 : 12,
                                        fontWeight: FontWeight.w500,
                                        color: secondaryTextColor,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Buy / Upgrade Button
                      Builder(
                        builder: (context) {
                          // Compare server tier indices, not list positions.
                          final currentIdx = package.ownedTierIndex;
                          final selectedIdx = _selectedServerTierIndex;
                          final canUpgrade = hasTiers &&
                              package.isPurchased &&
                              currentIdx != null &&
                              selectedIdx != null &&
                              selectedIdx > currentIdx;
                          // Owning the selected plan (or a single-plan package)
                          // no longer dead-ends on a disabled "Current Plan":
                          // it can be renewed / extended.
                          final isRenewal = package.isPurchased &&
                              !canUpgrade &&
                              (!hasTiers || currentIdx == null || selectedIdx == currentIdx);

                          final busy = _isProcessing || _checkoutBusy;
                          final VoidCallback? onTap;
                          if (busy) {
                            onTap = null;
                          } else if (WebStoreLauncher.shouldUseWebStore) {
                            onTap = () => WebStoreLauncher.openProductPage(
                                  context,
                                  productType: 'packages',
                                  productId: package.packageId,
                                  tierIndex: selectedIdx,
                                  intent: isRenewal ? 'renew' : null,
                                );
                          } else if (canUpgrade) {
                            onTap = () => _guardCheckout(() => _showUpgradeSheet(package));
                          } else if (isRenewal) {
                            onTap = () => _guardCheckout(_processPayment);
                          } else {
                            onTap = () => _guardCheckout(_showPaymentPopup);
                          }

                          final label = isRenewal
                              ? 'Renew / Extend'
                              : canUpgrade
                                  ? (WebStoreLauncher.shouldUseWebStore ? 'Change Plan' : 'Upgrade')
                                  : (WebStoreLauncher.shouldUseWebStore ? 'Learn More' : 'Buy Now');

                          return Semantics(
                            button: true,
                            enabled: onTap != null,
                            label: label,
                            excludeSemantics: true,
                            child: GestureDetector(
                            onTap: onTap,
                            child: AnimatedOpacity(
                              duration: const Duration(milliseconds: 150),
                              opacity: busy ? 0.6 : 1,
                              child: Container(
                              width: isTablet ? 200 : 160,
                              height: isTablet ? 66 : 54,
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              decoration: BoxDecoration(
                                color: buttonColor,
                                borderRadius: BorderRadius.circular(isTablet ? 21 : 16),
                                boxShadow: [
                                  BoxShadow(
                                    color: buttonColor.withValues(alpha: 0.3),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Center(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (busy)
                                      const Padding(
                                        padding: EdgeInsets.only(right: 8),
                                        child: SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                        ),
                                      )
                                    else if (WebStoreLauncher.shouldUseWebStore)
                                      const Padding(
                                        padding: EdgeInsets.only(right: 6),
                                        child: Icon(Icons.open_in_new, color: Colors.white, size: 16),
                                      ),
                                    Flexible(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          label,
                                          maxLines: 1,
                                          style: TextStyle(
                                            fontFamily: 'Poppins',
                                            fontSize: isTablet ? 22 : 18,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white,
                                          ),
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
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildOwnedPlanNote(PackageModel package, Color textColor, Color secondaryTextColor, bool isTablet) {
    final ownedPos = package.planPositionForTierIndex(package.ownedTierIndex);
    final planLabel = ownedPos != null
        ? tierDisplayTitle(package.planOptions[ownedPos])
        : formatPlanDuration(package.durationDays);
    final endsAtIso = package.currentTier?.expiresAt ?? package.expiresAt;
    final endsOn = formatPlanDate(endsAtIso);
    final daysLeft = package.currentTier?.daysRemaining;
    final parts = <String>[
      if (planLabel.isNotEmpty) 'Your plan: $planLabel',
      if (endsOn != null) 'ends $endsOn${daysLeft != null ? ' ($daysLeft ${daysLeft == 1 ? 'day' : 'days'} left)' : ''}',
    ];

    // What the bottom button will do with the selected plan: a renewal adds
    // the plan after the current end date (no paid day is lost); a bigger
    // plan is an upgrade, credited for the unused days.
    final selectedIdx = _selectedServerTierIndex;
    final ownedIdx = package.ownedTierIndex;
    final isUpgrade = package.hasPlanOptions &&
        ownedIdx != null &&
        selectedIdx != null &&
        selectedIdx > ownedIdx;
    final howItWorks = isUpgrade
        ? 'Upgrade switches you now to the bigger plan, with your unused days credited.'
        : renewalNote(package.durationForPlan(_selectedTierIndex), endsAtIso);

    final small = TextStyle(fontFamily: 'Poppins', fontSize: isTablet ? 15 : 13, color: secondaryTextColor, height: 1.45);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.event_available_outlined, size: isTablet ? 20 : 18, color: const Color(0xFF4CAF50)),
        SizedBox(width: isTablet ? 10 : 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (parts.isNotEmpty)
                Text(
                  '${parts.join(', ')}.',
                  style: small.copyWith(color: textColor, fontWeight: FontWeight.w500),
                ),
              const SizedBox(height: 4),
              Text.rich(
                TextSpan(children: [
                  TextSpan(
                    text: isUpgrade ? 'Upgrade: ' : 'Renew / Extend: ',
                    style: small.copyWith(color: textColor, fontWeight: FontWeight.w600),
                  ),
                  TextSpan(text: howItWorks, style: small),
                ]),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// "Upgrade plan" for an owner: a bigger plan or the Combo this package
  /// belongs to, credited for unused days. Opens the options sheet that My
  /// Orders and the profile already use, so the offer reads the same.
  Widget _buildUpgradeEntry(PackageModel package, bool isDark, Color secondaryTextColor, bool isTablet) {
    final accent = isDark ? const Color(0xFF00BEFA) : const Color(0xFF0000D1);
    final busy = _checkoutBusy || _isProcessing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: busy ? null : () => _guardCheckout(() => _showUpgradeOptions(package)),
          icon: Icon(Icons.trending_up_rounded, size: isTablet ? 20 : 18),
          label: Text(
            'Upgrade plan',
            style: TextStyle(fontFamily: 'Poppins', fontSize: isTablet ? 16 : 14, fontWeight: FontWeight.w600),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: accent,
            side: BorderSide(color: accent.withValues(alpha: busy ? 0.4 : 1)),
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'A bigger plan or the Combo, with your unused days credited.',
          textAlign: TextAlign.center,
          style: TextStyle(fontFamily: 'Poppins', fontSize: isTablet ? 13 : 11.5, color: secondaryTextColor, height: 1.4),
        ),
      ],
    );
  }

  List<Widget> _buildFeatureCards(
    PackageModel package,
    bool isDark,
    Color textColor,
    Color cardBgColor,
    Color borderColor,
    Color iconBgColor,
    Color iconColor, {
    bool isTablet = false,
  }) {
    final features = package.features;

    if (features != null && features.isNotEmpty) {
      return features.map((feature) {
        return Padding(
          padding: EdgeInsets.only(bottom: isTablet ? 16 : 12),
          child: _buildFeatureCard(
            icon: _getFeatureIcon(feature),
            title: feature,
            subtitle: '',
            isDark: isDark,
            textColor: textColor,
            cardBgColor: cardBgColor,
            borderColor: borderColor,
            iconBgColor: iconBgColor,
            iconColor: iconColor,
            isTablet: isTablet,
          ),
        );
      }).toList();
    }

    // Default features if none provided
    final defaultFeatures = package.isPractical
        ? [
            {'icon': Icons.science_outlined, 'title': 'Practical Demonstrations', 'subtitle': 'Hands-on learning experience'},
            {'icon': Icons.live_tv_outlined, 'title': 'Live Sessions', 'subtitle': 'Interactive live classes'},
            {'icon': Icons.support_agent_outlined, 'title': 'Expert Support', 'subtitle': '24/7 doubt resolution'},
          ]
        : [
            {'icon': Icons.video_library_outlined, 'title': 'Video Lectures', 'subtitle': 'High-quality recorded content'},
            {'icon': Icons.menu_book_outlined, 'title': 'Study Materials', 'subtitle': 'Comprehensive notes & PDFs'},
            {'icon': Icons.support_agent_outlined, 'title': 'Expert Support', 'subtitle': '24/7 doubt resolution'},
          ];

    return defaultFeatures.map((f) {
      return Padding(
        padding: EdgeInsets.only(bottom: isTablet ? 16 : 12),
        child: _buildFeatureCard(
          icon: f['icon'] as IconData,
          title: f['title'] as String,
          subtitle: f['subtitle'] as String,
          isDark: isDark,
          textColor: textColor,
          cardBgColor: cardBgColor,
          borderColor: borderColor,
          iconBgColor: iconBgColor,
          iconColor: iconColor,
          isTablet: isTablet,
        ),
      );
    }).toList();
  }

  IconData _getFeatureIcon(String feature) {
    final lowerFeature = feature.toLowerCase();
    if (lowerFeature.contains('video') || lowerFeature.contains('lecture')) {
      return Icons.video_library_outlined;
    } else if (lowerFeature.contains('live') || lowerFeature.contains('session')) {
      return Icons.live_tv_outlined;
    } else if (lowerFeature.contains('note') || lowerFeature.contains('material') || lowerFeature.contains('pdf')) {
      return Icons.menu_book_outlined;
    } else if (lowerFeature.contains('test') || lowerFeature.contains('quiz') || lowerFeature.contains('mcq')) {
      return Icons.quiz_outlined;
    } else if (lowerFeature.contains('support') || lowerFeature.contains('doubt')) {
      return Icons.support_agent_outlined;
    } else if (lowerFeature.contains('practical') || lowerFeature.contains('lab')) {
      return Icons.science_outlined;
    } else {
      return Icons.check_circle_outline;
    }
  }

  Widget _buildFeatureCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool isDark,
    required Color textColor,
    required Color cardBgColor,
    required Color borderColor,
    required Color iconBgColor,
    required Color iconColor,
    bool isTablet = false,
  }) {
    return Container(
      padding: EdgeInsets.all(isTablet ? 20 : 16),
      decoration: BoxDecoration(
        color: cardBgColor,
        borderRadius: BorderRadius.circular(isTablet ? 18 : 14),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Row(
        children: [
          Container(
            width: isTablet ? 60 : 48,
            height: isTablet ? 60 : 48,
            decoration: BoxDecoration(
              color: iconBgColor,
              borderRadius: BorderRadius.circular(isTablet ? 16 : 12),
            ),
            child: Center(
              child: Icon(
                icon,
                size: isTablet ? 30 : 24,
                color: iconColor,
              ),
            ),
          ),
          SizedBox(width: isTablet ? 18 : 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: isTablet ? 19 : 15,
                    fontWeight: FontWeight.w600,
                    color: textColor,
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  SizedBox(height: isTablet ? 3 : 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: isTablet ? 16 : 13,
                      fontWeight: FontWeight.w400,
                      color: textColor.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Icon(
            Icons.check_circle,
            size: isTablet ? 27 : 22,
            color: const Color(0xFF4CAF50),
          ),
        ],
      ),
    );
  }
}
