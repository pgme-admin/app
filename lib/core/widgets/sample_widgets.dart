import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:pgme/core/theme/app_theme.dart';

/// The label of the button that leads to buying an e-book: the same words as
/// on the e-book pages. On iOS it only opens the store page.
String ebookBuyLabel({bool? isIOS}) =>
    (isIOS ?? Platform.isIOS) ? 'View in Store' : 'Buy Now';

/// Colour of the e-book buttons, as on the e-book list.
Color ebookAccent({required bool dark}) =>
    dark ? AppColors.secondaryBlue : AppColors.primaryBlue;

/// Small "Sample" marker beside the title while a free sample is open.
class SampleBadge extends StatelessWidget {
  const SampleBadge({super.key, required this.dark});
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final color = ebookAccent(dark: dark);
    return Semantics(
      label: 'Free sample',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text('Sample',
              style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: color)),
        ),
      ),
    );
  }
}

/// Shown over the last page of a sample: what comes next.
class SampleEndPill extends StatelessWidget {
  const SampleEndPill({super.key, required this.dark, required this.onTap});
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: dark ? AppColors.darkCardBackground : AppColors.background,
      elevation: 4,
      shape: StadiumBorder(
          side: BorderSide(
              color: dark ? AppColors.darkDivider : AppColors.divider)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 11, 12, 11),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text('End of sample',
                style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: dark
                        ? AppColors.darkTextPrimary
                        : AppColors.textPrimary)),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 20, color: ebookAccent(dark: dark)),
          ]),
        ),
      ),
    );
  }
}

/// The screen after the last page of a sample.
class SampleEndView extends StatelessWidget {
  const SampleEndView({
    super.key,
    required this.title,
    required this.dark,
    required this.onBuy,
    required this.onBack,
    required this.onClose,
    this.isIOS,
    this.free = false,
  });

  final String title;
  final bool dark;

  /// A free e-book: "Get it free" instead of buying (29 Nov 2026).
  final bool free;

  /// The app's normal purchase path for this e-book.
  final VoidCallback onBuy;

  /// Back to reading the sample.
  final VoidCallback onBack;
  final VoidCallback onClose;
  final bool? isIOS;

  @override
  Widget build(BuildContext context) {
    final text = dark ? AppColors.darkTextPrimary : AppColors.textPrimary;
    final muted = dark ? AppColors.darkTextSecondary : AppColors.textSecondary;
    final accent = ebookAccent(dark: dark);
    return Material(
      color: dark ? AppColors.darkBackground : AppColors.background,
      child: SafeArea(
        child: Stack(children: [
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(28, 64, 28, 28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.menu_book_outlined, size: 56, color: accent),
                  const SizedBox(height: 20),
                  Semantics(
                    header: true,
                    child: Text('You have reached the end of this sample',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                            color: text)),
                  ),
                  const SizedBox(height: 10),
                  Text(title,
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: 14,
                          height: 1.4,
                          color: muted)),
                  const SizedBox(height: 28),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: onBuy,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.buttonPrimary,
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(50),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                        elevation: 0,
                      ),
                      child: Text(free ? 'Get it free' : ebookBuyLabel(isIOS: isIOS),
                          style: const TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: 15,
                              fontWeight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton(
                      onPressed: onBack,
                      style: TextButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          foregroundColor: accent),
                      child: const Text('Back to the sample',
                          style: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: 14,
                              fontWeight: FontWeight.w600)),
                    ),
                  ),
                ]),
              ),
            ),
          ),
          PositionedDirectional(
            top: 4,
            end: 8,
            child: IconButton(
              tooltip: 'Close',
              icon: Icon(Icons.close, color: text),
              onPressed: onClose,
            ),
          ),
        ]),
      ),
    );
  }
}
