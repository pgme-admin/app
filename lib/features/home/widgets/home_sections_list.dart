import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/models/home_section_model.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/color_utils.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/features/home/widgets/home_section_card.dart';
import 'package:pgme/features/home/widgets/home_ui.dart';

class HomeSectionsList extends StatelessWidget {
  final List<HomeSectionModel> sections;

  const HomeSectionsList({super.key, required this.sections});

  @override
  Widget build(BuildContext context) {
    if (sections.isEmpty) return const SizedBox.shrink();

    final themeProvider = Provider.of<ThemeProvider>(context);
    final isDark = themeProvider.isDarkMode;
    final isTablet = ResponsiveHelper.isTablet(context);
    final hPadding =
        isTablet ? ResponsiveHelper.horizontalPadding(context) : 16.0;

    return Column(
      children: sections.map((section) {
        final sectionBg = section.backgroundColor != null
            ? parseHexColor(section.backgroundColor)
            : null;
        final sectionTextColor = section.textColor != null
            ? parseHexColor(section.textColor)
            : (isDark
                ? AppColors.darkTextPrimary
                : const Color(0xFF000000));

        final hasHeader = section.title != null && section.title!.isNotEmpty;

        return Container(
          color: sectionBg,
          padding: EdgeInsets.only(bottom: HomeTokens.sectionGap(context)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Section header
              if (hasHeader)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: hPadding),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // The shared home section title style.
                      Semantics(
                        header: true,
                        child: Text(
                          section.title!,
                          style: HomeTokens.sectionTitle(context, sectionTextColor),
                        ),
                      ),
                      if (section.subtitle != null &&
                          section.subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          section.subtitle!,
                          style: HomeTokens.caption(context, sectionTextColor.withValues(alpha: 0.7),
                              weight: FontWeight.w400),
                        ),
                      ],
                    ],
                  ),
                ),

              if (hasHeader) SizedBox(height: HomeTokens.headerGap(context)),

              // Items stacked vertically: slim rows 8 apart, cards 16.
              ...section.items.map((item) => Padding(
                    padding: EdgeInsets.symmetric(horizontal: hPadding)
                        .copyWith(bottom: isSparseHomeItem(item) ? 8 : (isTablet ? 24 : 16)),
                    child: HomeSectionCard(item: item),
                  )),
            ],
          ),
        );
      }).toList(),
    );
  }
}
