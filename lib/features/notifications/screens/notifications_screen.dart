import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/models/notification_model.dart';
import 'package:pgme/features/notifications/providers/notification_provider.dart';
import 'package:pgme/core/widgets/app_dialog.dart';
import 'package:pgme/core/utils/display_format.dart';
import 'package:pgme/core/widgets/skeletons.dart';
import 'package:pgme/core/widgets/state_views.dart';
import 'package:pgme/core/widgets/app_back_button.dart';

/// "5 minutes ago" up to a week, then the date ("12 Mar 2026", IST), so an
/// older notice says exactly when it came.
String _formatTimeAgo(DateTime dateTime) {
  final now = DateTime.now();
  final difference = now.difference(dateTime);

  if (difference.inSeconds < 60) {
    return 'Just now';
  } else if (difference.inMinutes < 60) {
    final minutes = difference.inMinutes;
    return '$minutes ${minutes == 1 ? 'minute' : 'minutes'} ago';
  } else if (difference.inHours < 24) {
    final hours = difference.inHours;
    return '$hours ${hours == 1 ? 'hour' : 'hours'} ago';
  } else if (difference.inDays < 7) {
    final days = difference.inDays;
    return '$days ${days == 1 ? 'day' : 'days'} ago';
  } else {
    return formatIstDate(dateTime);
  }
}

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _loadNotifications();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _loadNotifications() {
    Future.microtask(() {
      if (mounted) {
        context.read<NotificationProvider>().loadNotifications();
      }
    });
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      context.read<NotificationProvider>().loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    final isDark = themeProvider.isDarkMode;
    final backgroundColor = isDark ? AppColors.darkBackground : Colors.white;
    final textColor = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondaryTextColor = isDark ? AppColors.darkTextSecondary : AppColors.textSecondary;
    final isTablet = ResponsiveHelper.isTablet(context);

    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: AppBar(
        backgroundColor: backgroundColor,
        elevation: 0,
        leading: AppBackButton(color: textColor),
        title: Text(
          'Notifications',
          style: TextStyle(
            fontFamily: 'Poppins',
            fontWeight: FontWeight.w600,
            fontSize: isTablet ? 24 : 18,
            color: textColor,
          ),
        ),
        centerTitle: true,
      ),
      body: Consumer<NotificationProvider>(
        builder: (context, provider, _) {
          final hasItems = provider.notifications.isNotEmpty;
          // Rows shaped like the tiles while the first page loads. A reload
          // with notifications already here keeps them on screen.
          if (provider.isLoading && !hasItems) {
            return SkeletonRowList(
              circleLeading: true,
              leadingSize: isTablet ? 56 : 44,
              padding: EdgeInsets.symmetric(
                horizontal: isTablet ? 24 : 16,
                vertical: isTablet ? 16 : 12,
              ),
              spacing: isTablet ? 28 : 24,
            );
          }

          if (provider.error != null && !hasItems) {
            return _buildErrorState(provider, textColor, secondaryTextColor, isTablet);
          }

          if (!hasItems) {
            return _buildEmptyState(provider, secondaryTextColor, isTablet);
          }

          final list = RefreshIndicator(
            onRefresh: provider.refresh,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: ResponsiveHelper.getMaxContentWidth(context),
                ),
                child: ListView.builder(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
                  padding: EdgeInsets.symmetric(vertical: isTablet ? 12 : 8),
                  itemCount: provider.notifications.length + (provider.isLoadingMore ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == provider.notifications.length) {
                      return const Center(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: CircularProgressIndicator(),
                        ),
                      );
                    }

                    final notification = provider.notifications[index];
                    return _NotificationTile(
                      notification: notification,
                      isDark: isDark,
                      isTablet: isTablet,
                      onTap: () => _onNotificationTap(notification, provider),
                      onDismiss: () => _onNotificationDismiss(notification, provider),
                    );
                  },
                ),
              ),
            ),
          );
          if (provider.error == null) return list;
          // A refresh failed: the list stays, with the reason and a Retry.
          return Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(isTablet ? 24 : 16, 4, isTablet ? 24 : 16, 4),
                child: RefreshFailedBanner(
                  message: friendlyErrorMessage(provider.error),
                  onRetry: provider.refresh,
                ),
              ),
              Expanded(child: list),
            ],
          );
        },
      ),
    );
  }

  Widget _buildErrorState(
    NotificationProvider provider,
    Color textColor,
    Color secondaryTextColor,
    bool isTablet,
  ) {
    return AppErrorState(
      title: 'Failed to load notifications',
      message: friendlyErrorMessage(provider.error),
      onRetry: () => provider.loadNotifications(),
    );
  }

  /// Pull down still refreshes an empty list.
  Widget _buildEmptyState(
    NotificationProvider provider,
    Color secondaryTextColor,
    bool isTablet,
  ) {
    return RefreshIndicator(
      onRefresh: provider.refresh,
      child: const AppEmptyState(
        icon: Icons.notifications_none_outlined,
        title: 'No notifications yet',
        message: "You'll see your notifications here",
        scrollable: true,
      ),
    );
  }

  void _onNotificationTap(NotificationModel notification, NotificationProvider provider) {
    if (!notification.isRead) {
      provider.markAsRead(notification.notificationId);
    }

    // Always navigate to the detail screen
    context.push('/notification-detail', extra: notification);
  }

  void _onNotificationDismiss(NotificationModel notification, NotificationProvider provider) {
    // Optimistically remove from local state first
    provider.removeNotificationLocally(notification);

    bool undoClicked = false;
    showAppDialog(
      context,
      message: 'Notification deleted',
      type: AppDialogType.info,
      actionLabel: 'Undo',
      onAction: () {
        undoClicked = true;
        provider.restoreNotification(notification);
      },
    ).then((_) {
      // Dialog closed without undo — now permanently delete from server
      if (!undoClicked) {
        provider.deleteNotificationOnServer(notification.notificationId);
      }
    });
  }
}

