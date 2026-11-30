import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core_ios/providers/theme_provider.dart';
import 'package:pgme/core_ios/theme/app_theme.dart';
import 'package:pgme/core_ios/models/package_model.dart';
import 'package:pgme/core_ios/services/dashboard_service.dart';
import 'package:pgme/features_ios/home/providers/dashboard_provider.dart';
import 'package:pgme/core_ios/utils/responsive_helper.dart';
import 'package:pgme/core_ios/utils/web_store_launcher.dart';
import 'package:pgme/core/utils/package_type_slug.dart';
import 'package:pgme/core/utils/purchase_display.dart';
import 'package:pgme/features_ios/purchase/widgets/purchase_states.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';

class PackageAccessScreen extends StatefulWidget {
  final String? packageId;
  final String? packageType; // 'Theory' or 'Practical'

  const PackageAccessScreen({super.key, this.packageId, this.packageType});

  @override
  State<PackageAccessScreen> createState() => _PackageAccessScreenState();
}

class _PackageAccessScreenState extends State<PackageAccessScreen>
    with WidgetsBindingObserver {
  bool _isProcessing = false;
  bool _isLoading = true;
  PackageModel? _package;
  String? _error;
  int _selectedTierIndex = 0;
  final DashboardService _dashboardService = DashboardService();

  /// The package asked for is not in the store (any more, or for this
  /// student): say so rather than show a different package.
  bool _unavailable = false;

  /// Set when this screen sends the student to the web store. The shared
  /// "awaiting purchase" flag is consumed by the home shell first, so this
  /// screen remembers on its own and reloads when the student comes back.
  bool _sentToWebStore = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadPackageData();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed &&
        (_sentToWebStore || WebStoreLauncher.awaitingExternalPurchase)) {
      _sentToWebStore = false;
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
      // at once, then confirm it from the server below (the home list can be
      // older than a purchase on the web store or an admin reset).
      final dashboardProvider = context.read<DashboardProvider>();
      if (dashboardProvider.packages.isNotEmpty) {
        setState(() {
          _package = dashboardProvider.packages.first;
          _selectedTierIndex = 0;
          _isLoading = false;
        });
      }
    }

    // A refresh keeps the page on screen; only the first load shows the
    // skeleton, and a failed refresh keeps what was there.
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
      // purchase on the web store, a refund, an admin reset).
      final packages = await _dashboardService.getPackages(
        subjectId: widget.packageId == null ? primarySubjectId : null,
        forceRefresh: true,
      );

      if (mounted) {
        PackageModel? foundPackage;
        if (widget.packageId != null) {
          // Find by packageId. A link can name a package that is gone or
          // hidden: say so rather than show another one.
          foundPackage = packages.where((p) => p.packageId == widget.packageId).firstOrNull;
          if (foundPackage == null) {
            setState(() {
              _unavailable = true;
              _isLoading = false;
            });
            return;
          }
        } else if (widget.packageType != null) {
          // Find by packageType (Theory or Practical) within the subject-filtered
          // results, on the stable slug so a renamed type still matches.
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
          final count = foundPackage?.tiers?.length ?? 0;
          _selectedTierIndex = keepPlan && count > 0 ? _selectedTierIndex.clamp(0, count - 1) : 0;
          _isLoading = false;
        });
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

  /// "6 months or 12 months" style plan lengths; the iOS app shows no prices.
  String _formatDuration(int? days) => formatPlanDuration(days);

  int _calculateDiscount(int price, int? originalPrice) {
    if (originalPrice == null || originalPrice <= price) return 0;
    return ((originalPrice - price) * 100 / originalPrice).round();
  }

  void _showPaymentPopup() async {
    if (_package == null) return;

    _sentToWebStore = true;
    WebStoreLauncher.openProductPage(
      context,
      productType: 'packages',
      productId: _package!.packageId,
    );
  }

  void _leave() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  Widget _buildBackButton(Color surfaceColor, Color borderColor, Color textColor, bool isTablet) {
    return Semantics(
      button: true,
      label: 'Back',
      child: GestureDetector(
        onTap: _leave,
        child: Container(
          width: isTablet ? 54 : 44,
          height: isTablet ? 54 : 44,
          decoration: BoxDecoration(
            color: surfaceColor,
            borderRadius: BorderRadius.circular(isTablet ? 16 : 12),
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Center(
            child: Icon(Icons.arrow_back_ios_new, size: isTablet ? 22 : 18, color: textColor),
          ),
        ),
      ),
    );
  }

  /// Error, unavailable and empty states keep the back button on top.
  Widget _buildStateScaffold({
    required Color backgroundColor,
    required Color surfaceColor,
    required Color borderColor,
    required Color textColor,
    required double topPadding,
    required double hPadding,
    required bool isTablet,
    required Widget child,
  }) {
    return Scaffold(
      backgroundColor: backgroundColor,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: topPadding + (isTablet ? 20 : 16), left: hPadding, right: hPadding),
            child: _buildBackButton(surfaceColor, borderColor, textColor, isTablet),
          ),
          Expanded(child: child),
        ],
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
      return _buildStateScaffold(
        backgroundColor: backgroundColor,
        surfaceColor: surfaceColor,
        borderColor: borderColor,
        textColor: textColor,
        topPadding: topPadding,
        hPadding: hPadding,
        isTablet: isTablet,
        child: PurchaseStateMessage(
          icon: Icons.inventory_2_outlined,
          title: 'This package is not available',
          message: 'It may have been replaced or is no longer offered.',
          actionLabel: 'See all packages',
          onAction: () => context.pushReplacement('/all-packages'),
          isDark: isDark,
          isTablet: isTablet,
        ),
      );
    }

    if (_error != null || _package == null) {
      return _buildStateScaffold(
        backgroundColor: backgroundColor,
        surfaceColor: surfaceColor,
        borderColor: borderColor,
        textColor: textColor,
        topPadding: topPadding,
        hPadding: hPadding,
        isTablet: isTablet,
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
      );
    }

    final package = _package!;

    // A package whose earlier access ended (refund, dispute, admin action)
    // is shown exactly like one never bought: Learn More to the web store,
    // content locked, and one quiet line about the earlier access.

    final hasTiers = package.hasTiers && package.tiers != null && package.tiers!.isNotEmpty;
    final selectedTier = hasTiers ? package.tiers![_selectedTierIndex] : null;
    final displayPrice = hasTiers
        ? selectedTier!.effectivePrice
        : (package.isOnSale && package.salePrice != null ? package.salePrice! : package.price);
    final displayDuration = hasTiers ? selectedTier!.durationDays : package.durationDays;
    final originalForDiscount = hasTiers ? (selectedTier!.originalPrice ?? selectedTier.price) : package.originalPrice;
    final discount = _calculateDiscount(displayPrice, originalForDiscount);

    return Scaffold(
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
                                  package.type == 'Practical' ? Icons.science : Icons.school,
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
                                      '${package.type?.toUpperCase() ?? 'COURSE'} PACKAGE',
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

                    // Tier Selector (if package has tiers)
                    if (hasTiers) ...[
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: hPadding),
                        child: Text(
                          'Select Duration',
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: isTablet ? 22 : 18,
                            fontWeight: FontWeight.w600,
                            color: textColor,
                          ),
                        ),
                      ),
                      SizedBox(height: isTablet ? 16 : 12),
                      SizedBox(
                        height: isTablet ? 120 : 100,
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          padding: EdgeInsets.symmetric(horizontal: hPadding),
                          itemCount: package.tiers!.length,
                          itemBuilder: (context, i) {
                            final tier = package.tiers![i];
                            final isSelected = _selectedTierIndex == i;
                            return GestureDetector(
                              onTap: () => setState(() => _selectedTierIndex = i),
                              child: Container(
                                width: isTablet ? 160 : 130,
                                margin: EdgeInsets.only(right: isTablet ? 14 : 10),
                                padding: EdgeInsets.all(isTablet ? 16 : 12),
                                decoration: BoxDecoration(
                                  color: isSelected ? buttonColor : surfaceColor,
                                  borderRadius: BorderRadius.circular(isTablet ? 18 : 14),
                                  border: Border.all(
                                    color: isSelected ? buttonColor : borderColor,
                                    width: isSelected ? 2 : 1,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  // Plan length first ("6 months"), then the
                                  // admin's tier name when it says more. No
                                  // prices in the iOS app.
                                  children: [
                                    Text(
                                      _formatDuration(tier.durationDays).isNotEmpty
                                          ? _formatDuration(tier.durationDays)
                                          : tier.name,
                                      style: TextStyle(
                                        fontFamily: 'Poppins',
                                        fontSize: isTablet ? 18 : 15,
                                        fontWeight: FontWeight.w700,
                                        color: isSelected ? Colors.white : priceColor,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (_formatDuration(tier.durationDays).isNotEmpty &&
                                        tier.name.trim().toLowerCase() != _formatDuration(tier.durationDays).toLowerCase()) ...[
                                      SizedBox(height: isTablet ? 6 : 4),
                                      Text(
                                        tier.name,
                                        style: TextStyle(
                                          fontFamily: 'Poppins',
                                          fontSize: isTablet ? 14 : 12,
                                          fontWeight: FontWeight.w500,
                                          color: isSelected ? Colors.white70 : secondaryTextColor,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      SizedBox(height: isTablet ? 30 : 24),
                    ],

                    // Earlier access that ended: one quiet line.
                    if (package.earlierAccessNote != null) ...[
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: hPadding),
                        child: EarlierAccessNote(
                          note: package.earlierAccessNote!,
                          isDark: isDark,
                          isTablet: isTablet,
                        ),
                      ),
                      SizedBox(height: isTablet ? 22 : 16),
                    ],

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

                    // Rich description (new) or plain description + features (backward compat)
                    if (package.hasRichDescription) ...[
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: hPadding),
                        child: HtmlWidget(
                          package.richDescription!,
                          textStyle: TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: isTablet ? 17 : 14,
                            fontWeight: FontWeight.w400,
                            color: secondaryTextColor,
                            height: 1.5,
                          ),
                          customStylesBuilder: (element) {
                            switch (element.localName) {
                              case 'h1':
                                return {'font-size': '${isTablet ? 24 : 20}px', 'font-weight': '700', 'color': '${_colorToHex(textColor)}', 'margin': '16px 0 8px 0'};
                              case 'h2':
                                return {'font-size': '${isTablet ? 20 : 17}px', 'font-weight': '600', 'color': '${_colorToHex(textColor)}', 'margin': '14px 0 6px 0'};
                              case 'h3':
                                return {'font-size': '${isTablet ? 18 : 15}px', 'font-weight': '600', 'color': '${_colorToHex(textColor)}', 'margin': '12px 0 4px 0'};
                              case 'li':
                                return {'margin': '4px 0'};
                            }
                            return null;
                          },
                        ),
                      ),
                    ] else ...[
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
                    ],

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
                      // The selected plan's length (the iOS app shows no prices)
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_formatDuration(displayDuration).isNotEmpty)
                              Text(
                                _formatDuration(displayDuration),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: isTablet ? 22 : 18,
                                  fontWeight: FontWeight.w600,
                                  color: priceColor,
                                ),
                              ),
                            if (discount > 0) ...[
                              SizedBox(height: isTablet ? 3 : 2),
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
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Buy / Upgrade Button
                      Builder(
                        builder: (context) {
                          final currentIdx = package.currentTier?.tierIndex ?? package.currentTierIndex;
                          final canUpgrade = hasTiers &&
                              currentIdx != null &&
                              _selectedTierIndex > currentIdx;
                          final isCurrentTier = hasTiers &&
                              currentIdx != null &&
                              _selectedTierIndex == currentIdx;

                          if (isCurrentTier) {
                            return Container(
                              width: isTablet ? 200 : 160,
                              height: isTablet ? 66 : 54,
                              decoration: BoxDecoration(
                                color: const Color(0xFF4CAF50),
                                borderRadius: BorderRadius.circular(isTablet ? 21 : 16),
                              ),
                              child: Center(
                                child: Text(
                                  'Current Plan',
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontSize: isTablet ? 20 : 16,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            );
                          }

                          return GestureDetector(
                            onTap: _isProcessing
                                ? null
                                : canUpgrade
                                    ? () {
                                        _sentToWebStore = true;
                                        WebStoreLauncher.openProductPage(context, productType: 'packages', productId: package.packageId);
                                      }
                                    : _showPaymentPopup,
                            child: Container(
                              width: isTablet ? 200 : 160,
                              height: isTablet ? 66 : 54,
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
                                    const Padding(
                                      padding: EdgeInsets.only(right: 6),
                                      child: Icon(Icons.open_in_new, color: Colors.white, size: 16),
                                    ),
                                    Flexible(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          canUpgrade ? 'Change Plan' : 'Learn More',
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
    );
  }

  String _colorToHex(Color color) {
    final r = (color.r * 255.0).round().clamp(0, 255);
    final g = (color.g * 255.0).round().clamp(0, 255);
    final b = (color.b * 255.0).round().clamp(0, 255);
    return '#${r.toRadixString(16).padLeft(2, '0')}${g.toRadixString(16).padLeft(2, '0')}${b.toRadixString(16).padLeft(2, '0')}';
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
    final defaultFeatures = package.type == 'Practical'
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
