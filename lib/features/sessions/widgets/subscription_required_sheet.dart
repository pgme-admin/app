import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/web_store_launcher.dart';

/// Shown when a live session is only for package subscribers (backend
/// SUBSCRIPTION_REQUIRED): says which package, and opens it.
Future<void> showSubscriptionRequiredSheet(
  BuildContext context, {
  required String packageNames,
  String? packageId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => _SubscriptionRequiredSheet(
      packageNames: packageNames,
      onViewPackage: () {
        Navigator.of(sheetContext).pop();
        openAccessPackage(context, packageId);
      },
    ),
  );
}

/// Opens the package that includes a session (the web store on iOS).
void openAccessPackage(BuildContext context, String? packageId) {
  if (WebStoreLauncher.shouldUseWebStore) {
    if (packageId != null) {
      WebStoreLauncher.openProductPage(context, productType: 'packages', productId: packageId);
    }
    return;
  }
  context.push(packageId != null ? '/package-access?packageId=$packageId' : '/all-packages');
}

class _SubscriptionRequiredSheet extends StatelessWidget {
  final String packageNames;
  final VoidCallback onViewPackage;

  const _SubscriptionRequiredSheet({required this.packageNames, required this.onViewPackage});

  @override
  Widget build(BuildContext context) {
    final isDark = Provider.of<ThemeProvider>(context).isDarkMode;
    final surface = isDark ? AppColors.darkSurface : Colors.white;
    final textColor = isDark ? AppColors.darkTextPrimary : AppColors.textPrimary;
    final secondary = isDark ? AppColors.darkTextSecondary : AppColors.textSecondary;
    final accent = isDark ? const Color(0xFF00BEFA) : const Color(0xFF2470E4);

    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: secondary.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.workspace_premium_outlined, color: accent, size: 24),
            ),
            const SizedBox(height: 14),
            Text(
              'For $packageNames subscribers',
              style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w600, fontSize: 18, height: 1.3, color: textColor),
            ),
            const SizedBox(height: 8),
            Text(
              'Only subscribers of $packageNames can register for and join this live session. '
              'Get the package to join it, along with everything else it includes.',
              style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w400, fontSize: 14, height: 1.45, color: secondary),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: onViewPackage,
                style: ElevatedButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
                ),
                child: const Text('View package', style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w500, fontSize: 16)),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text('Not now', style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w500, fontSize: 15, color: secondary)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
