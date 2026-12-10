import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart'
    show ScreenshotConfiguration, CompressFormat;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/bookmark_service.dart';
import 'package:pgme/core/services/download_service.dart';
import 'package:pgme/core/services/reader_files_service.dart';
import 'package:pgme/core/services/ebook_access_service.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/storage_service.dart';
import 'package:pgme/core/constants/api_constants.dart';
import 'package:pgme/core/utils/epub_file.dart';
import 'package:pgme/core/utils/epub_annotation.dart';
import 'package:pgme/core/utils/epub_page_gesture.dart';
import 'package:pgme/core/utils/epub_reader_bridge.dart';
import 'package:pgme/core/utils/epub_search.dart';
import 'package:pgme/core/utils/reader_load_error.dart';
import 'package:pgme/core/utils/reader_sample.dart';
import 'package:pgme/core/utils/epub_reader_theme.dart';
import 'package:pgme/core/widgets/epub_line_guide.dart';
import 'package:pgme/core/widgets/epub_appearance_sheet.dart';
import 'package:pgme/core/widgets/epub_navigation_sheet.dart';
import 'package:pgme/core/widgets/epub_annotation_menu.dart';
import 'package:pgme/core/widgets/epub_image_focus.dart';
import 'package:pgme/core/widgets/epub_markup_focus.dart';
import 'package:pgme/core/widgets/epub_note_editor.dart';
import 'package:pgme/core/widgets/epub_notes_panel.dart';
import 'package:pgme/core/widgets/epub_page_curl.dart';
import 'package:pgme/core/widgets/epub_search_bar.dart';
import 'package:pgme/core/widgets/epub_page_indicator.dart';
import 'package:pgme/core/widgets/sample_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pgme/core/services/epub_annotation_store.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/widgets/app_dialog.dart';
import 'package:pgme/core/widgets/app_back_button.dart';
import 'package:pgme/features/notes/logic/epub_tap_action.dart';
import 'package:pgme/features/notes/widgets/epub_page_arrow.dart';

class EpubViewerScreen extends StatefulWidget {
  final String? documentId;
  final String? epubUrl;
  final String? source;
  final OpenReaderFile? versionedFile;
  final VoidCallback? onReloadFile;
  final String title;

  /// A file already on the device (a sample): opened as it is.
  final String? filePath;

  /// Set when the book is a free sample: nothing is saved for it.
  final ReaderSample? sample;

  /// True when the reader is the pane beside a video ("Read Notes
  /// Alongside") instead of a screen of its own. The book, highlights,
  /// underlines, notes, bookmarks, search, text size and theme work as in
  /// the full-screen reader and are saved the same way (same document id and
  /// [source], same annotation store). What differs: a compact toolbar whose
  /// leading button closes the pane ([onClose]); the controls never hide
  /// (the close button lives there); the video screen owns orientation, so
  /// the portrait lock and two-page spreads only apply full screen.
  final bool embedded;

  /// Called by the toolbar's close button when [embedded] is true.
  final VoidCallback? onClose;

  /// Called once, when the first page is on screen.
  final VoidCallback? onReady;

  const EpubViewerScreen({
    super.key,
    this.documentId,
    this.epubUrl,
    this.source,
    this.versionedFile,
    this.onReloadFile,
    this.title = 'Reader',
    this.filePath,
    this.sample,
    this.embedded = false,
    this.onClose,
    this.onReady,
  });

  @override
  State<EpubViewerScreen> createState() => _EpubViewerScreenState();
}

/// The floating annotation menu: over a text selection ([keys] empty) or
/// over tapped annotations ([keys] = their EpubAnnotation keys).
class _ReaderMenu {
  const _ReaderMenu(this.rect, this.keys);
  final Rect rect;
  final List<String> keys;
  bool get forSelection => keys.isEmpty;
}