class _NotificationTile extends StatelessWidget {
  final NotificationModel notification;
  final bool isDark;
  final bool isTablet;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  const _NotificationTile({
    required this.notification,
    required this.isDark,
    required this.isTablet,
    required this.onTap,
    required this.onDismiss,
  });

  IconData _getNotificationIcon() {
    switch (notification.notificationType) {
      case 'push':
        return Icons.notifications_active_outlined;
      case 'email':
        return Icons.email_outlined;
      case 'sms':
        return Icons.message_outlined;
      case 'in_app':
      default:
        return Icons.info_outline;
    }
  }

  @override
  Widget build(BuildContext context) {
    final textColor = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondaryTextColor = isDark ? AppColors.darkTextSecondary : AppColors.textSecondary;
    final backgroundColor = isDark ? AppColors.darkCardBackground : Colors.white;
    final unreadBackground = isDark
        ? AppColors.primaryBlue.withValues(alpha: 0.1)
        : AppColors.primaryBlue.withValues(alpha: 0.05);

    return Dismissible(
      key: Key(notification.notificationId),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onDismiss(),
      background: Container(
        color: AppColors.error,
        alignment: Alignment.centerRight,
        padding: EdgeInsets.only(right: isTablet ? 28 : 20),
        child: Icon(
          Icons.delete_outline,
          color: Colors.white,
          size: isTablet ? 28 : 24,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: isTablet ? 24 : 16,
            vertical: isTablet ? 16 : 12,
          ),
          color: notification.isRead ? backgroundColor : unreadBackground,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Icon
              Container(
                width: isTablet ? 60 : 44,
                height: isTablet ? 60 : 44,
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.darkSurface
                      : const Color(0xFFF5F5F5),
                  borderRadius: BorderRadius.circular(isTablet ? 16 : 12),
                ),
                child: Icon(
                  _getNotificationIcon(),
                  size: isTablet ? 28 : 22,
                  color: notification.isRead ? secondaryTextColor : AppColors.primaryBlue,
                ),
              ),
              SizedBox(width: isTablet ? 16 : 12),

              // Content
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            notification.title,
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              fontWeight: notification.isRead ? FontWeight.w500 : FontWeight.w600,
                              fontSize: isTablet ? 19 : 15,
                              color: textColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (!notification.isRead)
                          Container(
                            width: isTablet ? 10 : 8,
                            height: isTablet ? 10 : 8,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColors.primaryBlue,
                            ),
                          ),
                      ],
                    ),
                    SizedBox(height: isTablet ? 6 : 4),
                    Text(
                      notification.message,
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontWeight: FontWeight.w400,
                        fontSize: isTablet ? 16 : 13,
                        color: secondaryTextColor,
                        height: 1.4,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: isTablet ? 8 : 6),
                    Text(
                      _formatTimeAgo(notification.sentAt),
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontWeight: FontWeight.w400,
                        fontSize: isTablet ? 15 : 12,
                        color: secondaryTextColor.withValues(alpha: 0.7),
                      ),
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

