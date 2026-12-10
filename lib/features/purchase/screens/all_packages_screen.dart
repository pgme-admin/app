import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/models/package_model.dart';
import 'package:pgme/core/utils/package_type_slug.dart';
import 'package:pgme/core/services/dashboard_service.dart';
import 'package:pgme/features/home/providers/dashboard_provider.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/utils/web_store_launcher.dart';
import 'package:pgme/core/utils/package_pricing.dart';
import 'package:pgme/features/purchase/widgets/plan_picker.dart';
import 'package:pgme/features/purchase/widgets/purchase_states.dart';
import 'package:pgme/core/widgets/app_back_button.dart';

class AllPackagesScreen extends StatefulWidget {
  const AllPackagesScreen({super.key});

  @override
  State<AllPackagesScreen> createState() => _AllPackagesScreenState();
}

class _AllPackagesScreenState extends State<AllPackagesScreen>
    with WidgetsBindingObserver {
  int _selectedIndex = 0;
  bool _isLoading = true;
  List<PackageModel> _packages = [];
  String? _error;

  /// What each combo includes, from its details (`bundled_packages`). Filled
  /// in after the list shows; a combo whose details fail just shows no list.
  Map<String, List<BundledItem>> _bundleContents = const {};
  final DashboardService _dashboardService = DashboardService();

  @override
  void initState() {
    super.initState();
    if (Platform.isIOS) WidgetsBinding.instance.addObserver(this);
    _loadPackages();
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
      _loadPackages();
    }
  }

  Future<void> _loadPackages() async {
    // A refresh keeps the cards on screen (no skeleton flash, no jump); only
    // the first load shows the skeleton.
    final selectedId = _packages.isNotEmpty
        ? _packages[_selectedIndex.clamp(0, _packages.length - 1)].packageId
        : null;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      // Get the user's selected subject from provider
      final dashboardProvider = context.read<DashboardProvider>();
      final subjectId = dashboardProvider.primarySubject?.subjectId;

      // Load packages for the selected subject
      final allPackages = await _dashboardService.getPackages(
        subjectId: subjectId,
        forceRefresh: true,
      );

      // Filter to only show Theory, Practical and Combo packages.
      // Matched on the stable slug, not the display name — the type is named
      // "Combos" in production, and comparing the name meant every combo
      // package was silently dropped here.
      const visibleTypes = {
        PackageTypeSlug.theory,
        PackageTypeSlug.practical,
        PackageTypeSlug.combo,
      };
      final filteredPackages = allPackages
          .where((pkg) => visibleTypes.contains(pkg.typeSlug))
          .toList();

      // A silent drop here is what hid every combo package for months, with no
      // error to go on. Say what was dropped and why, so the next mismatch is
      // one log line instead of a bug report.
      if (kDebugMode) {
        final dropped = allPackages
            .where((pkg) => !visibleTypes.contains(pkg.typeSlug))
            .map((pkg) => '${pkg.name} (type="${pkg.type}" slug="${pkg.typeSlug}")');
        debugPrint(
          '[AllPackages] showing ${filteredPackages.length}/${allPackages.length}: '
          '${filteredPackages.map((p) => '${p.name} [${p.typeSlug}]').join(', ')}',
        );
        if (dropped.isNotEmpty) {
          debugPrint('[AllPackages] dropped ${dropped.length}: ${dropped.join(', ')}');
        }
      }

      if (mounted) {
        setState(() {
          _packages = filteredPackages;
          // Keep the card the student had selected, wherever it moved to.
          final kept = selectedId == null
              ? -1
              : filteredPackages.indexWhere((p) => p.packageId == selectedId);
          _selectedIndex = kept >= 0
              ? kept
              : (filteredPackages.isEmpty ? 0 : _selectedIndex.clamp(0, filteredPackages.length - 1));
          _isLoading = false;
        });
        _loadBundleContents(filteredPackages, allPackages);
      }
    } catch (e) {
      if (mounted) {
        final hadData = _packages.isNotEmpty;
        setState(() {
          // A failed refresh keeps the last list; only an empty screen shows
          // the error state.
          _error = hadData ? null : e.toString();
          _isLoading = false;
        });
        if (hadData) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('Could not refresh. Showing the last loaded packages.')),
          );
        }
      }
    }
  }

  Future<void> _loadBundleContents(List<PackageModel> shown, List<PackageModel> known) async {
    final combos = shown.where((p) => p.isCombo).toList();
    if (combos.isEmpty) return;
    final contents = <String, List<BundledItem>>{};
    await Future.wait(combos.map((c) async {
      final details = await _dashboardService.getPackageDetails(c.packageId);
      if (details == null) return;
      final items = resolveBundledItems(details, known);
      if (items.isNotEmpty) contents[c.packageId] = items;
    }));
    if (mounted && contents.isNotEmpty) setState(() => _bundleContents = contents);
  }

  String _formatPrice(int price) {
    if (Platform.isIOS) return '';
    return formatRupees(price);
  }

  int _calculateDiscount(int price, int? originalPrice) {
    if (originalPrice == null || originalPrice <= price) return 0;
    return ((originalPrice - price) * 100 / originalPrice).round();
  }

  List<Color> _getGradientColors(String? typeSlug, bool isDark) {
    if (typeSlug == PackageTypeSlug.practical) {
      return isDark
          ? [const Color(0xFF3D2A6B), const Color(0xFF6B4EAF)]
          : [const Color(0xFF6B4EAF), const Color(0xFF9D7FD9)];
    }
    if (typeSlug == PackageTypeSlug.combo) {
      // Spans the theory blue and the practical violet, since a combo is both.
      // Kept inside the blue/violet family rather than introducing a new hue.
      return isDark
          ? [const Color(0xFF14275E), const Color(0xFF4A3A8F)]
          : [const Color(0xFF1847A2), const Color(0xFF7B5FC4)];
    }
    // Theory or default
    return isDark
        ? [const Color(0xFF0D2A5C), const Color(0xFF1A5A9E)]
        : [const Color(0xFF1847A2), const Color(0xFF5B9BD5)];
  }

  IconData _getPackageIcon(String? typeSlug) {
    if (typeSlug == PackageTypeSlug.practical) {
      return Icons.science_outlined;
    }
    if (typeSlug == PackageTypeSlug.combo) {
      return Icons.workspaces_outline;
    }
    return Icons.menu_book_outlined;
  }

  void _selectPackage(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  void _enrollPackage(PackageModel package) {
    // A package whose earlier access ended (refund, dispute, admin action) is
    // not owned: it is offered for purchase like any other, never blocked.
    if (package.isPurchased) {
      context.pop();
      // Navigate to appropriate series screen based on package type
      // Don't pass packageId so it shows the landing page with options
      if (package.isTheory) {
        context.push('/revision-series?subscribed=true');
      } else if (package.isPractical) {
        context.push('/practical-series?subscribed=true');
      } else if (package.isCombo) {
        // A combo grants both halves as separate purchases server-side, so
        // either series screen is valid. Theory is the usual entry point —
        // previously this fell through to /home, a dead end.
        context.push('/revision-series?subscribed=true');
      } else {
        context.go('/home');
      }
    } else if (WebStoreLauncher.shouldUseWebStore) {
      // iOS: redirect to web store to avoid Apple IAP requirement
      WebStoreLauncher.openProductPage(
        context,
        productType: 'packages',
        productId: package.packageId,
      );
    } else {
      context.pop();
      context.push('/package-access?packageId=${package.packageId}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final themeProvider = Provider.of<ThemeProvider>(context);
    final isDark = themeProvider.isDarkMode;
    final isTablet = ResponsiveHelper.isTablet(context);

    // Theme-aware colors
    final backgroundColor = isDark ? AppColors.darkBackground : const Color(0xFFF5F7FA);
    final surfaceColor = isDark ? AppColors.darkSurface : Colors.white;
    final cardBgColor = isDark ? AppColors.darkCardBackground : Colors.white;
    final textColor = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondaryTextColor = isDark ? AppColors.darkTextSecondary : const Color(0xFF666666);
    final borderColor = isDark ? AppColors.darkDivider : Colors.transparent;
    final buttonColor = isDark ? const Color(0xFF0047CF) : const Color(0xFF0000D1);
    final priceColor = isDark ? const Color(0xFF00BEFA) : const Color(0xFF1847A2);

    final hPadding = isTablet ? ResponsiveHelper.horizontalPadding(context) : 16.0;

    // The header stays put through loading, errors and refreshes, so the
    // screen never jumps; only the area under it changes.
    final Widget stateContent;
    if (_packages.isEmpty && _isLoading) {
      stateContent = PackageListSkeleton(
        isDark: isDark,
        isTablet: isTablet,
        padding: EdgeInsets.only(top: isTablet ? 26 : 20, left: hPadding, right: hPadding),
      );
    } else if (_packages.isEmpty) {
      final failed = _error != null;
      stateContent = RefreshIndicator(
        onRefresh: _loadPackages,
        child: PurchaseStateMessage(
          icon: failed ? Icons.wifi_off_rounded : Icons.inventory_2_outlined,
          title: failed ? 'Could not load packages' : 'No packages yet',
          message: failed
              ? 'Check your connection and try again.'
              : 'Packages for your subject will appear here.',
          onAction: _loadPackages,
          isDark: isDark,
          isTablet: isTablet,
        ),
      );
    } else {
      stateContent = const SizedBox.shrink();
    }

    return Scaffold(
      backgroundColor: backgroundColor,
      body: Column(
        children: [
          // Header
          Container(
            padding: EdgeInsets.only(top: topPadding + (isTablet ? 20 : 16), left: hPadding, right: hPadding, bottom: isTablet ? 20 : 16),
            decoration: BoxDecoration(
              color: surfaceColor,
              boxShadow: isDark
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.2),
                        blurRadius: 10,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : const [
                      BoxShadow(
                        color: Color(0x0A000000),
                        blurRadius: 10,
                        offset: Offset(0, 2),
                      ),
                    ],
            ),
            child: Row(
              children: [
                AppBackButton(color: textColor, height: isTablet ? 54 : 44),
                SizedBox(width: isTablet ? 20 : 16),
                Expanded(
                  child: Text(
                    'Choose Your Package',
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

          // Package List
          Expanded(
            child: _packages.isEmpty ? stateContent : Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: ResponsiveHelper.getMaxContentWidth(context)),
                child: RefreshIndicator(
                  onRefresh: _loadPackages,
                  child: ListView.builder(
                  padding: EdgeInsets.only(top: isTablet ? 26 : 20, left: hPadding, right: hPadding, bottom: bottomPadding + (isTablet ? 140 : 116)),
                  itemCount: _packages.length,
                  itemBuilder: (context, index) {
                    final package = _packages[index];
                    final isSelected = _selectedIndex == index;
                    return _buildPackageCard(package, index, isSelected, isDark, textColor, secondaryTextColor, cardBgColor, borderColor, isTablet: isTablet);
                  },
                ),
                ),
              ),
            ),
          ),
        ],
      ),

      // Bottom Enroll Button
      bottomSheet: _packages.isEmpty ? null : Container(
        padding: EdgeInsets.only(left: isTablet ? 26 : 20, right: isTablet ? 26 : 20, top: isTablet ? 20 : 16, bottom: bottomPadding + (isTablet ? 20 : 16)),
        decoration: BoxDecoration(
          color: surfaceColor,
          borderRadius: BorderRadius.vertical(top: Radius.circular(isTablet ? 28 : 20)),
          boxShadow: [
            BoxShadow(
              color: isDark ? Colors.black.withValues(alpha: 0.3) : Colors.black.withValues(alpha: 0.08),
              blurRadius: 20,
              offset: const Offset(0, -4),
            ),
          ],
        ),
        child: Center(
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: ResponsiveHelper.getMaxContentWidth(context)),
            child: Row(
              children: [
                // Selected package info
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _packages[_selectedIndex].name,
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: isTablet ? 17 : 14,
                          fontWeight: FontWeight.w500,
                          color: secondaryTextColor,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      SizedBox(height: isTablet ? 3 : 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          Platform.isIOS
                              ? _packages[_selectedIndex].durationOptionsLabel
                              : '${_packages[_selectedIndex].hasPlanOptions ? 'From ' : ''}${_formatPrice(_packages[_selectedIndex].lowestPrice)}',
                          maxLines: 1,
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: isTablet ? 30 : 24,
                            fontWeight: FontWeight.w400,
                            color: priceColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                // Enroll/Access Button. A package whose earlier access ended
                // shows the ordinary buy button: it is simply not owned.
                Builder(builder: (context) {
                  final selected = _packages[_selectedIndex];
                  final owned = selected.isPurchased;
                  final color = owned ? const Color(0xFF4CAF50) : buttonColor;
                  final label = owned
                      ? 'Go to Content'
                      : (WebStoreLauncher.shouldUseWebStore || Platform.isIOS ? 'Learn More' : 'Enroll Now');
                  return Semantics(
                    button: true,
                    label: '$label, ${selected.name}',
                    excludeSemantics: true,
                    child: GestureDetector(
                      onTap: () => _enrollPackage(selected),
                      child: Container(
                        width: isTablet ? 200 : 160,
                        height: isTablet ? 66 : 54,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(isTablet ? 21 : 16),
                          boxShadow: [
                            BoxShadow(
                              color: color.withValues(alpha: 0.3),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!owned && WebStoreLauncher.shouldUseWebStore)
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
                                      fontSize: isTablet ? 20 : 16,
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
                  );
                }),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPackageCard(PackageModel package, int index, bool isSelected, bool isDark, Color textColor, Color secondaryTextColor, Color cardBgColor, Color borderColor, {bool isTablet = false}) {
    final selectedBorderColor = isDark ? const Color(0xFF00BEFA) : const Color(0xFF1847A2);
    final featureTextColor = isDark ? AppColors.darkTextPrimary : const Color(0xFF333333);
    final dividerColor = isDark ? AppColors.darkDivider : const Color(0xFFEEEEEE);
    final gradientColors = _getGradientColors(package.typeSlug, isDark);
    final hasTiers = package.hasPlanOptions;
    final displayPrice = package.lowestPrice;
    final bundleItems = _bundleContents[package.packageId] ?? const <BundledItem>[];
    final discount = hasTiers ? 0 : _calculateDiscount(displayPrice, package.originalPrice);

    return GestureDetector(
      onTap: () => _selectPackage(index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: EdgeInsets.only(bottom: isTablet ? 20 : 16),
        decoration: BoxDecoration(
          color: cardBgColor,
          borderRadius: BorderRadius.circular(isTablet ? 26 : 20),
          border: Border.all(
            color: isSelected ? selectedBorderColor : borderColor,
            width: 2,
          ),
          boxShadow: [
            BoxShadow(
              color: isSelected
                  ? selectedBorderColor.withValues(alpha: 0.15)
                  : (isDark ? Colors.black.withValues(alpha: 0.2) : Colors.black.withValues(alpha: 0.05)),
              blurRadius: isSelected ? 20 : 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          children: [
            // Header with gradient
            Container(
              padding: EdgeInsets.all(isTablet ? 26 : 20),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: gradientColors,
                ),
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(isTablet ? 24 : 18),
                  topRight: Radius.circular(isTablet ? 24 : 18),
                ),
              ),
              child: Row(
                children: [
                  // Icon
                  Container(
                    width: isTablet ? 62 : 50,
                    height: isTablet ? 62 : 50,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(isTablet ? 18 : 14),
                    ),
                    child: Center(
                      child: Icon(
                        _getPackageIcon(package.typeSlug),
                        size: isTablet ? 32 : 26,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  SizedBox(width: isTablet ? 18 : 14),
                  // Title & Subtitle
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          package.name,
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: isTablet ? 22 : 18,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        SizedBox(height: isTablet ? 3 : 2),
                        Text(
                          package.type ?? 'Package',
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: isTablet ? 16 : 13,
                            fontWeight: FontWeight.w400,
                            color: Colors.white.withValues(alpha: 0.8),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Badges. Earlier access that ended gets no badge: the
                  // card is an ordinary, buyable one.
                  if (package.isPurchased)
                    Container(
                      padding: EdgeInsets.symmetric(horizontal: isTablet ? 13 : 10, vertical: isTablet ? 7 : 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF4CAF50),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.check_circle, color: Colors.white, size: isTablet ? 15 : 12),
                          SizedBox(width: isTablet ? 6 : 4),
                          Text(
                            'PURCHASED',
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: isTablet ? 13 : 10,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (index == 0)
                    Container(
                      padding: EdgeInsets.symmetric(horizontal: isTablet ? 13 : 10, vertical: isTablet ? 7 : 5),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        'POPULAR',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: isTablet ? 13 : 10,
                          fontWeight: FontWeight.w700,
                          color: gradientColors[0],
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Content
            Padding(
              padding: EdgeInsets.all(isTablet ? 26 : 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (bundleItems.isNotEmpty) ...[
                    BundleContents(items: bundleItems, isDark: isDark, isTablet: isTablet),
                    SizedBox(height: isTablet ? 10 : 8),
                  ],
                  // Features or rich description excerpt
                  if (package.hasRichDescription)
                    Padding(
                      padding: EdgeInsets.only(bottom: isTablet ? 13 : 10),
                      child: Text(
                        package.richDescription!.replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim(),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: isTablet ? 17 : 14,
                          fontWeight: FontWeight.w400,
                          color: featureTextColor,
                          height: 1.4,
                        ),
                      ),
                    )
                  else if (package.features != null && package.features!.isNotEmpty)
                    ...package.features!.take(4).map((feature) => Padding(
                      padding: EdgeInsets.only(bottom: isTablet ? 13 : 10),
                      child: Row(
                        children: [
                          Container(
                            width: isTablet ? 25 : 20,
                            height: isTablet ? 25 : 20,
                            decoration: BoxDecoration(
                              color: gradientColors[0].withValues(alpha: 0.1),
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: Icon(
                                Icons.check,
                                size: isTablet ? 15 : 12,
                                color: isDark ? gradientColors[1] : gradientColors[0],
                              ),
                            ),
                          ),
                          SizedBox(width: isTablet ? 16 : 12),
                          Expanded(
                            child: Text(
                              feature,
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: isTablet ? 17 : 14,
                                fontWeight: FontWeight.w400,
                                color: featureTextColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ))
                  else if (bundleItems.isEmpty)
                    ..._getDefaultFeatures(package.typeSlug).map((feature) => Padding(
                      padding: EdgeInsets.only(bottom: isTablet ? 13 : 10),
                      child: Row(
                        children: [
                          Container(
                            width: isTablet ? 25 : 20,
                            height: isTablet ? 25 : 20,
                            decoration: BoxDecoration(
                              color: gradientColors[0].withValues(alpha: 0.1),
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: Icon(
                                Icons.check,
                                size: isTablet ? 15 : 12,
                                color: isDark ? gradientColors[1] : gradientColors[0],
                              ),
                            ),
                          ),
                          SizedBox(width: isTablet ? 16 : 12),
                          Expanded(
                            child: Text(
                              feature,
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: isTablet ? 17 : 14,
                                fontWeight: FontWeight.w400,
                                color: featureTextColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )),

                  SizedBox(height: isTablet ? 13 : 10),
                  Divider(color: dividerColor, height: 1),
                  SizedBox(height: isTablet ? 20 : 16),

                  // Price Row. The price, struck price and discount wrap
                  // onto a second line on narrow phones instead of
                  // overflowing.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.end,
                          spacing: isTablet ? 10 : 8,
                          runSpacing: 4,
                          children: [
                            Text.rich(
                              TextSpan(children: [
                                if (hasTiers)
                                  TextSpan(
                                    text: 'From ',
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontSize: isTablet ? 17 : 14,
                                      fontWeight: FontWeight.w400,
                                      color: textColor.withValues(alpha: 0.5),
                                    ),
                                  ),
                                TextSpan(
                                  text: _formatPrice(displayPrice),
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontSize: isTablet ? 35 : 28,
                                    fontWeight: FontWeight.w400,
                                    color: isDark ? gradientColors[1] : gradientColors[0],
                                  ),
                                ),
                              ]),
                            ),
                            if (!hasTiers && package.originalPrice != null && package.originalPrice! > displayPrice)
                              Padding(
                                padding: EdgeInsets.only(bottom: isTablet ? 6 : 4),
                                child: Text(
                                  _formatPrice(package.originalPrice!),
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontSize: isTablet ? 20 : 16,
                                    fontWeight: FontWeight.w400,
                                    color: textColor.withValues(alpha: 0.4),
                                    decoration: TextDecoration.lineThrough,
                                  ),
                                ),
                              ),
                            if (discount > 0)
                              Padding(
                                padding: EdgeInsets.only(bottom: isTablet ? 6 : 4),
                                child: Container(
                                  padding: EdgeInsets.symmetric(horizontal: isTablet ? 13 : 10, vertical: isTablet ? 6 : 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF4CAF50).withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(isTablet ? 8 : 6),
                                  ),
                                  child: Text(
                                    '$discount% OFF',
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontSize: isTablet ? 15 : 12,
                                      fontWeight: FontWeight.w600,
                                      color: const Color(0xFF4CAF50),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (hasTiers) ...[
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            package.durationOptionsLabel,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: isTablet ? 15 : 12,
                              fontWeight: FontWeight.w500,
                              color: textColor.withValues(alpha: 0.6),
                            ),
                          ),
                        ),
                      ] else if (package.durationDays != null) ...[
                        const SizedBox(width: 8),
                        Padding(
                          padding: EdgeInsets.only(bottom: isTablet ? 6 : 4),
                          child: Text(
                            '/ ${formatPlanDuration(package.durationDays)}',
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: isTablet ? 17 : 14,
                              fontWeight: FontWeight.w400,
                              color: textColor.withValues(alpha: 0.5),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),

                  // Earlier access that ended: one quiet line, nothing else.
                  if (package.earlierAccessNote != null) ...[
                    SizedBox(height: isTablet ? 14 : 12),
                    EarlierAccessNote(
                      note: package.earlierAccessNote!,
                      isDark: isDark,
                      isTablet: isTablet,
                    ),
                  ],

                  // Selection indicator
                  if (isSelected) ...[
                    SizedBox(height: isTablet ? 20 : 16),
                    Container(
                      padding: EdgeInsets.symmetric(vertical: isTablet ? 13 : 10),
                      decoration: BoxDecoration(
                        color: (isDark ? const Color(0xFF00BEFA) : const Color(0xFF1847A2)).withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(isTablet ? 13 : 10),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.check_circle,
                            size: isTablet ? 22 : 18,
                            color: isDark ? const Color(0xFF00BEFA) : const Color(0xFF1847A2),
                          ),
                          SizedBox(width: isTablet ? 10 : 8),
                          Flexible(
                            child: Text(
                              'Selected Package',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: isTablet ? 17 : 14,
                                fontWeight: FontWeight.w500,
                                color: isDark ? const Color(0xFF00BEFA) : const Color(0xFF1847A2),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<String> _getDefaultFeatures(String? typeSlug) {
    if (typeSlug == PackageTypeSlug.practical) {
      return [
        'Practical Demonstrations',
        'Live Sessions',
        'Lab Techniques',
        'Expert Support',
      ];
    }
    if (typeSlug == PackageTypeSlug.combo) {
      // Only used when the admin left `features` blank; a combo bundles both
      // catalogues, so the fallback copy should say so rather than reusing the
      // theory-only list.
      // Never claim specific contents here: when the server's bundle list
      // is available it is shown instead of this fallback.
      return [
        'Several packages in one purchase',
        'One plan covers everything included',
        'Best Value Bundle',
      ];
    }
    return [
      'Video Lectures',
      'Comprehensive Notes',
      'Live Doubt Sessions',
      'Practice MCQs',
    ];
  }
}