class _EpubViewerScreenState extends State<EpubViewerScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final EpubController _epubController = EpubController();
  late final BookmarkService _bookmarkService =
      BookmarkService(readerEdition: widget.versionedFile?.edition);
  String get _editionSuffix => widget.versionedFile?.edition == null
      ? '' : '_${widget.versionedFile!.edition}';
  String get _positionKey =>
      'epub_position_${_readerUserId}_${widget.source ?? 'ebook'}_${widget.documentId}$_editionSuffix';

  String? _localPath;
  Timer? _readerTimeout;
  CancelToken? _downloadCancelToken;
  bool _isLoading = true;
  bool _isEpubReady = false;
  bool _skipVersionedDownload = false;
  // Page-turn buttons (both platforms) fade after a few idle seconds so they
  // do not sit over the text; they stay tappable and come back when tapped.
  bool _pageButtonsDim = false;
  Timer? _pageButtonsTimer;
  bool _chaptersReady = false;
  bool _pageDisplayed = false;
  double _downloadProgress = 0;
  double _readProgress = 0;
  int? _sectionPagesLeft;
  String? _error;
  bool _isSearchOpen = false;
  bool _isSearchBusy = false;
  bool _isDarkMode = false;
  bool _isScrollMode = false;
  int _fontSize = 15;
  bool _twoPageLayout = true;
  EpubReadingTheme _readingTheme = EpubReadingTheme.followApp;
  EpubReadingFont _readingFont = EpubReadingFont.original;
  EpubLineSpacing _lineSpacing = EpubLineSpacing.original;
  EpubPageTurn _pageTurn = EpubPageTurn.slide;
  bool _boldText = false;
  double _pageBrightness = 1;
  bool _portraitLock = false;
  bool _lineGuide = false;
  double _guideDimming = 0.4;
  int _guideLines = 2;
  final EpubLineGuideController _guide = EpubLineGuideController();
  bool _guideHint = false;
  // Measured distance between text lines (px), for a window of whole lines.
  double? _guidePitch;
  Timer? _guideHintTimer;
  Timer? _marksTimer;

  // Tapping the page hides/shows the header, progress row and bottom action
  // bar so the text gets the whole screen (matters most in landscape).
  bool _chromeVisible = true;
  // An image is being opened or shown in the focus view.
  bool _imageFocused = false;
  Timer? _selectionCheckTimer;
  final GlobalKey _bookKey = GlobalKey();
  _ReaderMenu? _menu;
  // Touches on the book, seen by Flutter (a Listener over the web view).
  // Taps (images, tables, highlights, controls) and swipes are recognised
  // here on Android and iOS (classifyEpubTouch), then looked up in the page.
  // The book page's own touch events do not reliably arrive from inside its
  // frame on iOS, and on Android its swipe detector dropped swipes (see
  // READER_DOWNLOADS_ROUND6_REPORT.md), so the page does not turn on its own.
  int? _pointer;
  Offset? _pointerDown;
  DateTime? _pointerDownAt;
  DateTime? _pointerFirstMoveAt;
  bool _pointerMoved = false;
  bool _pointerMulti = false;
  bool _touchDownHadSelection = false;
  bool _hasSelection = false;

  // Book view size + pending re-align after a resize (see _onBookViewSize).
  Size? _bookViewSize;
  Timer? _reanchorTimer;
  // Where the reader was before the book view started changing size: the
  // page is re-anchored here, not on the start of the page as laid out at
  // an in-between size (that is earlier in the text, so every resize round
  // trip, e.g. search open/closed or controls hidden/shown, slid the
  // reader back a page). Kept across resizes; cleared when the reader
  // moves: a page turn, a jump, or scrolling (a relocation that is not
  // the re-layout after a resize).
  String? _layoutAnchor;
  DateTime _lastResizeAt = DateTime.fromMillisecondsSinceEpoch(0);
  // Reading-mode switches reload the book (see _toggleReadingMode).
  int _viewerGeneration = 0;
  String? _resumeCfi;
  int _jumpSerial = 0;

  // Page turns (see _turnPage). The book is a web view that Flutter cannot
  // move or bend, so a turn is drawn with stills of the page laid over it.
  late final AnimationController _turnAnim = AnimationController(vsync: this);
  late final Animation<double> _turnCurve =
      CurvedAnimation(parent: _turnAnim, curve: Curves.easeInOut);
  ui.FragmentProgram? _curlProgram;
  ui.Image? _turnCover; // still under the moving page
  ui.Image? _turnImage; // the page that moves
  EpubPageTurn _turnStyle = EpubPageTurn.slide;
  bool _turning = false;
  bool? _queuedTurnForward;
  Completer<String?>? _turnRelocated;
  bool _atStart = false;
  bool _atEnd = false;
  // Web view stills: verified once per book. A device that returns blank
  // stills turns pages without animation for good. Two slow or failed stills
  // in a row (a busy phone, e.g. while page numbers are being counted) turn
  // the animation off for the next few turns only, then it is tried again,
  // so a slow moment never leaves Slide, Curl and Fast fade looking alike.
  bool _snapshotsVerified = false;
  int _blankSnapshots = 0;
  int _snapshotFailures = 0;
  int _turnsWithoutStill = 0;
  static const _turnsBeforeStillRetry = 8;
  bool get _snapshotsUnavailable =>
      _blankSnapshots >= 2 ||
      (_snapshotFailures >= 2 && _turnsWithoutStill < _turnsBeforeStillRetry);

  // Current selection
  String? _selectedCfi;
  String? _selectedText;
  Timer? _staleSelectionTimer;

  // Current location
  String _currentChapter = '';
  String? _currentCfi;
  String? _readerUserId;

  // Bookmarks — bookmarkId -> cfi (stored in bookmark's `note` field)
  final Map<String, String> _bookmarkCfis = {};
  final Map<String, DateTime> _bookmarkDates = {};
  List<EpubChapter> _chapters = [];
  // Bookmarks whose location is on the visible page (font changes move a
  // bookmark's location within the page, so it is matched by range).
  List<String> _pageBookmarkIds = const [];
  bool get _isCurrentLocationBookmarked => _pageBookmarkIds.isNotEmpty;
  bool _bookmarkBusy = false;

  // Page numbers (printed, fixed-layout or text-based), when the book has
  // them ready.
  EpubPageInfo? _pageInfo;

  // Highlights, underlines and page notes, and their way to the server.
  // Memory only until the account is known (see _attachStore).
  EpubAnnotationStore _store =
      EpubAnnotationStore(documentId: null, userId: '');
  bool _storeAttached = false;
  // The marks drawn on the page, by annotation key (see _syncMarks).
  final Map<String, ({String cfi, String type, String look})> _drawn = {};
  bool _helpersReady = false;

  // Where the listed annotations are, for the notes panel: worked out from
  // their locations each time (the page number saved with them is not used).
  Map<String, EpubPlace> _places = const {};
  final ValueNotifier<int> _placesChanged = ValueNotifier(0);
  bool _notesOpen = false;
  int _locateSerial = 0;

  // Undo (bottom bar + Notes panel), most recent last: annotation keys, as
  // in the PDF reader.
  final List<String> _undoStack = [];

  bool get _isSample => widget.sample != null;

  Color get _readerAccent => readingThemeIsDark(_readingTheme,
          Provider.of<ThemeProvider>(context, listen: false).isDarkMode)
      ? const Color(0xFF8ABFFF)
      : AppColors.primaryBlue;

  bool _dataLoaded = false;
  bool _readyReported = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final darkMode =
            Provider.of<ThemeProvider>(context, listen: false).isDarkMode;
        if (_readingTheme == EpubReadingTheme.followApp &&
            _isDarkMode != darkMode) {
          setState(() => _isDarkMode = darkMode);
          if (_isEpubReady) {
            unawaited(_applyReaderTheme());
          }
        }
      }
    });
    WidgetsBinding.instance.addObserver(this);
    _loadAppearance();
    _loadEpub();
    PageCurl.load().then((program) => _curlProgram = program);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back in the app, perhaps online again: save what is not saved.
    if (state == AppLifecycleState.resumed) unawaited(_store.retry());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_onStoreChanged);
    if (_storeAttached) _store.release();
    _placesChanged.dispose();
    _pageButtonsTimer?.cancel();
    _staleSelectionTimer?.cancel();
    _readerTimeout?.cancel();
    _selectionCheckTimer?.cancel();
    _guideHintTimer?.cancel();
    _marksTimer?.cancel();
    _guide.dispose();
    _downloadCancelToken?.cancel();
    // Beside a video the video screen owns the orientation.
    if (_portraitLock && !widget.embedded) {
      unawaited(
          SystemChrome.setPreferredOrientations(_defaultReaderOrientations()));
    }
    _reanchorTimer?.cancel();
    _turnAnim.dispose();
    _turnCover?.dispose();
    _turnImage?.dispose();
    super.dispose();
  }

  Future<void> _loadAppearance() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final theme = readingThemeFromName(prefs.getString('epub_reading_theme'));
    final font = readingFontFromName(prefs.getString('epub_reading_font'));
    final savedScroll = prefs.getBool('epub_scroll_mode') ?? false;
    final modeChanged = savedScroll != _isScrollMode;
    final appDark =
        Provider.of<ThemeProvider>(context, listen: false).isDarkMode;
    setState(() {
      _fontSize = (prefs.getInt('epub_font_size') ?? 15).clamp(13, 24).toInt();
      _twoPageLayout = prefs.getBool('epub_two_page_layout') ?? true;
      _readingTheme = theme;
      _readingFont = font;
      _lineSpacing = lineSpacingFromName(prefs.getString('epub_line_spacing'));
      _pageTurn = pageTurnFromName(prefs.getString('epub_page_turn'));
      _boldText = prefs.getBool('epub_bold_text') ?? false;
      _pageBrightness = (prefs.getDouble('epub_page_brightness') ?? 1)
          .clamp(0.75, 1.0)
          .toDouble();
      _isDarkMode = readingThemeIsDark(theme, appDark);
      _portraitLock = prefs.getBool('epub_portrait_lock') ?? false;
      _lineGuide = prefs.getBool('epub_line_guide') ?? false;
      _guideLines = (prefs.getInt('epub_guide_lines') ?? 2).clamp(1, 3).toInt();
      _guideDimming = (prefs.getDouble('epub_guide_dimming') ?? 0.4)
          .clamp(0.0, 0.7)
          .toDouble();
    });
    if (_portraitLock && !widget.embedded) {
      unawaited(SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown
      ]));
    }
    if (_isEpubReady) {
      unawaited(_epubController.setFontSize(fontSize: _fontSize.toDouble()));
      _refreshMarksSoon();
      unawaited(_applySpread(_wantsSpread(_bookViewSize)));
      unawaited(_applyReaderTheme());
    }
    if (modeChanged) _setReadingMode(savedScroll);
  }

  /// Two facing pages, as in Apple Books on iPad: only on a tablet held in
  /// landscape (two columns in portrait are too narrow to read), and only
  /// when the reader has the option on. Never in the pane beside a video:
  /// dragging the divider would switch between one and two pages.
  bool _wantsSpread(Size? size) =>
      !widget.embedded &&
      _twoPageLayout &&
      size != null &&
      ResponsiveHelper.isTablet(context) &&
      size.width > size.height &&
      size.width >= 800;

  bool get _isSpread => !_isScrollMode && _wantsSpread(_bookViewSize);

  Future<void> _applySpread(bool twoPages) async {
    // flutter_epub_viewer 1.2.8 passes the enum's toString() to epub.js;
    // epub.js expects the bare value ('auto' or 'none').
    await _epubController.webViewController?.evaluateJavascript(
        source: 'setSpread("${twoPages ? 'auto' : 'none'}")');
    final cfi = _currentCfi;
    if (mounted && cfi != null && cfi.isNotEmpty) {
      _epubController.display(cfi: cfi);
    }
  }

  Future<void> _showNavigation() async {
    _clearSelection();
    final saved = {
      for (final e in _bookmarkCfis.entries)
        if (!e.key.startsWith('__')) e.key: e.value
    };
    final places = {
      for (final p in await EpubReaderBridge.describe(
          _epubController, saved.values.toSet().toList()))
        p.cfi: p
    };
    if (!mounted) return;
    final order = places.keys.toList();
    final entries = [
      for (final e in saved.entries)
        EpubBookmarkEntry(
          id: e.key,
          cfi: e.value,
          chapter: places[e.value]?.chapter ?? '',
          page: places[e.value]?.page,
          created: _bookmarkDates[e.key],
        )
    ]..sort((a, b) {
        final ia = order.indexOf(a.cfi), ib = order.indexOf(b.cfi);
        return (ia < 0 ? 1 << 30 : ia).compareTo(ib < 0 ? 1 << 30 : ib);
      });
    final target = await showEpubNavigationSheet(
      context,
      chapters: _chapters,
      bookmarks: entries,
      onDeleteBookmark: _deleteBookmark,
      currentChapter: _currentChapter,
    );
    if (mounted && target != null) _displayCfi(target);
  }

  /// epub.js knows the displayed page count for the current spine section.
  /// EPUBs do not guarantee a fixed page count for a whole chapter, so this
  /// label is intentionally scoped to the current section and is hidden when
  /// the book is being scrolled.
  Future<void> _refreshSectionPages(String cfi, {bool retry = true}) async {
    try {
      final result = await _epubController.webViewController
          ?.evaluateJavascript(source: '''(function () {
            if (typeof rendition === 'undefined' || !rendition.location) return null;
            var end = rendition.location.end;
            if (!end || !end.displayed) return null;
            var progress = (typeof book !== 'undefined' && book.locations &&
              book.locations.length() > 0)
              ? book.locations.percentageFromCfi(rendition.location.start.cfi)
              : null;
            return JSON.stringify({cfi: rendition.location.start.cfi,
              page: end.displayed.page, total: end.displayed.total,
              progress: progress, atStart: rendition.location.atStart === true,
              atEnd: rendition.location.atEnd === true});
          })()''');
      if (!mounted || cfi != _currentCfi || result == null) return;
      final data = result is String ? jsonDecode(result) : result;
      if (data is! Map || data['cfi'] != cfi) return;
      final page = data['page'];
      final total = data['total'];
      final remaining = page is num && total is num && total > 0
          ? (total - page).clamp(0, total).toInt()
          : null;
      final measured = data['progress'];
      final progress = measured is num && measured.isFinite
          ? measured.clamp(0.0, 1.0).toDouble()
          : null;
      final useProgress = progress != null &&
          (progress > 0 || _readProgress == 0 || data['atStart'] == true);
      _atStart = data['atStart'] == true;
      _atEnd = data['atEnd'] == true;
      widget.sample?.setAtEnd(_atEnd);
      // Page numbers follow the screen's page size (rebuilt after a font
      // or layout change; ready shortly after opening). Scroll mode numbers
      // pages as the same screen would in page mode, as Apple Books does.
      final layoutKey = _pageLayoutKey;
      final prefs = await SharedPreferences.getInstance();
      final view = _bookViewSize;
      if (!mounted || cfi != _currentCfi) return;
      if (view != null && !view.isEmpty) {
        unawaited(EpubReaderBridge.paginate(_epubController, layoutKey,
            knownSize: prefs.getInt(_pageSizePrefKey(layoutKey)) ?? 0,
            savedCounts: prefs.getString(_pageCountsPrefKey(layoutKey)),
            width: view.width,
            height: view.height,
            spread: _isSpread));
      }
      final pages = await EpubReaderBridge.pageInfo(_epubController);
      if (!mounted || cfi != _currentCfi) return;
      final pagesChanged = pages?.current != _pageInfo?.current ||
          pages?.first != _pageInfo?.first ||
          pages?.total != _pageInfo?.total ||
          pages?.mode != _pageInfo?.mode;
      if (_sectionPagesLeft != remaining ||
          (useProgress && _readProgress != progress) ||
          pagesChanged) {
        setState(() {
          _sectionPagesLeft = remaining;
          if (useProgress) _readProgress = progress;
          _pageInfo = pages;
        });
      }
      if (progress == null && retry) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        if (mounted && cfi == _currentCfi) {
          await _refreshSectionPages(cfi, retry: false);
        }
      }
    } catch (e) {
      debugPrint('[EPUB] section progress unavailable: $e');
    }
  }

  /// The layout page numbers are counted for: text size, font, spacing,
  /// bold, spread and book view size. The book view size never includes a
  /// keyboard (see build).
  String get _pageLayoutKey {
    final view = _bookViewSize;
    return [
      _fontSize,
      _readingFont.name,
      _lineSpacing.name,
      _boldText,
      _isSpread,
      view?.width.round(),
      view?.height.round(),
    ].join('|');
  }

  /// Where the measured page size of this book in [layoutKey] is kept, so
  /// page numbers are the same every time the book is opened.
  String _pageSizePrefKey(String layoutKey) => 'epub_page_size_'
      '${_bookmarkKey('${widget.documentId ?? widget.epubUrl ?? ''}$_editionSuffix|$layoutKey')}';

  /// Where the exact page count of each chapter in [layoutKey] is kept.
  String _pageCountsPrefKey(String layoutKey) => 'epub_page_counts_'
      '${_bookmarkKey('${widget.documentId ?? widget.epubUrl ?? ''}$_editionSuffix|$layoutKey')}';

  void _showAppearanceSettings() {
    var guideTurnedOn = false;
    showEpubAppearanceSheet(
      context,
      fontSize: _fontSize,
      isTablet: ResponsiveHelper.isTablet(context),
      supportsAnimatedPageTurns: true,
      twoPageLayout: _twoPageLayout,
      isScrollMode: _isScrollMode,
      portraitLock: _portraitLock,
      boldText: _boldText,
      pageBrightness: _pageBrightness,
      lineGuide: _lineGuide,
      guideDimming: _guideDimming,
      readingTheme: _readingTheme,
      readingFont: _readingFont,
      lineSpacing: _lineSpacing,
      pageTurn: _pageTurn,
      accentColor: _readerAccent,
      onFontSizeChanged: (value) {
        setState(() => _fontSize = value);
        if (_isEpubReady) {
          unawaited(_epubController.setFontSize(fontSize: value.toDouble()));
          _refreshMarksSoon();
          _keepPlace();
        }
        SharedPreferences.getInstance()
            .then((prefs) => prefs.setInt('epub_font_size', value));
      },
      onTwoPageLayoutChanged: (value) {
        setState(() => _twoPageLayout = value);
        if (_isEpubReady) unawaited(_applySpread(_wantsSpread(_bookViewSize)));
        SharedPreferences.getInstance()
            .then((prefs) => prefs.setBool('epub_two_page_layout', value));
      },
      onReadingModeChanged: _setReadingMode,
      onReadingThemeChanged: _setReadingTheme,
      onReadingFontChanged: _setReadingFont,
      onLineSpacingChanged: (value) {
        setState(() => _lineSpacing = value);
        _refreshMarksSoon();
        if (_isEpubReady) {
          unawaited(_applyReaderTheme());
          _keepPlace();
        }
        SharedPreferences.getInstance()
            .then((prefs) => prefs.setString('epub_line_spacing', value.name));
      },
      onPageTurnChanged: (value) {
        setState(() => _pageTurn = value);
        SharedPreferences.getInstance()
            .then((prefs) => prefs.setString('epub_page_turn', value.name));
      },
      onBoldTextChanged: (value) {
        setState(() => _boldText = value);
        if (_isEpubReady) {
          unawaited(_applyReaderTheme());
          _keepPlace();
        }
        SharedPreferences.getInstance()
            .then((prefs) => prefs.setBool('epub_bold_text', value));
      },
      onPageBrightnessChanged: (value) {
        setState(() => _pageBrightness = value);
        SharedPreferences.getInstance()
            .then((prefs) => prefs.setDouble('epub_page_brightness', value));
      },
      onPortraitLockChanged: _setPortraitLock,
      layoutAppliesFullScreenOnly: widget.embedded,
      readerCanRotate: widget.embedded ||
          _defaultReaderOrientations().any((o) =>
              o == DeviceOrientation.landscapeLeft ||
              o == DeviceOrientation.landscapeRight),
      guideLines: _guideLines,
      onGuideLinesChanged: (value) {
        setState(() => _guideLines = value);
        SharedPreferences.getInstance()
            .then((prefs) => prefs.setInt('epub_guide_lines', value));
      },
      onLineGuideChanged: (value) {
        setState(() => _lineGuide = value);
        guideTurnedOn = value;
        if (value) _moveGuideToTop();
        SharedPreferences.getInstance()
            .then((prefs) => prefs.setBool('epub_line_guide', value));
      },
      onGuideDimmingChanged: (value) {
        setState(() => _guideDimming = value);
        SharedPreferences.getInstance()
            .then((prefs) => prefs.setDouble('epub_guide_dimming', value));
      },
    ).then((_) {
      // Shown once the sheet is out of the way.
      if (mounted && guideTurnedOn && _lineGuide) {
        unawaited(_showGuideHintOnce());
      }
    });
  }

  EpubTheme _currentReadingTheme() => epubReadingTheme(
      _readingTheme,
      _readingFont,
      Provider.of<ThemeProvider>(context, listen: false).isDarkMode,
      boldText: _boldText,
      lineSpacing: _lineSpacing);

  Future<void> _applyReaderTheme() async {
    try {
      await _epubController.updateTheme(theme: _currentReadingTheme());
      if (mounted) {
        await applyEpubLinkContrast(_epubController, _isDarkMode);
        await EpubReaderBridge.setDark(_epubController, _isDarkMode);
        _refreshMarksSoon();
      }
    } catch (e) {
      debugPrint('[EPUB] theme update unavailable: $e');
    }
  }

  /// Highlights and underlines are drawn over the text by position; after a
  /// theme, font, size or spacing change re-lays out the text, redraw them
  /// so they stay on their words.
  void _refreshMarksSoon() {
    _guidePitch = null;
    _marksTimer?.cancel();
    _marksTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted) unawaited(EpubReaderBridge.refreshMarks(_epubController));
    });
  }

  // ── Line guide ────────────────────────────────────────────────────

  /// Reading window height: [_guideLines] lines at the current text size
  /// and spacing, plus a little room.
  double get _guideBandHeight {
    final measured = _guidePitch;
    if (measured != null) return _guideLines * measured + 2;
    final pitch = measured ??
        _fontSize *
            switch (_lineSpacing) {
              EpubLineSpacing.compact => 1.4,
              EpubLineSpacing.relaxed => 1.75,
              EpubLineSpacing.original => 1.5,
            };
    return _guideLines * pitch + 8;
  }

  /// Puts the reading window on the text line at (x, y) (normalized), or,
  /// with [scan], on the first line below y. The window snaps to whole
  /// lines like Apple Books' guide; without text there it centres on y.
  Future<void> _moveGuideToLine(double x, double y, {bool scan = false}) async {
    final height = _bookViewSize?.height ?? 0;
    if (height <= 0) return;
    final line =
        await EpubReaderBridge.lineAt(_epubController, x, y, scan: scan);
    if (!mounted) return;
    if (line == null) {
      if (!scan) _guide.moveTo(y);
      return;
    }
    final pitch = line.pitch * height;
    if (_guidePitch == null || (pitch - _guidePitch!).abs() > 0.5) {
      setState(() => _guidePitch = pitch);
    }
    final top = line.top * height - 3;
    _guide.moveTo((top + _guideBandHeight / 2) / height);
  }

  void _moveGuideToTop() {
    final height = _bookViewSize?.height ?? 0;
    if (height <= 0) return;
    _guide.moveTo((_guideBandHeight / 2 + 20) / height);
    unawaited(_moveGuideToLine(0.2, 0.02, scan: true));
  }

  Future<void> _showGuideHintOnce() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || (prefs.getBool('epub_line_guide_hint_seen') ?? false)) {
      return;
    }
    await prefs.setBool('epub_line_guide_hint_seen', true);
    if (!mounted) return;
    setState(() => _guideHint = true);
    _guideHintTimer?.cancel();
    _guideHintTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _guideHint = false);
    });
  }

  void _setReadingTheme(EpubReadingTheme value) {
    if (_readingTheme == value) return;
    final appDark =
        Provider.of<ThemeProvider>(context, listen: false).isDarkMode;
    setState(() {
      _readingTheme = value;
      _isDarkMode = readingThemeIsDark(value, appDark);
    });
    if (_isEpubReady) {
      unawaited(_applyReaderTheme());
    }
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setString('epub_reading_theme', value.name));
  }

  void _setReadingFont(EpubReadingFont value) {
    if (_readingFont == value) return;
    setState(() => _readingFont = value);
    if (_isEpubReady) {
      unawaited(_applyReaderTheme());
      _keepPlace();
    }
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setString('epub_reading_font', value.name));
  }

  List<DeviceOrientation> _defaultReaderOrientations() => Platform.isIOS
      ? const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]
      : ResponsiveHelper.supportedOrientationsForDevice();

  void _setPortraitLock(bool value) {
    if (_portraitLock == value) return;
    setState(() => _portraitLock = value);
    // Beside a video it is saved for the full-screen reader only.
    if (!widget.embedded) {
      unawaited(SystemChrome.setPreferredOrientations(value
          ? const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]
          : _defaultReaderOrientations()));
    }
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setBool('epub_portrait_lock', value));
  }

  void _startReaderTimeout(String path) {
    _readerTimeout?.cancel();
    _readerTimeout = Timer(const Duration(seconds: 90), () async {
      if (!mounted || _isEpubReady) return;
      // A ZIP may have a valid header but an unreadable EPUB package.
      if (path == widget.versionedFile?.localPath) {
        _skipVersionedDownload = true;
      } else {
        try {
          await File(path).delete();
        } catch (_) {}
      }
      final id = widget.documentId;
      final userId = _readerUserId;
      if (id != null && userId != null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_positionKey);
        _resumeCfi = null;
      }
      if (mounted)
        setState(() {
          _error = _isSample
              ? 'This sample could not be opened. Tap Retry to download it again.'
              : 'This e-book could not be opened. Tap Retry to download it again.';
          _localPath = null;
        });
    });
  }

  void _showLocalEpub(String path) {
    if (!mounted) return;
    _chaptersReady = false;
    _pageDisplayed = false;
    _sectionPagesLeft = null;
    _helpersReady = false;
    setState(() {
      _viewerGeneration++;
      _localPath = path;
      _isLoading = false;
    });
    _startReaderTimeout(path);
  }

  void _markReaderReady() {
    if (!mounted ||
        _error != null ||
        _isEpubReady ||
        !_chaptersReady ||
        !_pageDisplayed) return;
    _readerTimeout?.cancel();
    setState(() {
      _isEpubReady = true;
      _hasSelection = false;
      _menu = null;
    });
    _wakePageButtons();
    if (!_readyReported) {
      _readyReported = true;
      widget.onReady?.call();
    }
    _applyBookLayoutFixes();
    unawaited(applyEpubLinkContrast(_epubController, _isDarkMode).catchError(
        (Object e) => debugPrint('[EPUB] link contrast unavailable: $e')));
    unawaited(_prepareReaderPage(_viewerGeneration));
  }

  /// Installs the reader helpers into the freshly loaded book page, then
  /// draws the saved annotations (loading them the first time).
  Future<void> _prepareReaderPage(int generation) async {
    try {
      await EpubReaderBridge.install(_epubController, dark: _isDarkMode,
          onTurnRequest: (forward) {
        if (mounted && generation == _viewerGeneration) {
          unawaited(_turnPage(forward: forward));
        }
      }, onPagesReady: (key, size, measured, counts) {
        // Kept per layout (text size and view size). The pane beside a video
        // gets a new size with every drag of the divider, so its counts are
        // not kept (they would pile up on the device).
        if (!_isSample &&
            !widget.embedded &&
            key != null &&
            ((size > 0 && measured) || counts != null)) {
          unawaited(SharedPreferences.getInstance().then((prefs) async {
            if (size > 0 && measured) {
              await prefs.setInt(_pageSizePrefKey(key), size);
            }
            if (counts != null) {
              await prefs.setString(_pageCountsPrefKey(key), counts);
            }
          }));
        }
        final cfi = _currentCfi;
        if (mounted && generation == _viewerGeneration && cfi != null) {
          unawaited(_refreshSectionPages(cfi));
          // The notes list shows these numbers.
          if (_notesOpen) unawaited(_locateNotes());
        }
      });

      // The book's location index may be ready already (it is built while
      // the first page shows): number the pages now, without waiting for a
      // page turn.
      final cfi = _currentCfi;
      if (mounted && generation == _viewerGeneration && cfi != null) {
        unawaited(_refreshSectionPages(cfi));
      }
    } catch (e) {
      debugPrint('[EPUB] reader helpers unavailable: $e');
    }
    if (!mounted || generation != _viewerGeneration) return;
    // Annotations already in memory (made before a reload, or loaded) first,
    // then the saved ones the first time.
    _drawn.clear();
    _helpersReady = true;
    _syncMarks();
    if (!_dataLoaded) await _loadData();
  }

  // ── EPUB loading ──────────────────────────────────────────────────

  Future<void> _loadEpub() async {
    File? partFile;
    try {
      final given = widget.filePath;
      if (given != null) {
        if (!await isEpubArchive(File(given))) {
          throw const FormatException('Not an EPUB archive');
        }
        _showLocalEpub(given);
        return;
      }
      final userId = await StorageService().getUserId();
      _readerUserId = userId;
      _attachStore(userId ?? 'guest');
      if (widget.documentId != null && userId != null) {
        final prefs = await SharedPreferences.getInstance();
        _resumeCfi = prefs.getString(_positionKey);
      }
      final id = widget.documentId;
      final isDocument = widget.source == 'document';
      final prefix = isDocument ? 'doc' : 'ebook';
      final versioned = widget.versionedFile;
      if (versioned != null && userId != versioned.userId) {
        throw StateError('The signed-in account changed.');
      }
      final savedPath = versioned?.localPath;
      if (!_skipVersionedDownload && savedPath != null && await isEpubArchive(File(savedPath))) {
        _showLocalEpub(savedPath);
        return;
      }
      if (versioned == null && id != null && userId != null) {
        final downloadedPath = await DownloadService().getDownloadedPath(
            epubDownloadFileName(userId, id, isDocument: isDocument));
        if (downloadedPath != null) {
          final file = File(downloadedPath);
          if (await isEpubArchive(file)) {
            _showLocalEpub(downloadedPath);
            return;
          }
          // An older download may contain a PDF or an interrupted response.
          await file.delete();
        }
      }

      // Revalidate access before using the temporary cache. A different user
      // on the same device must not open a previously viewed paid book.
      String? url;
      if (versioned != null) {
        url = versioned.url;
      } else if (id != null && isDocument) {
        final response =
            await ApiService().dio.get(ApiConstants.documentViewUrl(id));
        url = response.data['data']['url'] as String?;
      } else if (id != null) {
        final data = await EbookAccessService().getEbookViewUrl(id);
        url = data['url'] as String?;
      } else {
        url = widget.epubUrl;
      }
      if (!mounted) return;

      // Uploads use a new object path, so a replaced book cannot reuse its
      // previous temporary copy. Query parameters on signed URLs are ignored.
      final objectName = versioned?.cacheKey ??
          Uri.parse(url ?? '').pathSegments.lastOrNull?.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      if (objectName == null) throw StateError('No EPUB file URL');
      final dir = await getTemporaryDirectory();
      final filePath = versioned != null
          ? '${dir.path}/pgme_epub_$objectName.epub'
          : '${dir.path}/pgme_epub_${prefix}_${id ?? 'external'}_$objectName.epub';
      final file = File(filePath);
      if (await isEpubArchive(file)) {
        _showLocalEpub(filePath);
        return;
      }
      if (await file.exists()) await file.delete();
      if (url == null || url.isEmpty) throw const NoConnectionException();

      partFile =
          File('$filePath.part.${DateTime.now().microsecondsSinceEpoch}');
      _downloadCancelToken = CancelToken();
      await Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 5),
      )).download(url, partFile.path, cancelToken: _downloadCancelToken,
          onReceiveProgress: (received, total) {
        if (total > 0 && mounted) {
          setState(() => _downloadProgress = received / total);
        }
      });
      if (!await isEpubArchive(partFile)) {
        throw const FormatException(
            'The downloaded file is not an EPUB archive');
      }
      await partFile.rename(filePath);
      _showLocalEpub(filePath);
    } catch (e) {
      debugPrint('EPUB load error: $e');
      if (partFile != null && await partFile.exists()) await partFile.delete();
      if (mounted) {
        setState(() {
          // Offline, not bought, access ended, a broken file: said plainly.
          _error = epubLoadErrorMessage(e, sample: _isSample);
          _isLoading = false;
        });
      }
    }
  }

  // ── Load data from backend ────────────────────────────────────────

  /// The annotation store of this book, once the account is known. What was
  /// not saved the last time is there at once, before the server answers.
  void _attachStore(String userId) {
    if (_storeAttached || !mounted) return;
    _storeAttached = true;
    final store = _store = EpubAnnotationStore.acquire(
        documentId: widget.documentId, userId: userId, readerEdition: widget.versionedFile?.edition);
    store
      ..pageOf = ((cfi) async =>
          (await EpubReaderBridge.describe(_epubController, [cfi]))
              .firstOrNull
              ?.page)
      ..placeOf = _savePlace
      ..onSaveFailed = _onSaveFailed
      ..addListener(_onStoreChanged);
    unawaited(store.restoreUnsaved());
  }

  /// The layout page numbers are counted in, as saved with an annotation:
  /// printed and fixed-layout pages are the same in every layout.
  String? get _pageLayoutTag {
    final mode = _pageInfo?.mode;
    if (mode == null) return null;
    return mode == 'print' || mode == 'fixed' ? mode : '$mode:$_pageLayoutKey';
  }

  /// Chapter and page of [cfi], saved with an annotation or bookmark.
  Future<EpubSavePlace?> _savePlace(String cfi) async {
    final place =
        (await EpubReaderBridge.describe(_epubController, [cfi])).firstOrNull;
    if (place == null) return null;
    return EpubSavePlace(
      page: place.page,
      pageTotal: _pageInfo?.total,
      layout: _pageLayoutTag,
      chapterTitle: place.chapter.isEmpty ? null : place.chapter,
      chapterHref: place.href,
    );
  }

  void _onStoreChanged() {
    if (!mounted) return;
    setState(() {});
    _syncMarks();
    if (_notesOpen &&
        _store.items.any((a) => a.hasLocation && !_places.containsKey(a.cfi))) {
      unawaited(_locateNotes());
    }
  }

  void _onSaveFailed(EpubAnnotation a) {
    _showSnack('Not saved to your account yet. It is kept on this phone.',
        action: SnackBarAction(
            label: 'Retry',
            onPressed: () => unawaited(_store.retry(everything: true))));
  }

  Future<void> _loadData() async {
    if (_dataLoaded || widget.documentId == null) return;
    _dataLoaded = true;

    // A failure is shown in the notes panel and tried again by the store.
    unawaited(_store.load());

    try {
      final bookmarks = await _bookmarkService.getBookmarks(widget.documentId!);
      for (final b in bookmarks) {
        final id = b['bookmark_id'] as String?;
        final cfi = _bookmarkCfiOf(b);
        if (id == null || cfi == null) continue;
        _bookmarkCfis[id] = cfi;
        final created = DateTime.tryParse('${b['created_at'] ?? ''}');
        if (created != null) _bookmarkDates[id] = created.toLocal();
      }
      unawaited(_updateBookmarkState());
    } catch (_) {}
  }

  // ── Bookmarks ─────────────────────────────────────────────────────

  /// Finds the bookmarks on the visible page. A bookmark keeps the exact
  /// location where it was made; after a font or layout change that
  /// location is somewhere inside a page, so it is matched by range.
  Future<void> _updateBookmarkState() async {
    final cfi = _currentCfi;
    if (cfi == null || _bookmarkCfis.isEmpty) {
      if (_pageBookmarkIds.isNotEmpty && mounted) {
        setState(() => _pageBookmarkIds = const []);
      }
      return;
    }
    final entries = Map<String, String>.of(_bookmarkCfis);
    final onScreen = await EpubReaderBridge.onScreen(
        _epubController, entries.values.toList());
    if (!mounted || cfi != _currentCfi) return;
    final ids = [
      for (final e in entries.entries)
        if (onScreen.contains(e.value) || e.value == cfi) e.key
    ];
    if (ids.length != _pageBookmarkIds.length ||
        !ids.every(_pageBookmarkIds.contains)) {
      setState(() => _pageBookmarkIds = ids);
    }
  }

  /// Where a saved bookmark is: the server's `location`, else the note
  /// (where apps up to 2.0.8, and servers before 27 Nov 2026, keep it).
  static String? _bookmarkCfiOf(Map<String, dynamic> b) {
    for (final value in [b['location'], b['note']]) {
      if (value is String && value.startsWith('epubcfi(')) return value;
    }
    return null;
  }

  /// A stable number for a location: the backend keys a document's
  /// bookmarks by page number, and an EPUB has no fixed pages.
  static int _bookmarkKey(String cfi) {
    var hash = 0x811c9dc5;
    for (final unit in cfi.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return 1000000 + hash % 1000000000;
  }

  Future<void> _toggleBookmark() async {
    final cfi = _currentCfi;
    if (widget.documentId == null || cfi == null || _bookmarkBusy) return;
    _bookmarkBusy = true;
    unawaited(HapticFeedback.selectionClick());
    try {
      if (_pageBookmarkIds.isNotEmpty) {
        // Remove every bookmark on this page.
        final removed = {
          for (final id in _pageBookmarkIds)
            if (_bookmarkCfis[id] != null) id: _bookmarkCfis[id]!
        };
        setState(() {
          _bookmarkCfis.removeWhere((id, _) => removed.containsKey(id));
          _pageBookmarkIds = const [];
        });
        for (final entry in removed.entries) {
          try {
            await _bookmarkService.deleteBookmark(entry.key);
          } catch (_) {
            if (!mounted) return;
            setState(() => _bookmarkCfis[entry.key] = entry.value);
            _showSnack('Bookmark not removed. Check your connection.');
          }
        }
        await _updateBookmarkState();
        return;
      }
      // Optimistic: the ribbon shows at once, the save follows.
      const pending = '__pending__';
      setState(() {
        _bookmarkCfis[pending] = cfi;
        _pageBookmarkIds = const [pending];
      });
      try {
        // The real page only on a server that keys bookmarks by location
        // (older ones refuse a second bookmark on the same page number).
        final place = _store.serverSync != null ? await _savePlace(cfi) : null;
        final real = place != null && place.hasPage;
        final result = await _bookmarkService.addBookmark(
          documentId: widget.documentId!,
          pageNumber: real ? place.page! : _bookmarkKey(cfi),
          // Apps up to 2.0.8 read the location from the note.
          note: cfi,
          location: cfi,
          clientId: EpubAnnotation.newLocalId(),
          chapterTitle: place?.chapterTitle,
          chapterHref: place?.chapterHref,
          pageTotal: real ? place.pageTotal : null,
          pageLayout: real ? place.layout : null,
        );
        if (!mounted) return;
        final id = result['bookmark_id'] as String?;
        setState(() {
          _bookmarkCfis.remove(pending);
          if (id != null) {
            _bookmarkCfis[id] = cfi;
            _bookmarkDates[id] = DateTime.now();
          }
        });
      } catch (e) {
        if (!mounted) return;
        setState(() => _bookmarkCfis.remove(pending));
        final message = e.toString().replaceFirst('Exception: ', '').trim();
        if (message.toLowerCase().contains('already exists')) {
          // Saved earlier (another device): reload so it can be removed.
          await _reloadBookmarks();
        } else {
          _showSnack('Bookmark not saved. Check your connection.');
        }
      }
      await _updateBookmarkState();
    } finally {
      _bookmarkBusy = false;
    }
  }

  Future<void> _reloadBookmarks() async {
    if (widget.documentId == null) return;
    try {
      final bookmarks = await _bookmarkService.getBookmarks(widget.documentId!);
      if (!mounted) return;
      setState(() {
        _bookmarkCfis.clear();
        for (final b in bookmarks) {
          final id = b['bookmark_id'] as String?;
          final cfi = _bookmarkCfiOf(b);
          if (id == null || cfi == null) continue;
          _bookmarkCfis[id] = cfi;
          final created = DateTime.tryParse('${b['created_at'] ?? ''}');
          if (created != null) _bookmarkDates[id] = created.toLocal();
        }
      });
    } catch (_) {}
  }

  Future<void> _deleteBookmark(String id) async {
    final cfi = _bookmarkCfis[id];
    if (cfi == null) return;
    setState(() => _bookmarkCfis.remove(id));
    unawaited(_updateBookmarkState());
    try {
      await _bookmarkService.deleteBookmark(id);
    } catch (_) {
      if (!mounted) return;
      setState(() => _bookmarkCfis[id] = cfi);
      unawaited(_updateBookmarkState());
      _showSnack('Bookmark not removed. Check your connection.');
    }
  }

  // ── Highlights, underlines and notes ─────────────────────────────

  /// Makes the marks on the page match the annotations: draws new and
  /// changed ones, takes away removed ones.
  void _syncMarks() {
    if (!_helpersReady || !mounted) return;
    final live = {for (final a in _store.marks) a.key: a};
    for (final key in _drawn.keys.toList()) {
      if (live.containsKey(key)) continue;
      final old = _drawn.remove(key)!;
      unawaited(EpubReaderBridge.removeAnnotation(_epubController,
          cfi: old.cfi, type: old.type));
    }
    for (final a in live.values) {
      final look = '${a.color}|${a.hasNote}';
      if (_drawn[a.key]?.look == look) continue;
      _drawn[a.key] = (cfi: a.cfi, type: a.type, look: look);
      unawaited(EpubReaderBridge.addAnnotation(_epubController,
          cfi: a.cfi, type: a.type, color: a.color, hasNote: a.hasNote));
    }
  }

  void _showSnack(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    // Floats above the reader's bottom bar so it never covers Undo.
    // The bottom bar keeps its space while hidden (see build).
    final media = readerMediaWithoutKeyboard(MediaQuery.of(context));
    final barHeight = (ResponsiveHelper.isTablet(context) ? 84.0 : 66.0) +
        media.padding.bottom;
    messenger.showSnackBar(SnackBar(
      content: Text(message),
      action: action,
      behavior: SnackBarBehavior.floating,
      margin: EdgeInsets.fromLTRB(16, 0, 16, barHeight + 8),
      duration: Duration(seconds: action == null ? 2 : 4),
      // Flutter keeps a snack bar with an action (Undo) on screen until it
      // is tapped; the reader's fades away like the others.
      persist: false,
    ));
  }

  /// Highlight or underline the current selection (selection menu or the
  /// bottom bar). Text that is already highlighted is never covered twice:
  /// the new mark joins the ones it overlaps (or recolours the highlight it
  /// lies inside), as in Apple Books.
  ///
  /// Without a [color], text that is already highlighted keeps its colour.
  Future<EpubAnnotation?> _annotateSelection(
      {required String type, String? color}) async {
    if (_isSample) {
      _clearSelection();
      _showSnack(ReaderSample.annotationsMessage);
      return null;
    }
    final cfi = _selectedCfi;
    final text = _selectedText ?? '';
    if (cfi == null || cfi.isEmpty) {
      _showSnack('Select text first: touch and hold a word, then drag.');
      return null;
    }
    _clearSelection();
    unawaited(HapticFeedback.selectionClick());
    return _addMerged(cfi: cfi, type: type, color: color, text: text);
  }

  Future<EpubAnnotation> _addMerged({
    required String cfi,
    required String type,
    String? color,
    String text = '',
  }) async {
    final exact = _store[EpubAnnotation.keyFor(type, cfi)];
    if (exact != null) {
      if (color != null) _store.setColor(exact, color);
      return exact;
    }
    final overlap =
        await EpubReaderBridge.overlaps(_epubController, cfi: cfi, type: type);
    final covered = <EpubAnnotation>[
      for (final c in overlap?.cfis ?? const <String>[])
        if (_store[EpubAnnotation.keyFor(type, c)] != null)
          _store[EpubAnnotation.keyFor(type, c)]!
    ];
    if (overlap == null || covered.isEmpty) {
      return _addAnnotation(cfi: cfi, type: type, color: color, text: text);
    }
    // Inside one existing mark: change its colour, add nothing.
    if (covered.length == 1 && overlap.union == covered.first.cfi) {
      if (color != null) _store.setColor(covered.first, color);
      return covered.first;
    }
    // Every note is kept: joined on the merged mark, or, when they are too
    // long for one note, the later ones as page notes at the same place.
    final notes = [
      for (final a in covered)
        if (a.hasNote) a.note!.trim()
    ];
    final joined = joinEpubNotes(notes);
    final merged = _addAnnotation(
      cfi: overlap.union,
      type: type,
      color: color ?? covered.first.color,
      text: overlap.text.trim().isNotEmpty ? overlap.text : text,
      note: joined ?? notes.first,
      replaces: covered,
    );
    if (joined == null) {
      for (final a in covered) {
        if (a.hasNote && a.note!.trim() != notes.first) {
          _store.add(cfi: a.cfi, type: 'note', note: a.note);
        }
      }
    }
    return merged;
  }

  EpubAnnotation _addAnnotation({
    required String cfi,
    required String type,
    String? color,
    String text = '',
    String? note,
    List<EpubAnnotation> replaces = const [],
  }) {
    for (final a in replaces) {
      _undoStack.remove(a.key);
    }
    final a = _store.add(
        cfi: cfi,
        type: type,
        color: color,
        text: text,
        note: note,
        replaces: replaces);
    _undoStack
      ..remove(a.key)
      ..add(a.key);
    if (mounted) setState(() {});
    return a;
  }

  void _removeAnnotations(List<EpubAnnotation> list, {bool offerUndo = true}) {
    if (list.isEmpty) return;
    setState(() {
      for (final a in list) {
        _undoStack.remove(a.key);
      }
      _menu = null;
    });
    _store.remove(list);
    if (!offerUndo) return;
    final single = list.length == 1;
    final first = list.first;
    _offerUndo(
        single
            ? (first.isPageNote
                ? 'Note deleted'
                : first.isHighlight
                    ? 'Highlight removed'
                    : 'Underline removed')
            : 'Highlight and underline removed',
        list);
  }

  /// A snack bar that can bring back [removed] (with their notes).
  void _offerUndo(String message, List<EpubAnnotation> removed) {
    _showSnack(
      message,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () {
          for (final a in removed) {
            final back = _store.restore(a);
            _undoStack
              ..remove(back.key)
              ..add(back.key);
          }
          if (mounted) setState(() {});
        },
      ),
    );
  }

  void _clearSelection() {
    _staleSelectionTimer?.cancel();
    _selectedCfi = null;
    _selectedText = null;
    _hasSelection = false;
    if (mounted && _menu != null) setState(() => _menu = null);
    unawaited(EpubReaderBridge.resetSelection(_epubController));
  }

  /// The text is no longer selected. Touching the bottom bar also deselects
  /// it, a moment before the button acts on it, so it is forgotten shortly
  /// after: a Highlight pressed later must not mark text left behind on
  /// another page.
  void _forgetSelectionSoon() {
    _staleSelectionTimer?.cancel();
    _staleSelectionTimer = Timer(const Duration(milliseconds: 1500), () {
      if (_hasSelection) return;
      _selectedCfi = null;
      _selectedText = null;
    });
  }

  /// A tap normally clears the selection in the book itself; if the book
  /// does not report that, check it so the reader never stays blocked.
  void _verifySelectionSoon() {
    _selectionCheckTimer?.cancel();
    _selectionCheckTimer = Timer(const Duration(milliseconds: 450), () async {
      if (!mounted || !_hasSelection) return;
      final still = await EpubReaderBridge.hasSelection(_epubController);
      if (!mounted || still) return;
      _clearSelection();
    });
  }

  void _showAnnotationMenu(EpubTapTarget target) {
    final keys = [
      for (final hit in target.annotations)
        if (_store[EpubAnnotation.keyFor(hit.type, hit.cfi)] != null)
          EpubAnnotation.keyFor(hit.type, hit.cfi)
    ];
    final box = _bookKey.currentContext?.findRenderObject() as RenderBox?;
    final r = target.rect;
    if (keys.isEmpty || box == null || r == null) {
      _toggleChrome();
      return;
    }
    final size = box.size;
    setState(() => _menu = _ReaderMenu(
        Rect.fromLTWH(r.left * size.width, r.top * size.height,
            r.width * size.width, r.height * size.height),
        keys));
  }

  Widget _buildMenu(_ReaderMenu menu, Size area, bool isDark) {
    if (menu.forSelection) {
      return EpubAnnotationMenu(
        anchor: menu.rect,
        area: area,
        dark: isDark,
        accentColor: _readerAccent,
        onColor: (color) => _annotateSelection(type: 'highlight', color: color),
        onUnderline: () => _annotateSelection(type: 'underline'),
        onNote: () async {
          final a = await _annotateSelection(type: 'highlight');
          if (a != null && mounted) _editNote(a);
        },
      );
    }
    final items = [
      for (final key in menu.keys)
        if (_store[key] != null) _store[key]!
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    final highlight = items.where((a) => a.isHighlight).firstOrNull;
    final underline = items.where((a) => !a.isHighlight).firstOrNull;
    final primary = highlight ?? underline!;
    return EpubAnnotationMenu(
      anchor: menu.rect,
      area: area,
      dark: isDark,
      accentColor: _readerAccent,
      selectedColor: highlight?.color,
      underlined: underline != null,
      hasNote: (primary.note ?? '').isNotEmpty,
      onColor: (color) {
        setState(() => _menu = null);
        if (highlight != null) {
          _store.setColor(highlight, color);
        } else {
          _addAnnotation(
              cfi: primary.cfi,
              type: 'highlight',
              color: color,
              text: primary.text);
        }
      },
      onUnderline: () {
        setState(() => _menu = null);
        if (underline != null) {
          _removeAnnotations([underline]);
        } else {
          _addAnnotation(
              cfi: primary.cfi, type: 'underline', text: primary.text);
        }
      },
      onNote: () {
        setState(() => _menu = null);
        _editNote(primary);
      },
      removeLabel: items.length > 1
          ? 'Remove'
          : (primary.isHighlight ? 'Remove Highlight' : 'Remove Underline'),
      onRemove: () => _removeAnnotations(items),
    );
  }

  void _editNote(EpubAnnotation a) {
    final store = _store;
    final isDark = _readerIsDark;
    unawaited(showEpubNoteEditor(
      context,
      title: (a.note ?? '').isEmpty ? 'Add Note' : 'Edit Note',
      dark: isDark,
      accent: _readerAccent,
      quote: a.isPageNote ? '' : a.text,
      quoteFill: a.isHighlight && !a.isPageNote
          ? epubHighlightFill(a.color, dark: isDark)
          : null,
      initial: a.note ?? '',
      allowEmpty: true,
      draft: store.drafts[a.key]?.text,
      onDraft: (text) => store.setDraft(a.key, text, cfi: a.cfi),
      // Saved whatever happened meanwhile (the mark removed, the book
      // closed): the store brings a removed mark back rather than lose text.
      onSave: (text) {
        if (a.isPageNote && text.trim().isEmpty) {
          _undoStack.remove(a.key);
        }
        store.setNote(a, text);
      },
    ));
  }

  bool get _readerIsDark => readingThemeIsDark(_readingTheme,
      Provider.of<ThemeProvider>(context, listen: false).isDarkMode);

  /// Undoes the most recent highlight, underline or note (like the PDF
  /// reader's Undo). Text that goes with it can be brought back.
  void _undoLast() {
    while (_undoStack.isNotEmpty) {
      final a = _store[_undoStack.removeLast()];
      if (a == null) continue;
      _removeAnnotations([a], offerUndo: false);
      // A merged mark gives back the marks it joined.
      for (final old in a.replaced) {
        _store.restore(old);
      }
      final message = a.isPageNote
          ? 'Note undone'
          : a.isHighlight
              ? 'Highlight undone'
              : 'Underline undone';
      if (a.hasNote && a.replaced.isEmpty) {
        _offerUndo(a.isPageNote ? message : '$message, with its note', [a]);
      } else {
        _showSnack(message);
      }
      break;
    }
    if (mounted) setState(() {});
    _placesChanged.value++;
  }

  // ── Notes panel ───────────────────────────────────────────────────

  /// Notes & Highlights: everything marked in this book, by chapter or most
  /// recent first, with page numbers. Tap an item to go there.
  Future<void> _showNotesPanel() async {
    _clearSelection();
    if (_isSample) {
      _showSnack(ReaderSample.annotationsMessage);
      return;
    }
    // Not loaded (offline when the book was opened): try again now.
    if (!_store.loaded && !_store.loading) unawaited(_store.load());
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final isDark = _readerIsDark;
    final isTablet = ResponsiveHelper.isTablet(context);
    _notesOpen = true;
    unawaited(_locateNotes());
    try {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: EpubSheetColors.of(dark: isDark).background,
        isScrollControlled: true,
        useSafeArea: true,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
        builder: (sheetContext) => DraggableScrollableSheet(
          initialChildSize: 0.6,
          minChildSize: 0.35,
          maxChildSize: 0.92,
          expand: false,
          builder: (context, scrollController) => EpubNotesPanel(
            controller: scrollController,
            changes: Listenable.merge([_store, _placesChanged]),
            entries: _notesEntries,
            dark: isDark,
            accent: _readerAccent,
            isTablet: isTablet,
            initialSort: notesSortFromName(prefs.getString('epub_notes_sort')),
            onSortChanged: (sort) =>
                unawaited(prefs.setString('epub_notes_sort', sort.name)),
            undoCount: () => _undoStack.length,
            unsavedCount: () => _store.unsavedCount,
            loading: () => _store.loading,
            loadFailed: () => _store.loadError != null && !_store.loaded,
            onRetry: () => unawaited(_store.retry(everything: true)),
            onUndo: _undoLast,
            onAdd: _addPageNote,
            onOpen: (entry) {
              Navigator.pop(sheetContext);
              _displayCfi(entry.annotation.cfi, flash: true);
            },
            onEdit: (entry) => entry.draftKey != null
                ? _addPageNote(draftKey: entry.draftKey)
                : _editNote(entry.annotation),
            onDelete: _deleteFromPanel,
          ),
        ),
      );
    } finally {
      _notesOpen = false;
      _locateSerial++;
    }
  }

  List<EpubNotesEntry> _notesEntries() {
    final entries = [
      for (final a in _store.items)
        EpubNotesEntry(
          annotation: a,
          // Placed by the open book; until then, where it was saved (the
          // page only if it was counted in this same layout).
          chapter: _places[a.cfi]?.chapter.isNotEmpty == true
              ? _places[a.cfi]!.chapter
              : a.chapterTitle ?? '',
          page: _places[a.cfi]?.page ?? a.pageIn(_pageLayoutTag),
          draft: _store.drafts[a.key]?.text,
        ),
    ];
    // Text of a page note that was never saved (the app was closed while it
    // was being written).
    for (final d in _store.drafts.entries) {
      if (_store[d.key] != null) continue;
      final cfi = d.value.cfi ?? '';
      entries.add(EpubNotesEntry(
        annotation:
            EpubAnnotation(cfi: cfi, type: 'note', localId: 'draft-${d.key}'),
        chapter: _places[cfi]?.chapter ?? '',
        page: _places[cfi]?.page,
        draft: d.value.text,
        draftKey: d.key,
      ));
    }
    return entries;
  }

  /// Finds the chapter and page of everything in the notes list, then the
  /// exact pages, one chapter at a time.
  Future<void> _locateNotes() async {
    final serial = ++_locateSerial;
    bool stopped() => !mounted || !_notesOpen || serial != _locateSerial;
    final cfis = <String>{
      for (final a in _store.items)
        if (a.hasLocation) a.cfi,
      for (final d in _store.drafts.values)
        if ((d.cfi ?? '').startsWith('epubcfi(')) d.cfi!,
    }.toList();
    final found = await EpubReaderBridge.describe(_epubController, cfis);
    if (stopped()) return;
    _places = {for (final p in found) p.cfi: p};
    _placesChanged.value++;

    final view = _bookViewSize;
    if (_pageInfo?.mode != 'screen' || view == null || view.isEmpty) return;
    final byChapter = <int, List<String>>{};
    for (final p in found) {
      final chapter = epubSpineIndex(p.cfi);
      if (chapter != null) byChapter.putIfAbsent(chapter, () => []).add(p.cfi);
    }
    for (final group in byChapter.values) {
      final pages = await EpubReaderBridge.exactPages(_epubController, group,
          width: view.width, height: view.height, spread: _isSpread);
      if (stopped()) return;
      // Busy counting the book: asked again when that is done.
      if (pages == null) continue;
      var changed = false;
      final updated = Map<String, EpubPlace>.of(_places);
      pages.forEach((cfi, page) {
        final p = updated[cfi];
        if (p == null || p.page == page) return;
        updated[cfi] =
            EpubPlace(cfi: cfi, chapter: p.chapter, page: page, href: p.href);
        changed = true;
      });
      if (changed) {
        _places = updated;
        _placesChanged.value++;
      }
    }
  }

  Future<void> _deleteFromPanel(EpubNotesEntry entry) async {
    final a = entry.annotation;
    final draftKey = entry.draftKey;
    final hasText = draftKey != null || a.hasNote;
    if (hasText) {
      final ok = await _confirm(
        title: draftKey != null
            ? 'Delete this draft?'
            : a.isPageNote
                ? 'Delete this note?'
                : 'Delete highlight and note?',
        message: 'This cannot be undone.',
        action: 'Delete',
      );
      if (ok != true || !mounted) return;
    }
    if (draftKey != null) {
      _store.setDraft(draftKey, null);
      _placesChanged.value++;
    } else {
      _store.setDraft(a.key, null);
      _removeAnnotations([a], offerUndo: !hasText);
    }
  }

  Future<bool?> _confirm(
      {required String title,
      required String message,
      required String action}) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action,
                  style: const TextStyle(
                      color: AppColors.error, fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }

  /// A note for the current page (not attached to selected text). With a
  /// [draftKey], one that was being written and never saved.
  Future<void> _addPageNote({String? draftKey}) async {
    final store = _store;
    final key = draftKey ?? EpubAnnotationStore.newNoteKey;
    final draft = store.drafts[key];
    final cfi = draft?.cfi ?? _currentCfi;
    String? where;
    if (cfi != null && cfi.startsWith('epubcfi(')) {
      final place =
          (await EpubReaderBridge.describe(_epubController, [cfi])).firstOrNull;
      if (!mounted) return;
      where = [
        if (place?.page != null) 'Page ${place!.page}',
        if ((place?.chapter ?? '').isNotEmpty) place!.chapter,
      ].join(' · ');
    }
    unawaited(showEpubNoteEditor(
      context,
      title: 'New Note',
      dark: _readerIsDark,
      accent: _readerAccent,
      subtitle: (where ?? '').isEmpty ? null : where,
      draft: draft?.text,
      onDraft: (text) => store.setDraft(key, text, cfi: cfi),
      onSave: (note) {
        final a = store.add(cfi: cfi ?? '', type: 'note', note: note);
        _undoStack.add(a.key);
        if (mounted) setState(() {});
      },
    ));
  }

  // ── Build ─────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    final isDark = readingThemeIsDark(_readingTheme, themeProvider.isDarkMode);
    final isTablet = ResponsiveHelper.isTablet(context);
    final backgroundColor = isDark ? AppColors.darkBackground : Colors.white;
    final textColor = isDark ? AppColors.darkTextPrimary : Colors.black;
    final toolbarColor = isDark ? AppColors.darkCardBackground : Colors.white;
    final pageColor = epubPageColor(_readingTheme, themeProvider.isDarkMode);
    // The reader's layout must not change while a keyboard is up (note
    // editor, search, go to page). Flutter drops the bottom safe-area
    // padding while the keyboard shows, which made the bottom bar shorter
    // and the book view taller by that inset, then shorter again frame by
    // frame as the keyboard closed: the book re-laid out at every step and
    // ended on another page, with its page numbers rebuilt.
    final steadyMedia = readerMediaWithoutKeyboard(MediaQuery.of(context));

    return PopScope(
      // Back first dismisses the selection/annotation menu.
      canPop: _menu == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _menu != null) _clearSelection();
      },
      child: MediaQuery(
        data: steadyMedia,
        child: Scaffold(
          // A location/search keyboard must not resize epub.js mid-navigation.
          resizeToAvoidBottomInset: false,
          backgroundColor: backgroundColor,
          // Beside a video the video screen sets the status bar.
          appBar: widget.embedded
              ? null
              : AppBar(
              toolbarHeight: 0,
              backgroundColor: _chromeVisible ? toolbarColor : pageColor,
              elevation: 0,
              scrolledUnderElevation: 0,
              systemOverlayStyle: isDark
                  ? SystemUiOverlayStyle.light
                      .copyWith(statusBarColor: Colors.transparent)
                  : SystemUiOverlayStyle.dark
                      .copyWith(statusBarColor: Colors.transparent)),
          body: Column(children: [
            // The controls keep their space while hidden, so the book never
            // changes size when they are shown or hidden (see _chromeBand).
            _chromeBand(
                pageColor: pageColor,
                // Hidden (immersive, as in Apple Books): just the book title.
                immersive: _immersiveBar(
                    top: true,
                    text: _isSample ? 'Sample · ${widget.title}' : widget.title,
                    inset: 0,
                    isDark: isDark),
                chrome: Column(children: [
                  _buildToolbar(isDark, textColor, toolbarColor, isTablet),
                  // Chapter + progress indicator. Space is reserved even
                  // before the book is ready so the book view keeps one size
                  // from the start (a resize right after the first page is
                  // drawn could leave the book on a blank page).
                  Visibility(
                    visible: _isEpubReady,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      color: toolbarColor,
                      child: Row(children: [
                        Expanded(
                            child: Text(
                                !_isScrollMode && _sectionPagesLeft != null
                                    ? '${_sectionPagesLeft!} pages left in section'
                                    : _currentChapter.isNotEmpty
                                        ? _currentChapter
                                        : widget.title,
                                style: TextStyle(
                                    fontSize: 11,
                                    color: isDark
                                        ? AppColors.darkTextTertiary
                                        : Colors.grey[500]),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis)),
                        if (_store.unsavedCount > 0) ...[
                          _buildUnsavedChip(isDark),
                          const SizedBox(width: 6),
                        ],
                        // Tap the page number (or percentage) to jump.
                        GestureDetector(
                          onTap: _showGoToDialog,
                          behavior: HitTestBehavior.opaque,
                          child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                  color: _readerAccent.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(10)),
                              child: Text(_positionChipLabel,
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: _readerAccent))),
                        ),
                      ]),
                    ),
                  ),
                  Visibility(
                    visible: _isEpubReady,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: LinearProgressIndicator(
                        value: _readProgress,
                        backgroundColor: Colors.transparent,
                        color: _readerAccent,
                        minHeight: 2),
                  ),
                ])),
            // The reading area is the page colour from the first frame
            // (download, loading), so the page never shows another colour.
            Expanded(
                child: ColoredBox(
                    color: pageColor,
                    child: _error != null
                        ? _buildError(textColor, isTablet)
                        : _isLoading
                            ? _buildLoading(isTablet)
                            : _buildEpubViewer(isDark, pageColor))),
            _chromeBand(
                pageColor: pageColor,
                // Hidden: where you are in the chapter.
                immersive: _immersiveBar(
                    top: false,
                    text: !_isEpubReady ? '' : _immersivePositionText,
                    inset: steadyMedia.padding.bottom,
                    isDark: isDark),
                // Reserved (invisible, not tappable) until the book is ready.
                chrome: Column(mainAxisSize: MainAxisSize.min, children: [
                  _buildPageIndicator(isDark, pageColor),
                  Visibility(
                    visible: _isEpubReady,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: _buildBottomActionBar(isDark, isTablet),
                  ),
                ])),
          ]),
        ),
      ),
    );
  }

  /// Notes or highlights that are on this phone only: tap to save them now.
  Widget _buildUnsavedChip(bool isDark) {
    final count = _store.unsavedCount;
    final color = isDark ? AppColors.darkTextPrimary : AppColors.textPrimary;
    return Semantics(
      button: true,
      liveRegion: true,
      label: '$count not saved to your account. Try again',
      onTap: () => unawaited(_store.retry(everything: true)),
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: () => unawaited(_store.retry(everything: true)),
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(10)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.sync_problem_outlined, size: 12, color: color),
              const SizedBox(width: 4),
              Text('$count not saved',
                  style: TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w600, color: color)),
            ]),
          ),
        ),
      ),
    );
  }

  /// Shows or hides the reader controls. The book keeps its size either
  /// way (see build), so the text never moves.
  void _toggleChrome() {
    // The pane beside a video keeps its controls: its close button is there.
    if (widget.embedded) return;
    if (_chromeVisible) FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _chromeVisible = !_chromeVisible);
    // The page arrows come back with the controls, fully visible for a few
    // seconds (in full screen they are gone; see EpubPageArrow).
    if (_chromeVisible) _wakePageButtons();
  }

  /// A band of reader controls ([chrome]) that keeps its space while the
  /// controls are hidden: [immersive] (title or position) is shown in its
  /// place on the page colour. Changing the band's size would make the book
  /// re-lay out its pages, reflowing the text to another page (a visible
  /// jump at every tap on the page).
  Widget _chromeBand({
    required Widget chrome,
    required Widget immersive,
    required Color pageColor,
  }) {
    return Stack(children: [
      Visibility(
        visible: _chromeVisible,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: chrome,
      ),
      // Full screen: the title / position line in the band's place. A tap
      // on it brings the controls back too (it used to do nothing, so the
      // next tap went to the page).
      if (!_chromeVisible)
        Positioned.fill(
          child: Semantics(
            button: true,
            onTapHint: 'show the reader controls',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleChrome,
              child: ColoredBox(color: pageColor, child: immersive),
            ),
          ),
        ),
    ]);
  }

  /// Title / position line shown while the reader controls are hidden.
  Widget _immersiveBar({
    required bool top,
    required String text,
    required double inset,
    required bool isDark,
  }) {
    final label = Text(text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.2,
            color: isDark ? AppColors.darkTextTertiary : Colors.grey[500]));
    return SizedBox.expand(
      child: Padding(
        padding: EdgeInsets.only(
            top: top ? inset : 0, bottom: top ? 0 : inset, left: 48, right: 48),
        child: Center(child: label),
      ),
    );
  }

  // ── Page navigation + go-to-location ──────────────────────────────

  /// Navigation inside the book. The book refuses to move while text is
  /// selected, so the selection is cleared first. [flash] briefly marks the
  /// text at the target (search results).
  void _displayCfi(String cfi, {bool flash = false}) {
    if (cfi.isEmpty) return;
    _layoutAnchor = null;
    // A re-layout still settling must not bring the old place back.
    _reanchorTimer?.cancel();
    if (_hasSelection || _menu != null) _clearSelection();
    unawaited(
        EpubReaderBridge.goTo(_epubController, cfi, flash: flash).then((ok) {
      if (!ok && mounted) _epubController.display(cfi: cfi);
    }));
  }

  // ── Touches on the book ───────────────────────────────────────────
  //
  // Seen by a Listener over the web view (not the book page's own touch
  // events, which do not reliably arrive from inside its frame on iOS).
  // The web view still gets every touch for text selection and scrolling.

  static const _tapSlop = EpubTouchLimits.tapSlop;

  void _onPointerDown(PointerDownEvent e) {
    if (_pointer != null) {
      // A second finger: a pinch or two-finger gesture, never a tap.
      _pointerMulti = true;
      return;
    }
    _pointer = e.pointer;
    _pointerDown = e.localPosition;
    _pointerDownAt = DateTime.now();
    _pointerFirstMoveAt = null;
    _pointerMoved = false;
    _pointerMulti = false;
    _touchDownHadSelection = _hasSelection;
  }

  void _onPointerMove(PointerMoveEvent e) {
    final down = _pointerDown;
    if (e.pointer != _pointer || down == null) return;
    if (!_pointerMoved && (e.localPosition - down).distance > _tapSlop) {
      _pointerMoved = true;
      _pointerFirstMoveAt = DateTime.now();
    }
  }

  void _onPointerCancel(PointerCancelEvent e) {
    if (e.pointer == _pointer) _pointer = null;
  }

  void _onPointerUp(PointerUpEvent e) {
    if (e.pointer != _pointer) return;
    final down = _pointerDown;
    final at = _pointerDownAt;
    final firstMoveAt = _pointerFirstMoveAt;
    final multi = _pointerMulti;
    _pointer = null;
    final size = _bookViewSize;
    if (down == null ||
        at == null ||
        size == null ||
        size.isEmpty ||
        !_isEpubReady ||
        _imageFocused ||
        _turning) {
      return;
    }
    final hadSelection = _touchDownHadSelection || _hasSelection;
    final now = DateTime.now();
    final outcome = classifyEpubTouch(
      delta: e.localPosition - down,
      held: now.difference(at),
      firstMoveAfter: _pointerMoved
          ? (firstMoveAt ?? now).difference(at)
          : null,
      view: size,
      paginated: !_isScrollMode,
      multiTouch: multi,
      hadSelection: hadSelection,
    );
    switch (outcome) {
      case EpubTouchOutcome.tap:
        if (_menu != null && !_menu!.forSelection) {
          setState(() => _menu = null);
          return;
        }
        // The book clears its own selection on a tap.
        if (hadSelection) {
          _verifySelectionSoon();
          return;
        }
        final x = (e.localPosition.dx / size.width).clamp(0.0, 1.0);
        final y = (e.localPosition.dy / size.height).clamp(0.0, 1.0);
        // Whether the controls were up when the finger lifted: the page
        // lookup below is async, and a full-screen tap must stay one.
        unawaited(_handleTap(x, y, controlsVisible: _chromeVisible));
      case EpubTouchOutcome.turnForward:
        // The only swipe-to-turn on both platforms: the book page does not
        // turn on swipes itself (EpubViewer.pageHandlesSwipes is false).
        unawaited(_turnPage(forward: true));
      case EpubTouchOutcome.turnBack:
        unawaited(_turnPage(forward: false));
      case EpubTouchOutcome.none:
        break;
    }
  }

  /// Tap on the book: open an image, table or figure; the menu (or note)
  /// of a highlight; follow a link (the book does that); otherwise
  /// [epubTapAction] decides: in full screen the tap only brings the
  /// controls back; with the controls up the left/right edges turn the page
  /// and the rest hides them.
  Future<void> _handleTap(double x, double y, {required bool controlsVisible}) async {
    final generation = _viewerGeneration;
    final target = await EpubReaderBridge.tapAt(_epubController, x, y);
    if (!mounted ||
        generation != _viewerGeneration ||
        _imageFocused ||
        _hasSelection ||
        _turning) {
      return;
    }
    switch (target.kind) {
      case 'image':
        await _openImage(target);
        return;
      case 'table':
      case 'figure':
        await _openFocusMarkup(target);
        return;
      case 'annotation':
        if (target.noteTap) {
          final withNote = [
            for (final hit in target.annotations)
              if (_store[EpubAnnotation.keyFor(hit.type, hit.cfi)]?.hasNote ??
                  false)
                _store[EpubAnnotation.keyFor(hit.type, hit.cfi)]!
          ];
          if (withNote.isNotEmpty) {
            _editNote(withNote.first);
            return;
          }
        }
        _showAnnotationMenu(target);
        return;
      case 'link':
        return;
    }
    // Line guide on: a tap outside the reading window moves it to the
    // tapped line (Apple Books-style).
    final height = _bookViewSize?.height ?? 0;
    var guideMoves = false;
    if (_lineGuide && height > 0) {
      final band = EpubLineGuide.bandRect(
          _guide.value, _guideBandHeight, _bookViewSize!);
      guideMoves = !band.contains(Offset(band.center.dx, y * height));
    }
    final action = epubTapAction(
      x: x,
      paginated: !_isScrollMode,
      // The pane beside a video always has its controls.
      controlsVisible: controlsVisible || widget.embedded,
      guideMoves: guideMoves,
    );
    switch (action) {
      case EpubTapAction.moveGuide:
        if (_guideHint) setState(() => _guideHint = false);
        unawaited(_moveGuideToLine(x, y));
      case EpubTapAction.turnBack:
      case EpubTapAction.turnForward:
        // Controls up, paginated: the outer edges turn the page.
        if (_menu != null) setState(() => _menu = null);
        unawaited(_turnPage(forward: action == EpubTapAction.turnForward));
      case EpubTapAction.toggleControls:
        setState(() => _menu = null);
        _toggleChrome();
    }
  }

  /// A table or figure, enlarged on its own (pinch to zoom, scroll), as in
  /// Apple Books.
  Future<void> _openFocusMarkup(EpubTapTarget target) async {
    _imageFocused = true;
    try {
      final markup = await EpubReaderBridge.focusMarkup(_epubController);
      if (!mounted) return;
      if (markup == null) {
        _showSnack(target.kind == 'table'
            ? 'This table could not be opened.'
            : 'This figure could not be opened.');
        return;
      }
      final isDark = readingThemeIsDark(_readingTheme,
          Provider.of<ThemeProvider>(context, listen: false).isDarkMode);
      await showEpubMarkupFocus(
        context,
        markup: markup,
        origin: _globalRect(target.rect),
        dark: isDark,
        title: (target.label ?? '').trim().isNotEmpty
            ? target.label!.trim()
            : (target.kind == 'table' ? 'Table' : 'Figure'),
      );
    } finally {
      _imageFocused = false;
    }
  }

  /// Screen rectangle of a normalized rectangle in the book view.
  Rect _globalRect(Rect? r) {
    final screen = MediaQuery.sizeOf(context);
    final fallback = Rect.fromCenter(
        center: screen.center(Offset.zero), width: 48, height: 48);
    final box = _bookKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || r == null) return fallback;
    final size = box.size;
    final o = box.localToGlobal(Offset.zero);
    return Rect.fromLTWH(o.dx + r.left * size.width, o.dy + r.top * size.height,
        r.width * size.width, r.height * size.height);
  }

  Future<void> _openImage(EpubTapTarget target) async {
    final src = target.src;
    if (src == null) return;
    _imageFocused = true;
    try {
      final bytes = await EpubReaderBridge.imageBytes(_epubController, src);
      if (!mounted) return;
      if (bytes == null) {
        _showSnack('This image could not be opened.');
        return;
      }
      final origin = _globalRect(target.rect);
      // The image leaves the page while it is focused, as in Apple Books,
      // and returns to the same spot on the same page when closed.
      await EpubReaderBridge.setFocusedImageHidden(_epubController, true);
      if (!mounted) return;
      await showEpubImageFocus(context,
          bytes: bytes, origin: origin, label: target.label);
    } finally {
      _imageFocused = false;
      unawaited(EpubReaderBridge.setFocusedImageHidden(_epubController, false));
    }
  }

  /// Turns the page with the chosen effect (Slide, Curl or Fast Fade).
  ///
  /// The book is a web view that Flutter cannot move or bend, so a turn is
  /// drawn with stills of the page laid over it: for "next" the real page
  /// turns underneath and the still of the old page moves away; for
  /// "previous" a still of the previous page moves back in over a still of
  /// the current one. Every wait is bounded, and without a usable still the
  /// page simply turns, so a turn can never leave the reader stuck.
  Future<void> _turnPage({required bool forward}) async {
    if (!_isEpubReady || _isScrollMode || _imageFocused) return;
    if (_hasSelection || _menu != null) _clearSelection();
    if (_turning) {
      _queuedTurnForward = forward; // played once this turn finishes
      return;
    }
    if (forward ? _atEnd : _atStart) {
      unawaited(HapticFeedback.selectionClick());
      if (forward) widget.sample?.goPastEnd();
      return;
    }
    _selectedCfi = null;
    _selectedText = null;
    _turning = true;
    _layoutAnchor = null;
    final generation = _viewerGeneration;
    final startCfi = _currentCfi;
    // Curl turns one sheet; in a two-page spread both pages would bend as
    // one, so spreads slide instead.
    final style =
        _pageTurn == EpubPageTurn.curl && (_curlProgram == null || _isSpread)
            ? EpubPageTurn.slide
            : _pageTurn;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (!reduceMotion && _snapshotsUnavailable) _turnsWithoutStill++;
    final animate = !reduceMotion && !_snapshotsUnavailable;
    try {
      final current = animate ? await _snapshotBook() : null;
      if (!mounted || generation != _viewerGeneration) {
        current?.dispose();
        return;
      }
      if (current != null) {
        // Cover the book with the still before it changes underneath.
        setState(() => _turnCover = current);
        await _nextFrames();
        if (!mounted) return;
      }
      final relocated = _turnRelocated = Completer<String?>();
      await EpubReaderBridge.turn(_epubController, forward);
      final newCfi = await relocated.future
          .timeout(const Duration(milliseconds: 900), onTimeout: () => null);
      // A new page starts reading at the top.
      if (mounted && _lineGuide && newCfi != null && newCfi != startCfi) {
        _moveGuideToTop();
      }
      // First/last page or a failed turn: nothing to animate.
      if (current == null ||
          !mounted ||
          generation != _viewerGeneration ||
          newCfi == null ||
          newCfi == startCfi) {
        return;
      }
      _turnAnim.duration = switch (style) {
        EpubPageTurn.curl => const Duration(milliseconds: 460),
        EpubPageTurn.slide => const Duration(milliseconds: 280),
        EpubPageTurn.fastFade => const Duration(milliseconds: 170),
      };
      if (forward) {
        // Give the web view a moment to paint the new page underneath.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (!mounted) return;
        setState(() {
          _turnStyle = style;
          _turnAnim.value = 0;
          _turnImage = current;
          _turnCover = null;
        });
        await _turnAnim.forward(from: 0).orCancel;
      } else {
        final previous = await _snapshotBook();
        if (!mounted || previous == null) {
          previous?.dispose();
          return;
        }
        setState(() {
          _turnStyle = style;
          _turnAnim.value = 1;
          _turnImage = previous;
        });
        await _turnAnim.reverse(from: 1).orCancel;
      }
    } on TickerCanceled {
      // The reader closed during the turn.
    } catch (e) {
      debugPrint('[EPUB] page turn failed: $e');
    } finally {
      _turnRelocated = null;
      _turning = false;
      final stills = <ui.Image>{
        if (_turnCover != null) _turnCover!,
        if (_turnImage != null) _turnImage!,
      };
      _turnCover = null;
      _turnImage = null;
      if (mounted) {
        setState(() {});
        // Freed once a frame without them has been drawn.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          for (final image in stills) {
            image.dispose();
          }
        });
        final queued = _queuedTurnForward;
        _queuedTurnForward = null;
        if (queued != null) unawaited(_turnPage(forward: queued));
      } else {
        for (final image in stills) {
          image.dispose();
        }
      }
    }
  }

  Future<void> _nextFrames() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
  }

  /// A still of the book as it is on screen now, or null (bounded wait).
  Future<ui.Image?> _snapshotBook() async {
    final webView = _epubController.webViewController;
    if (webView == null || _snapshotsUnavailable) return null;
    // Android draws the web view in software and encodes the PNG on its UI
    // thread, which takes longer the more pixels there are. A still at 2x
    // is plenty for the fraction of a second a turn lasts, and on 2.6x to 4x
    // screens it has 1.7 to 4 times fewer pixels. iOS is unchanged.
    double? snapshotWidth;
    if (Platform.isAndroid) {
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
      final width = _bookViewSize?.width ?? 0;
      if (dpr > 2 && width > 0) snapshotWidth = width * 2 / dpr;
    }
    try {
      final bytes = await webView
          .takeScreenshot(
              // PNG keeps the web view's transparent margins transparent.
              screenshotConfiguration: ScreenshotConfiguration(
                  compressFormat: CompressFormat.PNG,
                  snapshotWidth: snapshotWidth))
          .timeout(const Duration(milliseconds: 700));
      if (bytes == null || bytes.isEmpty) {
        _stillFailed();
        return null;
      }
      final codec = await ui.instantiateImageCodec(bytes);
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      if (!_snapshotsVerified) {
        if (await _isBlankImage(image)) {
          image.dispose();
          _blankSnapshots++;
          return null;
        }
        _snapshotsVerified = true;
      }
      _snapshotFailures = 0;
      return image;
    } on TimeoutException {
      _stillFailed();
      debugPrint('[EPUB] page still timed out');
      return null;
    } catch (e) {
      _stillFailed();
      debugPrint('[EPUB] page still failed: $e');
      return null;
    }
  }

  void _stillFailed() {
    _snapshotFailures++;
    _turnsWithoutStill = 0;
  }

  /// True when the still has a single colour (a capture-protected device
  /// can return blank stills; animating those would hide the page).
  Future<bool> _isBlankImage(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return true;
    final px = data.buffer.asUint8List();
    final first = data.lengthInBytes >= 4 ? data.getUint32(0) : 0;
    for (var i = 0; i + 3 < px.length; i += 4 * 397) {
      if (data.getUint32(i) != first) return false;
    }
    return true;
  }

  /// "12 / 340" when the book has page numbers, otherwise "37%".
  String get _positionChipLabel {
    final pages = _pageInfo;
    if (pages != null && pages.current != null) {
      return '${pages.current} / ${pages.total}';
    }
    return '${(_readProgress * 100).toInt()}%';
  }

  /// Bottom line while the controls are hidden: page, then what is left of
  /// the chapter.
  String get _immersivePositionText {
    final pages = _pageInfo;
    final parts = <String>[
      pages?.label ?? '${(_readProgress * 100).toInt()}%',
      if (_chapterPagesLeftText != null) _chapterPagesLeftText!,
    ];
    return parts.join(' · ');
  }

  String? get _chapterPagesLeftText => _isScrollMode ||
          _sectionPagesLeft == null
      ? null
      : _sectionPagesLeft == 0
          ? 'Last page in chapter'
          : '${_sectionPagesLeft!} ${_sectionPagesLeft == 1 ? 'page' : 'pages'} left in chapter';

  /// The page number under the text ("37%" until the book has pages for this
  /// layout).
  Widget _buildPageIndicator(bool isDark, Color pageColor) {
    final label = !_isEpubReady
        ? ''
        : _pageInfo?.label ?? '${(_readProgress * 100).toInt()}%';
    return EpubPageIndicator(
      label: label,
      semanticsLabel: [
        _pageInfo?.label ??
            '${(_readProgress * 100).toInt()} percent of the book',
        if (_chapterPagesLeftText != null) _chapterPagesLeftText!,
      ].join(', '),
      textSize: _fontSize,
      color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
      background: pageColor,
      onTap: _isEpubReady ? _showGoToDialog : null,
    );
  }

  /// Go to a page (or, before the book's page numbers are ready, to a
  /// percentage of the book).
  Future<void> _showGoToDialog() async {
    if (!_isEpubReady) return;
    final isDark =
        Provider.of<ThemeProvider>(context, listen: false).isDarkMode;
    final pages = _pageInfo;
    final value = await showDialog<int>(
      context: context,
      builder: (_) => pages != null
          ? _GoToLocationDialog(
              title: 'Go to page',
              label: 'Page (1–${pages.total})',
              min: 1,
              max: pages.total,
              initial: pages.current ?? 1,
              isDark: isDark,
            )
          : _GoToLocationDialog(
              title: 'Go to location',
              label: 'Percentage of the book',
              suffix: '%',
              min: 0,
              max: 100,
              initial: (_readProgress * 100).round().clamp(0, 100),
              isDark: isDark,
            ),
    );
    if (value == null || !mounted) return;
    // Let the dialog and the keyboard finish closing first. Hiding the keyboard
    // resizes the web view, and epub.js responds to a resize by re-displaying
    // its previous location, which would undo a jump made at the same moment.
    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (!mounted) return;
    if (pages != null) {
      await _jumpToPage(value);
    } else {
      await _jumpToProgress((value / 100).clamp(0.0, 1.0));
    }
  }

  Future<void> _jumpToPage(int page) async {
    if (_hasSelection || _menu != null) _clearSelection();
    _layoutAnchor = null;
    final shown = await EpubReaderBridge.goToPage(_epubController, page);
    if (!mounted || shown) return;
    _showSnack('Page $page could not be found in this book.');
  }

  Future<void> _jumpToProgress(double progress) async {
    final serial = ++_jumpSerial;
    final generation = _viewerGeneration;
    final webView = _epubController.webViewController;
    if (webView == null) return;
    try {
      // flutter_epub_viewer's toProgress() passes -1 to rendition.display()
      // while epub.js is still generating its location index. That can leave
      // the reader blank. Wait for a real CFI, without changing the page.
      for (var attempt = 0; attempt < 40; attempt++) {
        if (!mounted ||
            generation != _viewerGeneration ||
            serial != _jumpSerial) return;
        final cfi = await webView.evaluateJavascript(source: '''
          (function () {
            if (typeof book === 'undefined' || !book.locations ||
                book.locations.total < 1) return null;
            var cfi = book.locations.cfiFromPercentage($progress);
            return typeof cfi === 'string' && cfi.indexOf('epubcfi(') === 0
              ? cfi : null;
          })();
        ''');
        if (cfi is String && cfi.startsWith('epubcfi(')) {
          if (mounted &&
              generation == _viewerGeneration &&
              serial == _jumpSerial) _epubController.display(cfi: cfi);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      if (mounted && serial == _jumpSerial) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Book navigation is still preparing. Try again.')));
      }
    } catch (e) {
      debugPrint('[EPUB] location jump unavailable: $e');
      if (mounted && serial == _jumpSerial) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Could not jump to that location. Try again.')));
      }
    }
  }

  Widget _buildToolbar(
      bool isDark, Color textColor, Color toolbarColor, bool isTablet) {
    // Beside a video the toolbar is compact, so the page keeps its room.
    final compact = widget.embedded;
    final button = compact ? (isTablet ? 38.0 : 32.0) : (isTablet ? 44.0 : 36.0);
    final glyph = compact ? (isTablet ? 19.0 : 17.0) : (isTablet ? 22.0 : 18.0);
    final leading = GestureDetector(
        // Same as Android's Back: the PopScope above closes the selection
        // menu first; opened with nothing under it (a link, a notification)
        // it goes Home instead of throwing.
        onTap: compact ? widget.onClose : () => AppBack.press(context),
        behavior: HitTestBehavior.opaque,
        child: Container(
            width: button,
            height: button,
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDark ? AppColors.darkSurface : const Color(0xFFF5F5F5)),
            child: Icon(compact ? Icons.close : AppBackButton.glyph,
                size: glyph, color: textColor)));
    return SafeArea(
      bottom: false,
      child: Container(
        padding: compact
            ? EdgeInsets.symmetric(
                horizontal: isTablet ? 10 : 8, vertical: isTablet ? 6 : 4)
            : EdgeInsets.symmetric(
                horizontal: isTablet ? 16 : 12, vertical: isTablet ? 12 : 8),
        decoration: BoxDecoration(
            color: toolbarColor,
            border: Border(
                bottom: BorderSide(
                    color: isDark
                        ? AppColors.darkDivider
                        : const Color(0xFFE0E0E0),
                    width: 0.5))),
        child: Column(children: [
          Row(children: [
            compact ? Tooltip(message: 'Close reader', child: leading) : leading,
            SizedBox(width: isTablet ? 12 : 8),
            Expanded(
                child: Text(widget.title,
                    style: TextStyle(
                        fontFamily: 'SF Pro Display',
                        fontWeight: FontWeight.w600,
                        fontSize: compact
                            ? (isTablet ? 15 : 13.5)
                            : (isTablet ? 18 : 15),
                        color: textColor),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis)),
            if (_isSample)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: SampleBadge(dark: isDark),
              ),
            // Bookmark
            if (widget.documentId != null)
              GestureDetector(
                  onTap: _toggleBookmark,
                  child: Container(
                      width: button,
                      height: button,
                      margin: EdgeInsets.only(right: isTablet ? 4 : 2),
                      decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _isCurrentLocationBookmarked
                              ? _readerAccent.withValues(alpha: 0.1)
                              : (isDark
                                  ? AppColors.darkSurface
                                  : const Color(0xFFF5F5F5))),
                      child: Icon(
                          _isCurrentLocationBookmarked
                              ? Icons.bookmark
                              : Icons.bookmark_border,
                          size: glyph,
                          color: _isCurrentLocationBookmarked
                              ? _readerAccent
                              : textColor))),
            // Scroll/page toggle
            GestureDetector(
                onTap: _toggleReadingMode,
                child: Container(
                    width: button,
                    height: button,
                    margin: EdgeInsets.only(right: isTablet ? 4 : 2),
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _isScrollMode
                            ? _readerAccent.withValues(alpha: 0.1)
                            : (isDark
                                ? AppColors.darkSurface
                                : const Color(0xFFF5F5F5))),
                    child: Icon(
                        _isScrollMode ? Icons.view_day : Icons.auto_stories,
                        size: glyph,
                        color: _isScrollMode ? _readerAccent : textColor))),
            // Dark mode
            GestureDetector(
                onTap: () => _setReadingTheme(_isDarkMode
                    ? EpubReadingTheme.light
                    : EpubReadingTheme.dark),
                child: Container(
                    width: button,
                    height: button,
                    margin: EdgeInsets.only(right: isTablet ? 4 : 2),
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _isDarkMode
                            ? _readerAccent.withValues(alpha: 0.1)
                            : (isDark
                                ? AppColors.darkSurface
                                : const Color(0xFFF5F5F5))),
                    child: Icon(
                        _isDarkMode ? Icons.light_mode : Icons.dark_mode,
                        size: glyph,
                        color: _isDarkMode ? _readerAccent : textColor))),
            // Search
            GestureDetector(
                onTap: widget.embedded
                    ? _openSearchBar
                    : () => setState(() => _isSearchOpen = !_isSearchOpen),
                child: Container(
                    width: button,
                    height: button,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _isSearchOpen
                            ? _readerAccent.withValues(alpha: 0.1)
                            : (isDark
                                ? AppColors.darkSurface
                                : const Color(0xFFF5F5F5))),
                    child: Icon(_isSearchOpen ? Icons.close : Icons.search,
                        size: glyph,
                        color: _isSearchOpen ? _readerAccent : textColor))),
          ]),
          if (_isSearchOpen) ...[
            SizedBox(height: isTablet ? 10 : 8),
            TextField(
                autofocus: true,
                style:
                    TextStyle(fontSize: isTablet ? 16 : 14, color: textColor),
                decoration: InputDecoration(
                    hintText: _pageInfo != null
                        ? 'Search the book or enter a page number'
                        : 'Search in book...',
                    hintStyle: TextStyle(
                        color:
                            isDark ? AppColors.darkTextSecondary : Colors.grey),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                        horizontal: isTablet ? 16 : 12,
                        vertical: isTablet ? 12 : 10),
                    filled: true,
                    fillColor: isDark
                        ? AppColors.darkSurface
                        : const Color(0xFFF5F5F5),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(isTablet ? 12 : 8),
                        borderSide: BorderSide.none)),
                textInputAction: TextInputAction.search,
                onSubmitted: _runSearch),
          ],
        ]),
      ),
    );
  }

  /// Searches the book for [value] (a number is also offered as a page to
  /// go to), shows the results and goes to the one picked.
  Future<void> _runSearch(String value) async {
    if (value.trim().isNotEmpty &&
        _isEpubReady &&
        !_isSearchBusy) {
      _isSearchBusy = true;
      try {
        // A number can be a page to go to (offered first, as
        // in Apple Books) as well as text to find.
        final asPage = int.tryParse(value.trim());
        final pages = _pageInfo;
        final page = asPage != null &&
                pages != null &&
                asPage >= 1 &&
                asPage <= pages.total
            ? asPage
            : null;
        final results =
            await searchEpubBook(_epubController, value);
        if (!mounted) return;
        final choice = await showEpubSearchResults(
            context, results,
            page: page, totalPages: pages?.total, query: value);
        if (!mounted || choice == null) return;
        FocusManager.instance.primaryFocus?.unfocus();
        if (choice.page != null) {
          // Let the keyboard close first (it resizes the book).
          await Future<void>.delayed(
              const Duration(milliseconds: 350));
          if (mounted) await _jumpToPage(choice.page!);
        } else if (choice.cfi != null) {
          await Future<void>.delayed(
              const Duration(milliseconds: 350));
          if (mounted) _displayCfi(choice.cfi!, flash: true);
        }
      } catch (e) {
        if (mounted) {
          showAppDialog(context,
              message:
                  'Search could not finish. Please try again.');
        }
      } finally {
        _isSearchBusy = false;
      }
    }
  }

  /// Beside a video: the search field opens above the keyboard (see
  /// showEpubSearchBar), so the pane keeps its size while typing.
  Future<void> _openSearchBar() async {
    final value = await showEpubSearchBar(context,
        dark: readingThemeIsDark(_readingTheme,
            Provider.of<ThemeProvider>(context, listen: false).isDarkMode),
        accent: _readerAccent,
        hint: _pageInfo != null
            ? 'Search the book or enter a page number'
            : 'Search in book...');
    if (!mounted || value == null) return;
    await _runSearch(value);
  }

  Widget _buildBottomActionBar(bool isDark, bool isTablet) {
    final barColor = isDark ? AppColors.darkCardBackground : Colors.white;
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: isTablet ? 24 : 16, vertical: isTablet ? 8 : 6),
      decoration: BoxDecoration(
          color: barColor,
          border: Border(
              top: BorderSide(
                  color:
                      isDark ? AppColors.darkDivider : const Color(0xFFE0E0E0),
                  width: 0.5))),
      child: SafeArea(
          top: false,
          // An equal share each, smaller only where they do not fit (narrow
          // phones), as in the PDF reader.
          child: Row(children: [
            for (final action in <Widget>[
              _bottomAction(
                  Icons.border_color,
                  'Highlight',
                  const Color(0xFFFFEB3B),
                  () => _annotateSelection(type: 'highlight'),
                  isDark,
                  isTablet),
              _bottomAction(
                  Icons.format_underlined,
                  'Underline',
                  isDark ? const Color(0xFF8ABFFF) : const Color(0xFF1565C0),
                  () => _annotateSelection(type: 'underline'),
                  isDark,
                  isTablet),
              _bottomAction(
                  Icons.sticky_note_2_outlined,
                  'Notes',
                  isDark ? const Color(0xFF81D894) : const Color(0xFF43A047),
                  _showNotesPanel,
                  isDark,
                  isTablet),
              // Undo — always visible, as in the PDF reader: red with a count
              // when something can be undone, muted otherwise.
              _bottomAction(
                  Icons.undo,
                  _undoStack.isEmpty ? 'Undo' : 'Undo (${_undoStack.length})',
                  _undoStack.isEmpty
                      ? (isDark ? AppColors.darkTextSecondary : Colors.grey)
                      : AppColors.error,
                  _undoStack.isEmpty ? () {} : _undoLast,
                  isDark,
                  isTablet),
              _bottomAction(Icons.text_fields, 'Text', _readerAccent,
                  _showAppearanceSettings, isDark, isTablet),
              _bottomAction(Icons.menu_book_outlined, 'Contents', _readerAccent,
                  _showNavigation, isDark, isTablet),
            ])
              Expanded(
                  child: Center(
                      child: FittedBox(fit: BoxFit.scaleDown, child: action))),
          ])),
    );
  }

  Widget _bottomAction(IconData icon, String label, Color color,
      VoidCallback onTap, bool isDark, bool isTablet) {
    return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: isTablet ? 12 : 8, vertical: isTablet ? 4 : 2),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                  width: isTablet ? 40 : 32,
                  height: isTablet ? 40 : 32,
                  decoration: BoxDecoration(
                      color: color.withValues(alpha: isDark ? 0.22 : 0.14),
                      shape: BoxShape.circle),
                  child: Icon(icon, size: isTablet ? 20 : 16, color: color)),
              SizedBox(height: isTablet ? 4 : 2),
              Text(label,
                  style: TextStyle(
                      fontSize: isTablet ? 11 : 9,
                      fontWeight: FontWeight.w500,
                      color: isDark
                          ? AppColors.darkTextSecondary
                          : Colors.grey[700])),
            ])));
  }

  /// Flip (paginated) <-> scroll. The book engine's in-place flow switch
  /// leaves it unable to turn pages afterwards (next/prev stay on the same
  /// page), so the book is reloaded cleanly in the new mode, opening at the
  /// current location, and the saved highlights/underlines are re-applied.
  void _toggleReadingMode() => _setReadingMode(!_isScrollMode);

  void _setReadingMode(bool scroll) {
    if (_isScrollMode == scroll || _turning) return;
    _reanchorTimer?.cancel();
    setState(() {
      _isScrollMode = scroll;
      _sectionPagesLeft = null;
      if (_localPath != null) {
        _resumeCfi = _currentCfi ?? _resumeCfi;
        _viewerGeneration++;
        _isEpubReady = false;
        _helpersReady = false;
        _chaptersReady = false;
        _pageDisplayed = false;
      }
    });
    if (_localPath != null) _startReaderTimeout(_localPath!);
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setBool('epub_scroll_mode', scroll));
  }

  Widget _buildEpubViewer(bool isDark, Color pageColor) {
    final epubSource = _localPath != null
        ? EpubSource.fromFile(File(_localPath!))
        : EpubSource.fromUrl(widget.epubUrl!);
    final generation = _viewerGeneration;

    return LayoutBuilder(builder: (context, constraints) {
      _onBookViewSize(constraints.biggest);
      return Stack(key: _bookKey, children: [
        Listener(
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerCancel,
          child: EpubViewer(
            key: ValueKey('epub-viewer-$_viewerGeneration'),
            epubSource: epubSource,
            epubController: _epubController,
            initialCfi: _resumeCfi,
            displaySettings: EpubDisplaySettings(
                fontSize: _fontSize,
                spread: _wantsSpread(constraints.biggest)
                    ? EpubSpread.auto
                    : EpubSpread.none,
                flow: _isScrollMode ? EpubFlow.scrolled : EpubFlow.paginated,
                // iOS: epub.js's snap paging never sees touches made inside the
                // book's iframe, so a drag free-scrolled the pages (half-turned or
                // blank pages) and a swipe could also trigger our own turn. Off on
                // iOS: pages turn only via next()/prev() (swipe + arrow buttons),
                // and _applyBookLayoutFixes stops drags from moving the pages.
                // Android scroll mode: no snap. The package turns snap into
                // disableVerticalScroll on the web view, so the book could not be
                // scrolled at all in scroll mode on Android.
                // Android paginated: snap only keeps the web view from
                // scrolling up and down; the page itself never turns on a
                // swipe (pageHandlesSwipes below).
                snap: !Platform.isIOS && !_isScrollMode,
                useSnapAnimationAndroid: false,
                theme: _currentReadingTheme(),
                allowScriptedContent: false),
            // Swipes are recognised by the reader (classifyEpubTouch) on both
            // platforms. Android's in-page swipe detector is switched off: it
            // silently dropped swipes whenever the page's selection flags were
            // set, and with it on one swipe could turn two pages.
            pageHandlesSwipes: false,
            // The reader shows its own selection menu (EpubAnnotationMenu).
            // flutter_inappwebview's native custom menu items are not used:
            // on iOS they are kept on the web view class by memory address
            // after the web view is gone, and a later web view at the same
            // address runs the freed action (the Underline crash).
            suppressNativeContextMenu: true,
            onChaptersLoaded: (chapters) {
              if (generation != _viewerGeneration) return;
              _chapters = chapters;
              _chaptersReady = true;
              _markReaderReady();
            },
            onEpubLoaded: () {
              if (generation != _viewerGeneration) return;
              _pageDisplayed = true;
              _markReaderReady();
            },
            // The book's own location index is ready: page numbers can be
            // counted now (they used to wait for the first page turn).
            onLocationLoaded: () {
              final cfi = _currentCfi;
              if (!mounted || generation != _viewerGeneration || cfi == null) {
                return;
              }
              unawaited(_refreshSectionPages(cfi));
            },
            onRelocated: (value) {
              if (generation != _viewerGeneration) return;
              final pendingTurn = _turnRelocated;
              if (pendingTurn != null && !pendingTurn.isCompleted) {
                pendingTurn.complete(value.startCfi);
              }
              if (mounted) {
                // Not the re-layout after a resize: the reader moved.
                if (!(_reanchorTimer?.isActive ?? false) &&
                    DateTime.now().difference(_lastResizeAt) >
                        const Duration(milliseconds: 1200)) {
                  _layoutAnchor = null;
                }
                _currentCfi = value.startCfi;
                unawaited(_refreshSectionPages(value.startCfi));
                if (widget.documentId != null &&
                    _readerUserId != null &&
                    value.startCfi.isNotEmpty) {
                  unawaited(SharedPreferences.getInstance().then((prefs) =>
                      prefs.setString(
                          _positionKey,
                          value.startCfi)));
                }
                setState(() {
                  final reported = value.progress.isFinite
                      ? value.progress.clamp(0.0, 1.0)
                      : 0.0;
                  // epub.js can relocate to a saved CFI before its location
                  // index is generated. Keep the prior progress until the
                  // measured value arrives from _refreshSectionPages.
                  if (reported > 0 || _readProgress == 0) {
                    _readProgress = reported;
                  }
                  _menu = null;
                });
                unawaited(_updateBookmarkState());
              }
            },
            onTextSelected: (sel) {
              if (generation != _viewerGeneration) return;
              _staleSelectionTimer?.cancel();
              _selectedCfi = sel.selectionCfi;
              _selectedText = sel.selectedText;
              _hasSelection = true;
            },
            onSelection: (text, cfi, rect, viewRect) {
              if (!mounted || generation != _viewerGeneration) return;
              if (cfi.isEmpty || _imageFocused) return;
              // The menu acts on the selection it is shown for.
              _staleSelectionTimer?.cancel();
              _selectedCfi = cfi;
              _selectedText = text;
              _hasSelection = true;
              setState(() => _menu = _ReaderMenu(rect, const []));
            },
            onSelectionChanging: () {
              if (mounted && (_menu?.forSelection ?? false)) {
                setState(() => _menu = null);
              }
            },
            onDeselection: () {
              if (generation != _viewerGeneration) return;
              _hasSelection = false;
              _forgetSelectionSoon();
              if (mounted && (_menu?.forSelection ?? false)) {
                setState(() => _menu = null);
              }
            },
          ),
        ),
        // Page turn in progress: stills of the page over the book (see
        // _turnPage). Touches on the book wait until the turn is done.
        if (_turnCover != null || _turnImage != null)
          Positioned.fill(
            child: AbsorbPointer(
              child: Stack(fit: StackFit.expand, children: [
                // The stills have transparent margins (the web view is
                // transparent there), so they sit on the page colour.
                if (_turnCover != null)
                  ColoredBox(
                      color: pageColor,
                      child: RawImage(image: _turnCover, fit: BoxFit.fill)),
                if (_turnImage != null)
                  _buildTurningPage(_turnImage!, pageColor),
              ]),
            ),
          ),
        // Paginated mode, Android and iOS: visible previous/next buttons, so
        // turning pages never depends on a gesture being recognised. They go
        // through _turnPage like swipes and edge taps (one turn per tap: the
        // button takes the touch, so the book under it never sees an edge
        // tap). They fade after a few seconds and stay tappable while the
        // controls are up; in full screen they are gone, so a tap there
        // brings the controls back (EpubPageArrow).
        if (!_isScrollMode && _isEpubReady) ...[
          Positioned(
            left: 4,
            top: 0,
            bottom: 0,
            child: Center(
                child: EpubPageArrow(
                    forward: false,
                    shown: _chromeVisible,
                    dim: _pageButtonsDim,
                    isDark: isDark,
                    onTap: (at) => _onPageTurnButton(false, at))),
          ),
          Positioned(
            right: 4,
            top: 0,
            bottom: 0,
            child: Center(
                child: EpubPageArrow(
                    forward: true,
                    shown: _chromeVisible,
                    dim: _pageButtonsDim,
                    isDark: isDark,
                    onTap: (at) => _onPageTurnButton(true, at))),
          ),
        ],
        if (_isEpubReady && _pageBrightness < 1)
          Positioned.fill(
              child: IgnorePointer(
                  child: ColoredBox(
                      color: Colors.black
                          .withValues(alpha: 1 - _pageBrightness)))),
        if (_isEpubReady && _lineGuide)
          Positioned.fill(
              child: EpubLineGuide(
                  controller: _guide,
                  dimming: _guideDimming,
                  accentColor: _readerAccent,
                  bandHeight: _guideBandHeight,
                  stepHeight:
                      _guidePitch == null ? null : _guideLines * _guidePitch!,
                  dark: isDark,
                  showHint: _guideHint)),
        // Bookmarked page: a ribbon at the top corner, as in Apple Books.
        if (_isEpubReady && !_isScrollMode)
          Positioned(
            top: 0,
            right: 18,
            child: IgnorePointer(
              child: AnimatedSlide(
                offset: _isCurrentLocationBookmarked
                    ? Offset.zero
                    : const Offset(0, -1),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: AnimatedOpacity(
                  opacity: _isCurrentLocationBookmarked ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: CustomPaint(
                    size: const Size(16, 26),
                    painter: _BookmarkRibbonPainter(isDark
                        ? const Color(0xFFFF6961)
                        : const Color(0xFFE5484D)),
                  ),
                ),
              ),
            ),
          ),
        if (_isEpubReady && _menu != null)
          _buildMenu(_menu!, constraints.biggest, isDark),
        if (!_isEpubReady)
          Container(
              color: pageColor,
              child: Center(
                  child: CircularProgressIndicator(color: _readerAccent))),
      ]);
    });
  }

  /// The page that moves during a turn. [_turnAnim] runs 0→1 for "next"
  /// (the old page leaves) and 1→0 for "previous" (the previous page comes
  /// back), so one drawing serves both directions.
  Widget _buildTurningPage(ui.Image image, Color pageColor) {
    final still = ColoredBox(
        color: pageColor, child: RawImage(image: image, fit: BoxFit.fill));
    switch (_turnStyle) {
      case EpubPageTurn.curl:
        // The back of the sheet is the same paper as the page (warm paper
        // on Warm), as in Apple Books.
        return PageCurl(
            program: _curlProgram!,
            image: image,
            progress: _turnCurve,
            paperColor: pageColor,
            backgroundColor: pageColor);
      case EpubPageTurn.fastFade:
        return AnimatedBuilder(
          animation: _turnAnim,
          builder: (context, child) =>
              Opacity(opacity: 1 - _turnAnim.value, child: child),
          child: still,
        );
      case EpubPageTurn.slide:
        return LayoutBuilder(
          builder: (context, constraints) => AnimatedBuilder(
            animation: _turnCurve,
            builder: (context, child) => Transform.translate(
              offset: Offset(-constraints.maxWidth * _turnCurve.value, 0),
              child: child,
            ),
            child: DecoratedBox(
              decoration: const BoxDecoration(boxShadow: [
                BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 18,
                    offset: Offset(6, 0)),
              ]),
              child: still,
            ),
          ),
        );
    }
  }

  /// Called on every layout of the book view. When its size changes after
  /// the book is shown (header hidden/shown, rotation), the book engine
  /// re-lays out its pages and can end up between pages (a blank page). Once
  /// the size has settled, re-display the current location to re-align.
  void _onBookViewSize(Size size) {
    final previous = _bookViewSize;
    _bookViewSize = size;
    if (previous == null || previous == size || !_isEpubReady) return;
    if (_wantsSpread(previous) != _wantsSpread(size)) {
      final spread = _wantsSpread(size);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_applySpread(spread));
      });
    }
    // A menu anchored to the old layout would point at the wrong text.
    if (_menu != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _menu != null) _clearSelection();
      });
    }
    _keepPlace();
  }

  /// The text is being laid out anew (view size, text size, font, spacing):
  /// once it has settled, show the place the reader was at again. That also
  /// brings the page number up to date.
  void _keepPlace() {
    _layoutAnchor ??= _currentCfi;
    _lastResizeAt = DateTime.now();
    _reanchorTimer?.cancel();
    _reanchorTimer = Timer(const Duration(milliseconds: 400), () {
      final cfi = _layoutAnchor ?? _currentCfi;
      if (!mounted || cfi == null || cfi.isEmpty || _turning) return;
      _epubController.display(cfi: cfi);
    });
  }

  /// Layout fixes for the reader page, applied each time a book loads.
  ///
  /// All platforms: the reader page sets the book's height to the web view's
  /// height as a bare number, which the browser ignores — except when that
  /// height is 0, i.e. when the book loads before the web view has been laid
  /// out. The book then gets a height of 0 and is centred in the page's
  /// 800pt-tall body, so every page shows 400pt too low (far down the screen,
  /// or blank on smaller phones). Clearing that inline height restores the
  /// page's own 100% height.
  ///
  /// iOS: snap is off here, which also leaves the web view free to scroll up
  /// and down; the body's 800pt minimum height (taller than most phone
  /// screens) is dropped so the page fits the view and cannot be dragged.
  /// In flip (paginated) mode finger drags must not scroll the page strip,
  /// so it never rests between two pages; next()/prev() still turn pages.
  ///
  /// Android, paginated mode only: the same fixes. The page's own swipe
  /// detector used to cancel every finger move; it is off now (the reader
  /// recognises swipes), so the 800pt body must not leave anything to drag.
  /// Android scroll mode is left as it was.
  Future<void> _applyBookLayoutFixes() async {
    final isIOS = Platform.isIOS;
    final fixPage = isIOS || !_isScrollMode;
    final bodyRule = isIOS
        ? 'body{min-height:0 !important;}'
        : 'html.pgme-paginated body{min-height:0 !important;}';
    try {
      final result = await _epubController.webViewController
          ?.evaluateJavascript(source: '''
        (function () {
          var viewer = document.getElementById('viewer');
          var stuckHeight = viewer ? viewer.style.height : '';
          if (viewer) viewer.style.height = '';
          if ($fixPage) {
            if (!document.getElementById('pgme-reader-fixes')) {
              var st = document.createElement('style');
              st.id = 'pgme-reader-fixes';
              st.textContent = '$bodyRule' +
                'html.pgme-paginated .epub-container' +
                '{overflow:hidden !important;-webkit-overflow-scrolling:auto !important;}';
              document.head.appendChild(st);
            }
            document.documentElement.classList.toggle('pgme-paginated', ${!_isScrollMode});
          }
          return stuckHeight;
        })();
      ''');
      if (result is String && result.isNotEmpty) {
        debugPrint('[EPUB] book height was stuck at "$result"; reset');
      }
    } catch (e) {
      debugPrint('[EPUB] layout fixes not applied: $e');
    }
  }

  /// A page-turn button was tapped at [at] (global position). Note dots
  /// sit in the right margin, where the button is: a tap right on a dot
  /// opens that note; any other tap turns the page.
  void _wakePageButtons() {
    _pageButtonsTimer?.cancel();
    if (_pageButtonsDim && mounted) setState(() => _pageButtonsDim = false);
    _pageButtonsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _pageButtonsDim = true);
    });
  }

  Future<void> _onPageTurnButton(bool forward, Offset? at) async {
    _wakePageButtons();
    final box = _bookKey.currentContext?.findRenderObject() as RenderBox?;
    final size = _bookViewSize;
    final hasNotes = _store.marks.any((a) => a.hasNote);
    if (at != null &&
        hasNotes &&
        box != null &&
        box.attached &&
        size != null &&
        !size.isEmpty &&
        !_turning &&
        !_hasSelection) {
      final local = box.globalToLocal(at);
      final target = await EpubReaderBridge.tapAt(
          _epubController,
          (local.dx / size.width).clamp(0.0, 1.0),
          (local.dy / size.height).clamp(0.0, 1.0));
      if (!mounted) return;
      if (target.kind == 'annotation' && target.noteTap) {
        final withNote = [
          for (final hit in target.annotations)
            if (_store[EpubAnnotation.keyFor(hit.type, hit.cfi)]?.hasNote ??
                false)
              _store[EpubAnnotation.keyFor(hit.type, hit.cfi)]!
        ];
        if (withNote.isNotEmpty) {
          _editNote(withNote.first);
          return;
        }
      }
    }
    unawaited(_turnPage(forward: forward));
  }

  Widget _buildLoading(bool isTablet) {
    return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
      CircularProgressIndicator(
          value: _downloadProgress > 0 ? _downloadProgress : null),
      if (_downloadProgress > 0) ...[
        SizedBox(height: isTablet ? 21 : 16),
        Text('${(_downloadProgress * 100).toInt()}%',
            style: TextStyle(fontSize: isTablet ? 17 : 14, color: Colors.grey)),
      ],
    ]));
  }

  Widget _buildError(Color textColor, bool isTablet) {
    // Scrolls rather than overflows in a short pane beside a video.
    return Center(
        child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.error_outline,
          size: widget.embedded ? 40 : (isTablet ? 64 : 48),
          color: Colors.grey),
      SizedBox(height: isTablet ? 21 : 16),
      Text(_error!,
          textAlign: TextAlign.center,
          style: TextStyle(
              fontSize: widget.embedded ? 15 : (isTablet ? 20 : 16),
              color: textColor)),
      SizedBox(height: isTablet ? 21 : 16),
      ElevatedButton(
          onPressed: () {
            if (_isSample && widget.sample!.onRetry != null) {
              widget.sample!.onRetry!();
              return;
            }
            if (widget.versionedFile?.localPath == null && widget.onReloadFile != null) {
              widget.onReloadFile!();
              return;
            }
            setState(() {
              _error = null;
              _isLoading = true;
              _downloadProgress = 0;
              _isEpubReady = false;
              _helpersReady = false;
              // The notes stay in the store (unsaved ones too) and are
              // loaded again with the book.
              _dataLoaded = false;
              _bookmarkCfis.clear();
              _menu = null;
            });
            _loadEpub();
          },
          child: const Text('Retry')),
    ])));
  }
}

