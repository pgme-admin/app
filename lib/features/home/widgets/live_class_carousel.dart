import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:pgme/core/models/live_session_model.dart';
import 'package:pgme/core/models/banner_model.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/features/home/logic/banner_session.dart';
import 'package:pgme/features/home/logic/live_now.dart';
import 'package:pgme/features/home/providers/dashboard_provider.dart';
import 'package:pgme/features/home/widgets/home_ui.dart';
import 'package:pgme/features/home/widgets/live_class_banner.dart';
import 'package:pgme/features/home/widgets/whole_image.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/features/sessions/session_cta.dart';
import 'package:pgme/features/sessions/widgets/session_timing_widgets.dart';

class LiveClassCarousel extends StatefulWidget {
  final List<LiveSessionModel> sessions;
  final List<BannerModel> banners;

  /// Null: the platform the app runs on (iOS sells nothing in the app).
  final bool? isIOS;

  const LiveClassCarousel({
    super.key,
    required this.sessions,
    this.banners = const [],
    this.isIOS,
  });

  @override
  State<LiveClassCarousel> createState() => _LiveClassCarouselState();
}

class _LiveClassCarouselState extends State<LiveClassCarousel> with WidgetsBindingObserver {
  late PageController _pageController;
  int _currentPage = 0;
  Timer? _autoSlideTimer;

  // Banners that open a live session: what their button says depends on the
  // class and on this student (see banner_session.dart). Kept here, not in
  // the slides: the PageView rebuilds its slides as they come and go.
  final Map<String, BannerSessionInfo> _sessionInfo = {};
  final Set<String> _sessionLoading = {};
  Timer? _sessionRefresh;
  static const _sessionRefreshEvery = Duration(minutes: 5);

  // Each banner's own width / height, once its image is known (round 7,
  // Aviraj: "the banner is cut off"): slides are as tall as the tallest
  // banner needs, and every image is drawn whole.
  final Map<String, double> _ratios = {};

  // Get total count of all items (sessions + banners)
  int get _totalItems => widget.sessions.length + widget.banners.length;

  bool get _isIOS => widget.isIOS ?? Platform.isIOS;

  Set<String> get _sessionIds => {
        for (final b in widget.banners)
          if (bannerSessionId(linkType: b.linkType, linkUrl: b.linkUrl) case final String id) id
      };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pageController = PageController(initialPage: 0);

