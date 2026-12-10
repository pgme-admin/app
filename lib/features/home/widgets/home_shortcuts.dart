import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/features/home/widgets/home_ui.dart';

/// One shortcut in the Home row.
class HomeShortcut {
  final String label;
  final IconData icon;
  final String route;
  final Color tint;

  const HomeShortcut({required this.label, required this.icon, required this.route, required this.tint});
}

/// The shortcuts Home shows (round 7): E-Books always (platform wording),
/// Workshops only while one is upcoming or live, All Packages only when the
/// Packages section (whose header already links it) is not on screen.
List<HomeShortcut> homeShortcuts({
  required String ebooksLabel,
  required bool showWorkshops,
  required bool showAllPackages,
}) =>
    [
      HomeShortcut(label: ebooksLabel, icon: Icons.menu_book_rounded, route: '/your-notes', tint: HomeTokens.cobalt),
      if (showWorkshops)
        const HomeShortcut(
            label: 'Workshops', icon: Icons.calendar_month_rounded, route: '/workshops', tint: HomeTokens.sky),
      if (showAllPackages)
        const HomeShortcut(
            label: 'All Packages', icon: Icons.grid_view_rounded, route: '/all-packages', tint: HomeTokens.ink),
    ];

/// A compact row of rounded icon chips with labels, in place of the large
/// gradient Workshops and E-Books tiles. Never scrolls sideways: up to three
/// equal chips; a lone shortcut is one slim full-width row.
class HomeShortcutsRow extends StatefulWidget {
  final List<HomeShortcut> shortcuts;
  final bool isDark;

  const HomeShortcutsRow({super.key, required this.shortcuts, required this.isDark});

  @override
  State<HomeShortcutsRow> createState() => _HomeShortcutsRowState();
}

class _HomeShortcutsRowState extends State<HomeShortcutsRow> {
  final _guard = HomeTapGuard();

  void _go(String route) {
    if (!_guard.allow()) return;
    context.push(route);
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.shortcuts;
    if (items.isEmpty) return const SizedBox.shrink();
    final gap = HomeTokens.cardGap(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: HomeTokens.gutter(context)),
      child: items.length == 1
          ? _chip(context, items.first, wide: true)
          : IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < items.length; i++) ...[
                    if (i > 0) SizedBox(width: gap),
                    Expanded(child: _chip(context, items[i], wide: false)),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _chip(BuildContext context, HomeShortcut s, {required bool wide}) {
    final isDark = widget.isDark;
    final tablet = ResponsiveHelper.isTablet(context);
    final tint = isDark && s.tint == HomeTokens.ink ? Colors.white : (isDark && s.tint == HomeTokens.cobalt ? HomeTokens.sky : s.tint);
    final textColor = isDark ? AppColors.darkTextPrimary : HomeTokens.ink;
    final iconBox = Container(
      width: tablet ? 52 : 44,
      height: tablet ? 52 : 44,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: isDark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(s.icon, color: tint, size: tablet ? 26 : 22),
    );
    final label = Text(
      s.label,
      textAlign: wide ? TextAlign.start : TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: HomeTokens.caption(context, textColor, weight: FontWeight.w600),
    );
    return Semantics(
      button: true,
      label: s.label,
      excludeSemantics: true,
      child: Material(
        color: isDark ? AppColors.darkCardBackground : Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: () => _go(s.route),
          borderRadius: BorderRadius.circular(16),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE3E8F4),
              ),
            ),
            padding: EdgeInsets.symmetric(horizontal: wide ? 16 : 8, vertical: wide ? 12 : 16),
            child: wide
                ? Row(
                    children: [
                      iconBox,
                      const SizedBox(width: 16),
                      Expanded(child: label),
                      Icon(Icons.chevron_right_rounded, color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      iconBox,
                      const SizedBox(height: 8),
                      label,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