/// "Go to location" dialog: jumps to a percentage of the book. Owns its text
/// controller and focus node so they are disposed with the dialog, and takes
/// focus after the first frame (same pattern as the PDF viewer's go-to-page
/// dialog; TextField's built-in autofocus races with disposal).
/// The bookmark ribbon drawn at the top corner of a bookmarked page.
class _BookmarkRibbonPainter extends CustomPainter {
  const _BookmarkRibbonPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final notch = size.height * 0.24;
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(size.width / 2, size.height - notch)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawShadow(path, Colors.black, 2, false);
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _BookmarkRibbonPainter old) =>
      old.color != color;
}

class _GoToLocationDialog extends StatefulWidget {
  const _GoToLocationDialog({
    required this.title,
    required this.label,
    required this.min,
    required this.max,
    required this.initial,
    required this.isDark,
    this.suffix,
  });

  final String title;
  final String label;
  final String? suffix;
  final int min;
  final int max;
  final int initial;
  final bool isDark;

  @override
  State<_GoToLocationDialog> createState() => _GoToLocationDialogState();
}

class _GoToLocationDialogState extends State<_GoToLocationDialog> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial.toString());
    _focusNode = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      _controller.selection =
          TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final v = int.tryParse(_controller.text.trim());
    if (v == null || v < widget.min || v > widget.max) {
      setState(
          () => _error = 'Enter a number from ${widget.min} to ${widget.max}');
      return;
    }
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor:
          widget.isDark ? AppColors.darkCardBackground : Colors.white,
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        focusNode: _focusNode,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.go,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: widget.label,
          suffixText: widget.suffix,
          errorText: _error,
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel')),
        TextButton(onPressed: _submit, child: const Text('Go')),
      ],
    );
  }
}