    // Start auto-slide if there are multiple items
    if (_totalItems > 1) {
      _startAutoSlide();
    }
    _loadRatios();
    // After the first paint: the banners show "View Details" until then.
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSessionBanners());
    _sessionRefresh = Timer.periodic(_sessionRefreshEvery, (_) => _loadSessionBanners(all: true));
  }

  @override
  void didUpdateWidget(covariant LiveClassCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.banners, widget.banners)) {
      _loadRatios();
      final ids = _sessionIds;
      _sessionInfo.removeWhere((id, _) => !ids.contains(id));
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadSessionBanners());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Registered or bought on the web, or the class started meanwhile.
    if (state == AppLifecycleState.resumed) _loadSessionBanners(all: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoSlideTimer?.cancel();
    _sessionRefresh?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  /// Reads each banner image's own aspect ratio (cached for the run).
  void _loadRatios() {
    for (final b in widget.banners) {
      final url = b.imageUrl.trim();
      if (url.isEmpty || _ratios.containsKey(url)) continue;
      final known = WholeImageRatios.cached(url);
      if (known != null) {
        _ratios[url] = known;
        continue;
      }
      WholeImageRatios.resolve(url, WholeImageRatios.network(url)).then((r) {
        if (!mounted || r == null) return;
        setState(() => _ratios[url] = r);
      });
    }
  }

  /// The image ratio the slides use: the tallest banner's, 16:9 until one is
  /// known, kept between 4:5 and 3:1 (an odd upload is letterboxed, never
  /// cut).
  double _slideImageRatio() {
    double? tallest;
    for (final b in widget.banners) {
      final r = _ratios[b.imageUrl.trim()];
      if (r != null && (tallest == null || r < tallest)) tallest = r;
    }
    return (tallest ?? 16 / 9).clamp(0.8, 3.0).toDouble();
  }

  /// Loads the session banners not known yet ([all]: every one again).
  void _loadSessionBanners({bool all = false, String? only}) {
    if (!mounted) return;
    List<HomeLiveSession> known = const [];
    try {
      known = context.read<DashboardProvider>().liveSessions;
    } catch (_) {
      // No home above (a test): each session is fetched on its own.
    }
    for (final id in _sessionIds) {
      if (only != null && id != only) continue;
      if (!all && only == null && _sessionInfo.containsKey(id)) continue;
      if (!_sessionLoading.add(id)) continue;
      HomeLiveSession? listed;
      for (final e in known) {
        if (e.id == id) listed = e;
      }
      loadBannerSession(id, known: listed).then((info) {
        if (!mounted || info == null) return;
        setState(() => _sessionInfo[id] = info);
      }).whenComplete(() => _sessionLoading.remove(id)).ignore();
    }
  }

  /// Pause while the student's finger is on the carousel; after they let go
  /// the countdown starts again, so a banner they swiped to stays put for a
  /// full interval (it used to move on within a second).
  void _pauseAutoSlide() => _autoSlideTimer?.cancel();

  void _resumeAutoSlide() {
    _autoSlideTimer?.cancel();
    if (_totalItems > 1) _startAutoSlide();
  }

  void _startAutoSlide() {
    _autoSlideTimer?.cancel();
    _autoSlideTimer = Timer.periodic(const Duration(seconds: 5), (timer) {
      // No automatic sliding for students who asked the system to reduce
      // motion (checked on each tick: MediaQuery is not readable in initState).
      if (mounted && MediaQuery.maybeOf(context)?.disableAnimations == true) return;
      if (mounted && _pageController.hasClients) {
        final nextPage = (_currentPage + 1) % _totalItems;
        _pageController.animateToPage(
          nextPage,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeInOut,
        );
      }
    });
  }

  void _onPageChanged(int page) {
    setState(() {
      _currentPage = page;
    });
  }

  /// Calculate the total carousel height:
  /// image (using 4:5 aspect ratio on available width) + text/buttons area below.
  /// This fixed height is used for ALL items so the UI doesn't jump.
  double _getCarouselHeight(BuildContext context) {
    final isTablet = ResponsiveHelper.isTablet(context);
    final horizontalPadding = isTablet ? 24.0 * 2 : 16.0 * 2;
    final screenWidth = MediaQuery.of(context).size.width;
    final maxContentWidth = ResponsiveHelper.getMaxContentWidth(context);
    final availableWidth = (screenWidth - horizontalPadding).clamp(0, maxContentWidth).toDouble();

    // The banners' own shape (see _slideImageRatio), never taller than
    // 45% of the screen; a taller image is letterboxed, not cropped.
    final maxImageHeight = MediaQuery.of(context).size.height * 0.45;
    final byRatio = availableWidth / _slideImageRatio();
    final imageHeight = byRatio > maxImageHeight ? maxImageHeight : byRatio;

    // Space below image for text + buttons (title + time + buttons + padding)
    // This reserves the same height whether or not a session has buttons
    final belowImageHeight = isTablet ? 86.0 : 68.0;

    return imageHeight + belowImageHeight;
  }

  Widget _buildCarouselItem(int index) {
    // Show sessions first, then banners
    if (index < widget.sessions.length) {
      return LiveClassBanner(session: widget.sessions[index]);
    } else {
      final bannerIndex = index - widget.sessions.length;
      // Wrap promotional banner to occupy same height — image fills, no text below
      return _bannerSlide(widget.banners[bannerIndex]);
    }
  }

  Widget _bannerSlide(BannerModel banner) {
    final id = bannerSessionId(linkType: banner.linkType, linkUrl: banner.linkUrl);
    return _PromotionalBannerWrapper(
      banner: banner,
      session: id == null ? null : _sessionInfo[id],
      isIOS: _isIOS,
      onSessionReturn: id == null ? null : () => _loadSessionBanners(only: id, all: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    // If no items at all, don't show anything
    if (_totalItems == 0) {
      return const SizedBox.shrink();
    }

    final isTablet = ResponsiveHelper.isTablet(context);
    final dotSize = isTablet ? 12.0 : 8.0;
    final activeDotWidth = isTablet ? 36.0 : 24.0;
    final carouselHeight = _getCarouselHeight(context);

    // Grows once to the banners' real shape when their images arrive.
    final resize = HomeTokens.animate(context) ? const Duration(milliseconds: 220) : Duration.zero;

    // Single item - no carousel needed
    if (_totalItems == 1) {
      return AnimatedContainer(
        duration: resize,
        curve: Curves.easeOut,
        height: carouselHeight,
        child: widget.sessions.isNotEmpty
            ? LiveClassBanner(session: widget.sessions.first)
            : _bannerSlide(widget.banners.first),
      );
    }

    // Multiple items - show carousel
    return Column(
      children: [
        AnimatedContainer(
          duration: resize,
          curve: Curves.easeOut,
          height: carouselHeight,
          child: Listener(
            onPointerDown: (_) => _pauseAutoSlide(),
            onPointerUp: (_) => _resumeAutoSlide(),
            onPointerCancel: (_) => _resumeAutoSlide(),
            child: PageView.builder(
              controller: _pageController,
              onPageChanged: _onPageChanged,
              itemCount: _totalItems,
              itemBuilder: (context, index) => _buildCarouselItem(index),
            ),
          ),
        ),
        SizedBox(height: isTablet ? 18 : 12),

        // Indicator dots
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(
            _totalItems,
            (index) => Container(
              margin: EdgeInsets.symmetric(horizontal: isTablet ? 6 : 4),
              width: _currentPage == index ? activeDotWidth : dotSize,
              height: dotSize,
              decoration: BoxDecoration(
                color: _currentPage == index
                    ? const Color(0xFF2470E4)
                    : const Color(0xFFD9D9D9),
                borderRadius: BorderRadius.circular(dotSize / 2),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PromotionalBannerWrapper extends StatefulWidget {
  final BannerModel banner;

  /// Set for a banner that opens a live session, once its state is known.
  final BannerSessionInfo? session;
  final bool isIOS;

  /// The session page this banner opened was closed: load it again.
  final VoidCallback? onSessionReturn;

  const _PromotionalBannerWrapper({
    required this.banner,
    this.session,
    this.isIOS = false,
    this.onSessionReturn,
  });

  @override
  State<_PromotionalBannerWrapper> createState() => _PromotionalBannerWrapperState();
}

class _PromotionalBannerWrapperState extends State<_PromotionalBannerWrapper> {
  final _guard = HomeTapGuard();

  BannerModel get banner => widget.banner;

  bool get _hasLink =>
      banner.linkType != null &&
      banner.linkType != 'none' &&
      banner.linkUrl != null &&
      banner.linkUrl!.isNotEmpty;

  Future<void> _handleTap(BuildContext context) async {
    if (!_hasLink) return;
    switch (banner.linkType) {
      case 'internal':
        // Back from the session page (opened from the picture or "View
        // Details"), re-read the button like the button path does: a student
        // who registered there sees "View Details", not "Click here to
        // register". Null for a banner that does not open a session.
        final onReturn = widget.onSessionReturn;
        context.push(banner.linkUrl!).whenComplete(() => onReturn?.call());
        break;
      case 'external':
        final url = Uri.parse(banner.linkUrl!);
        if (await canLaunchUrl(url)) {
          await launchUrl(url, mode: LaunchMode.externalApplication);
        }
        break;
    }
  }

  /// The button of a session banner: joins, registers, or opens the page,
  /// as the label says (session_cta.dart). "View Details" keeps the
  /// banner's own link.
  void _onSessionButton(BuildContext context, SessionCta cta) {
    if (!_guard.allow()) return;
    if (cta.kind == SessionCtaKind.details) {
      _handleTap(context);
      return;
    }
    homeHaptic();
    final onReturn = widget.onSessionReturn;
    context.push(cta.route).whenComplete(() => onReturn?.call());
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.session;
    if (info == null) return _build(context, label: kViewDetails, onButton: () => _handleTap(context));
    // Follows the clock: "Click here to register" turns into "Click here to
    // join" when joining opens, without a reload.
    return SessionTimingBuilder(
      session: info.session,
      fetchedAt: info.fetchedAt,
      builder: (context, timing) {
        final cta = sessionCta(
          sessionId: info.session.sessionId,
          timing: timing,
          seat: info.seat,
          registered: info.registered,
          isIOS: widget.isIOS,
        );
        return _build(context, label: cta.label, onButton: () => _onSessionButton(context, cta));
      },
    );
  }

  Widget _build(BuildContext context, {required String label, required VoidCallback onButton}) {
    final isTablet = ResponsiveHelper.isTablet(context);
    final belowImageHeight = isTablet ? 86.0 : 68.0;
    final titleSize = isTablet ? 20.0 : 14.0;
    final buttonFontSize = isTablet ? 15.0 : 11.0;
    final buttonPaddingH = isTablet ? 24.0 : 14.0;
    final buttonPaddingV = isTablet ? 10.0 : 6.0;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: isTablet ? 24 : 16),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: ResponsiveHelper.getMaxContentWidth(context),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Banner image
              Expanded(
                child: GestureDetector(
                  onTap: () => _handleTap(context),
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(isTablet ? 20 : 14),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.1),
                          blurRadius: isTablet ? 12 : 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(isTablet ? 20 : 14),
                      // The whole banner, never cropped: letterboxed on the
                      // card colour when its shape differs from the slide.
                      child: ColoredBox(
                        color: isDark ? AppColors.darkCardBackground : const Color(0xFFEEF3FF),
                        child: CachedNetworkImage(
                          imageUrl: banner.imageUrl,
                          width: double.infinity,
                          height: double.infinity,
                          fit: BoxFit.contain,
                          placeholder: (context, url) => const SizedBox.expand(),
                          errorWidget: (context, url, error) => Center(
                            child: Icon(Icons.image_not_supported, size: 48, color: Colors.grey[400]),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // Title + optional button below image
              SizedBox(
                height: belowImageHeight,
                child: Padding(
                  padding: EdgeInsets.only(top: isTablet ? 10 : 7, left: 2, right: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (banner.title.isNotEmpty) ...[
                        Text(
                          banner.title,
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            fontWeight: FontWeight.w600,
                            fontSize: titleSize,
                            color: isDark ? Colors.white : const Color(0xFF1A1A1A),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        SizedBox(height: isTablet ? 8 : 5),
                      ],
                      if (_hasLink) ...[
                        // The longer session words ("Click here to register")
                        // shrink to fit a narrow phone at large text sizes.
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Semantics(
                              button: true,
                              label: banner.title.isEmpty ? label : '$label, ${banner.title}',
                              excludeSemantics: true,
                              child: GestureDetector(
                                onTap: onButton,
                                child: Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: buttonPaddingH,
                                    vertical: buttonPaddingV,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF2470E4),
                                    borderRadius: BorderRadius.circular(isTablet ? 10 : 7),
                                  ),
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontWeight: FontWeight.w500,
                                      fontSize: buttonFontSize,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
