import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';
import 'package:pgme/core_ios/theme/app_theme.dart';

/// The one quiet line shown on a package whose earlier access ended
/// ("Your earlier access to this package ended on 12 Nov 2026.").
///
/// Neutral on purpose: no red, no "revoked", no reason. The package around it
/// looks and sells exactly like one the student never had.
class EarlierAccessNote extends StatelessWidget {
  final String note;
  final bool isDark;
  final bool isTablet;

  const EarlierAccessNote({
    super.key,
    required this.note,
    required this.isDark,
    this.isTablet = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = isDark ? AppColors.darkTextSecondary : const Color(0xFF5F6673);
    return Semantics(
      container: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.history, size: isTablet ? 18 : 16, color: color),
          ),
          SizedBox(width: isTablet ? 8 : 6),
          Expanded(
            child: Text(
              note,
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: isTablet ? 14 : 12.5,
                height: 1.4,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Error or empty state with a Retry button, laid out in a scrollable so a
/// pull-to-refresh around it works too.
class PurchaseStateMessage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final String actionLabel;
  final VoidCallback onAction;
  final bool isDark;
  final bool isTablet;

  const PurchaseStateMessage({
    super.key,
    required this.icon,
    required this.title,
    required this.onAction,
    required this.isDark,
    this.message,
    this.actionLabel = 'Retry',
    this.isTablet = false,
  });

  @override
  Widget build(BuildContext context) {
    final text = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondary = isDark ? AppColors.darkTextSecondary : const Color(0xFF666666);
    final accent = isDark ? const Color(0xFF0047CF) : const Color(0xFF0000D1);
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: isTablet ? 48 : 32, vertical: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: isTablet ? 56 : 44, color: secondary),
                  SizedBox(height: isTablet ? 18 : 14),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: isTablet ? 20 : 17,
                      fontWeight: FontWeight.w600,
                      color: text,
                    ),
                  ),
                  if (message != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      message!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: isTablet ? 15 : 13,
                        height: 1.45,
                        color: secondary,
                      ),
                    ),
                  ],
                  SizedBox(height: isTablet ? 22 : 18),
                  ElevatedButton(
                    onPressed: onAction,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(128, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      elevation: 0,
                    ),
                    child: Text(
                      actionLabel,
                      style: const TextStyle(fontFamily: 'Poppins', fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _shimmer(bool isDark, Widget child) => Shimmer.fromColors(
      baseColor: isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE0E0E0),
      highlightColor: isDark ? const Color(0xFF3A3A3A) : const Color(0xFFF5F5F5),
      child: child,
    );

Widget _bar(double? width, double height, {double radius = 6}) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(radius)),
    );

/// Loading placeholder in the shape of the package cards: a coloured header,
/// a few feature lines and the price row.
class PackageListSkeleton extends StatelessWidget {
  final bool isDark;
  final bool isTablet;
  final EdgeInsetsGeometry padding;

  const PackageListSkeleton({
    super.key,
    required this.isDark,
    this.isTablet = false,
    this.padding = const EdgeInsets.fromLTRB(16, 20, 16, 16),
  });

  @override
  Widget build(BuildContext context) {
    final card = isDark ? AppColors.darkCardBackground : Colors.white;
    return Semantics(
      label: 'Loading packages',
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        itemCount: 3,
        itemBuilder: (_, __) => Container(
          margin: EdgeInsets.only(bottom: isTablet ? 20 : 16),
          decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(isTablet ? 26 : 20)),
          clipBehavior: Clip.antiAlias,
          child: _shimmer(
            isDark,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _bar(double.infinity, isTablet ? 102 : 90, radius: 0),
                Padding(
                  padding: EdgeInsets.all(isTablet ? 26 : 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _bar(220, 12),
                      const SizedBox(height: 12),
                      _bar(180, 12),
                      const SizedBox(height: 12),
                      _bar(200, 12),
                      const SizedBox(height: 22),
                      Row(
                        children: [
                          _bar(110, 26),
                          const Spacer(),
                          _bar(80, 12),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Loading placeholder in the shape of the package page: back button and
/// title, the banner, the plan cards, then the overview text.
class PackageDetailSkeleton extends StatelessWidget {
  final bool isDark;
  final bool isTablet;
  final double topPadding;
  final double hPadding;

  const PackageDetailSkeleton({
    super.key,
    required this.isDark,
    required this.topPadding,
    required this.hPadding,
    this.isTablet = false,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading package',
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.only(top: topPadding + (isTablet ? 20 : 16), left: hPadding, right: hPadding),
        child: _shimmer(
          isDark,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _bar(isTablet ? 54 : 44, isTablet ? 54 : 44, radius: 12),
                  const SizedBox(width: 16),
                  Flexible(child: _bar(150, 20)),
                ],
              ),
              SizedBox(height: isTablet ? 30 : 24),
              _bar(double.infinity, isTablet ? 225 : 180, radius: isTablet ? 26 : 20),
              SizedBox(height: isTablet ? 30 : 24),
              _bar(160, 18),
              const SizedBox(height: 12),
              Row(
                children: [
                  Flexible(child: _bar(isTablet ? 170 : 140, isTablet ? 128 : 112, radius: 12)),
                  const SizedBox(width: 10),
                  Flexible(child: _bar(isTablet ? 170 : 140, isTablet ? 128 : 112, radius: 12)),
                ],
              ),
              SizedBox(height: isTablet ? 30 : 24),
              _bar(170, 18),
              const SizedBox(height: 14),
              _bar(double.infinity, 12),
              const SizedBox(height: 10),
              _bar(double.infinity, 12),
              const SizedBox(height: 10),
              _bar(220, 12),
            ],
          ),
        ),
      ),
    );
  }
}
