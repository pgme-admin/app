import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:pgme/features/home/widgets/live_class_banner.dart' show SessionAccessChip;
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/models/live_session_model.dart';
import 'package:pgme/core/services/dashboard_service.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/widgets/skeletons.dart';
import 'package:pgme/core/widgets/state_views.dart';
import 'package:pgme/core/widgets/tappable.dart';
import 'package:pgme/features/sessions/server_clock.dart';
import 'package:pgme/features/sessions/session_schedule.dart';
import 'package:pgme/features/sessions/widgets/session_timing_widgets.dart';

class SeriesSessionsScreen extends StatefulWidget {
  final String seriesId;
  final String? seriesName;

  const SeriesSessionsScreen({
    super.key,
    required this.seriesId,
    this.seriesName,
  });

  @override
  State<SeriesSessionsScreen> createState() => _SeriesSessionsScreenState();
}

class _SeriesSessionsScreenState extends State<SeriesSessionsScreen> {
  final DashboardService _dashboardService = DashboardService();
  List<LiveSessionModel> _sessions = [];
  DateTime? _fetchedAt;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadSessions();
  }

  Future<void> _loadSessions() async {
    // Pull to refresh keeps the list on screen; only the first load (or a
    // retry from the error state) shows the placeholder.
    final isRefresh = _sessions.isNotEmpty;
    setState(() {
      if (!isRefresh) _isLoading = true;
      _error = null;
    });

    try {
      final sessions = await _dashboardService.getLiveSessionsBySeries(widget.seriesId);

      if (mounted) {
        setState(() {
          _sessions = sessions;
          _fetchedAt = ServerClock.now();
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      if (isRefresh) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(friendlyErrorMessage(e)),
          action: SnackBarAction(label: 'Retry', onPressed: _loadSessions),
        ));
        return;
      }
      setState(() {
        _error = friendlyErrorMessage(e);
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;
    final themeProvider = Provider.of<ThemeProvider>(context);
    final isDark = themeProvider.isDarkMode;
    final isTablet = ResponsiveHelper.isTablet(context);
    final hPadding = isTablet ? ResponsiveHelper.horizontalPadding(context) : 16.0;

    final backgroundColor = isDark ? AppColors.darkBackground : Colors.white;
    final textColor = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondaryTextColor = isDark ? AppColors.darkTextSecondary : const Color(0xFF666666);
    final cardBgColor = isDark ? AppColors.darkCardBackground : Colors.white;
    final iconColor = isDark ? const Color(0xFF00BEFA) : const Color(0xFF2470E4);

    return Scaffold(
      backgroundColor: backgroundColor,
      body: Column(
        children: [
          // Header
          Padding(
            padding: EdgeInsets.only(top: topPadding + 12, left: hPadding, right: hPadding),
            child: Row(
              children: [
                AppBackButton(color: textColor),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    'Live Sessions',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontWeight: FontWeight.w500,
                      fontSize: isTablet ? 26 : 20,
                      color: textColor,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 8),

          // Series name subtitle
          if (widget.seriesName != null)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: hPadding),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  widget.seriesName!,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontWeight: FontWeight.w400,
                    fontSize: isTablet ? 18 : 14,
                    color: secondaryTextColor,
                  ),
                ),
              ),
            ),

          const SizedBox(height: 16),

          // Content
          Expanded(
            child: _isLoading
                ? SkeletonCardList(
                    padding: EdgeInsets.fromLTRB(hPadding, 0, hPadding, 16),
                  )
                : _error != null
                    ? AppErrorState(
                        title: 'Failed to load sessions',
                        message: _error!,
                        onRetry: _loadSessions,
                      )
                    : _sessions.isEmpty
                        ? RefreshIndicator(
                            onRefresh: _loadSessions,
                            child: const AppEmptyState(
                              icon: Icons.videocam_off_outlined,
                              title: 'No live sessions available',
                              message: 'Check back later for upcoming sessions',
                              scrollable: true,
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: _loadSessions,
                            child: Center(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: ResponsiveHelper.getMaxContentWidth(context)),
                                child: ListView.builder(
                                  physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
                                  padding: EdgeInsets.symmetric(horizontal: hPadding),
                                  itemCount: _sessions.length,
                                  itemBuilder: (context, index) {
                                    final session = _sessions[index];
                                    return _buildSessionCard(
                                      session,
                                      isDark: isDark,
                                      textColor: textColor,
                                      secondaryTextColor: secondaryTextColor,
                                      cardBgColor: cardBgColor,
                                      iconColor: iconColor,
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
          ),
        ],
      ),
    );
  }

  Widget _buildSessionCard(
    LiveSessionModel session, {
    required bool isDark,
    required Color textColor,
    required Color secondaryTextColor,
    required Color cardBgColor,
    required Color iconColor,
  }) {
    // One state function for every session screen: the beam only while the
    // server says live, times in IST, a weekly session's schedule and class
    // count, the class length in hours. Rebuilds itself at each boundary.
    return SessionTimingBuilder(
      session: session,
      fetchedAt: _fetchedAt,
      builder: (context, timing) => _buildSessionCardBody(
        session,
        timing,
        isDark: isDark,
        textColor: textColor,
        secondaryTextColor: secondaryTextColor,
        cardBgColor: cardBgColor,
        iconColor: iconColor,
      ),
    );
  }

  Widget _buildSessionCardBody(
    LiveSessionModel session,
    SessionTiming timing, {
    required bool isDark,
    required Color textColor,
    required Color secondaryTextColor,
    required Color cardBgColor,
    required Color iconColor,
  }) {
    final isTablet = ResponsiveHelper.isTablet(context);
    final scheduleText = timing.scheduleText;
    final classCount = timing.classCountText;
    final duration = timing.durationText;

    return Tappable(
      onTap: () {
        // Navigate to session details
        context.push('/session/${session.sessionId}');
      },
      pressedOpacity: 0.8,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          color: cardBgColor,
          borderRadius: BorderRadius.circular(isTablet ? 22 : 16),
          boxShadow: isDark
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 4),
                  ),
                ]
              : [
                  const BoxShadow(
                    color: Color(0x1A000000),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Thumbnail
            ClipRRect(
              borderRadius: BorderRadius.vertical(top: Radius.circular(isTablet ? 22 : 16)),
              child: Stack(
                children: [
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: session.thumbnailUrl != null
                        ? Image.network(
                            session.thumbnailUrl!,
                            width: double.infinity,
                            height: double.infinity,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) {
                              return Container(
                                color: isDark ? AppColors.darkSurface : const Color(0xFFE0E0E0),
                                child: Icon(
                                  Icons.videocam_outlined,
                                  size: 48,
                                  color: secondaryTextColor,
                                ),
                              );
                            },
                          )
                        : Container(
                            color: isDark ? AppColors.darkSurface : const Color(0xFFE0E0E0),
                            child: Icon(
                              Icons.videocam_outlined,
                              size: 48,
                              color: secondaryTextColor,
                            ),
                          ),
                  ),
                  if (session.hasAccessRule)
                    Positioned(
                      top: 12,
                      right: 12,
                      child: SessionAccessChip(session: session, fontSize: isTablet ? 12 : 10, isTablet: isTablet),
                    ),
                  // Status badge: the beam only while the server says live
                  Positioned(
                    top: 12,
                    left: 12,
                    child: SessionStatusBadge(
                      timing: timing,
                      fontSize: isTablet ? 13 : 11,
                      borderRadius: 12,
                    ),
                  ),
                ],
              ),
            ),

            // Content
            Padding(
              padding: EdgeInsets.all(isTablet ? 22 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Title
                  Text(
                    session.title,
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontWeight: FontWeight.w600,
                      fontSize: isTablet ? 20 : 16,
                      color: textColor,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),

                  const SizedBox(height: 8),

                  // Date and time
                  Row(
                    children: [
                      Icon(
                        Icons.calendar_today_outlined,
                        size: isTablet ? 18 : 14,
                        color: iconColor,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          timing.cardLine,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: isTablet ? 15 : 12,
                            color: timing.showsLiveBeam ? const Color(0xFFE53935) : secondaryTextColor,
                            fontWeight: timing.showsLiveBeam ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                    ],
                  ),

                  // Weekly: "Every Wednesday, 7:00 PM to 9:00 PM IST", with
                  // the overtime note under it.
                  if (scheduleText != null) ...[
                    const SizedBox(height: 6),
                    _infoRow(Icons.repeat, scheduleText, iconColor, secondaryTextColor, isTablet,
                        secondary: timing.overtimeText),
                  ],

                  // Class length ("2 hours"), and "Class 3 of 9"
                  if (duration.isNotEmpty || classCount != null) ...[
                    const SizedBox(height: 6),
                    _infoRow(
                      Icons.access_time,
                      [
                        if (duration.isNotEmpty) timing.isRepeating ? '$duration a class' : duration,
                        if (classCount != null) classCount,
                      ].join(' · '),
                      iconColor,
                      secondaryTextColor,
                      isTablet,
                    ),
                  ],

                  if (session.facultyName != null) ...[
                    const SizedBox(height: 12),
                    // Faculty info
                    Row(
                      children: [
                        CircleAvatar(
                          radius: isTablet ? 20 : 14,
                          backgroundColor: isDark ? AppColors.darkSurface : const Color(0xFFE0E0E0),
                          backgroundImage: session.facultyPhotoUrl != null
                              ? NetworkImage(session.facultyPhotoUrl!)
                              : null,
                          child: session.facultyPhotoUrl == null
                              ? Icon(
                                  Icons.person,
                                  size: isTablet ? 20 : 14,
                                  color: secondaryTextColor,
                                )
                              : null,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            session.facultyName!,
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: isTablet ? 15 : 12,
                              fontWeight: FontWeight.w500,
                              color: textColor,
                            ),
                          ),
                        ),
                      ],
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

  Widget _infoRow(IconData icon, String text, Color iconColor, Color textColor, bool isTablet, {String? secondary}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: isTablet ? 18 : 14, color: iconColor),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontFamily: 'Poppins', fontSize: isTablet ? 15 : 12, color: textColor),
              ),
              if (secondary != null)
                Text(
                  secondary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: isTablet ? 13 : 11,
                    color: textColor.withValues(alpha: 0.8),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
