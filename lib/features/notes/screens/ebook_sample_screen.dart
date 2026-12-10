import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/ebook_access_service.dart'
    show NoConnectionException;
import 'package:pgme/core/services/ebook_sample_service.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/pdf_engine_policy.dart';
import 'package:pgme/core/utils/reader_sample.dart';
import 'package:pgme/core/widgets/sample_widgets.dart';
import 'package:pgme/features/notes/screens/epub_viewer_screen.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/widgets/app_back_button.dart';

/// A free e-book sample in the app's own readers.
///
/// The file is temporary and goes when the screen closes. Nothing is saved
/// for the book: no place, bookmarks, highlights or notes. After the last
/// page it offers the book; "buy" is only reported back ([buyResult]) to the
/// screen that opened it, which runs its normal purchase path.
class EbookSampleScreen extends StatefulWidget {
  const EbookSampleScreen({
    super.key,
    required this.bookId,
    this.title = 'Sample',
    this.free = false,
    this.service,
    this.readerBuilder,
  });

  final String bookId;
  final String title;

  /// A free e-book: the last page offers "Get it free" (29 Nov 2026).
  final bool free;

  /// For tests.
  final EbookSampleService? service;

  /// For tests: builds the reader for [file] of [format].
  final Widget Function(File file, String format, ReaderSample sample)?
      readerBuilder;

  static const buyResult = 'buy';

  @override
  State<EbookSampleScreen> createState() => _EbookSampleScreenState();
}

class _EbookSampleScreenState extends State<EbookSampleScreen> {
  late final EbookSampleService _service =
      widget.service ?? EbookSampleService();
  ReaderSample? _sample;
  CancelToken? _cancel;
  File? _file;
  String? _format;
  String? _title;
  String? _error;
  bool _offline = false;
  double _progress = 0;
  int _attempt = 0;

  String get _shownTitle => _title ?? widget.title;

  @override
  void initState() {
    super.initState();
    unawaited(EbookSampleService.sweep());
    unawaited(_open());
  }

  @override
  void dispose() {
    _attempt++;
    _cancel?.cancel();
    _sample?.dispose();
    unawaited(EbookSampleService.deleteQuietly(_file));
    super.dispose();
  }

  Future<void> _open() async {
    final attempt = ++_attempt;
    bool stale() => !mounted || attempt != _attempt;
    final oldFile = _file;
    final oldSample = _sample;
    setState(() {
      _file = null;
      _sample = null;
      _error = null;
      _progress = 0;
    });
    oldSample?.dispose();
    unawaited(EbookSampleService.deleteQuietly(oldFile));
    File? file;
    try {
      // A link that has run out is asked for again, once.
      for (var tries = 0; file == null; tries++) {
        final sample = await _service.fetch(widget.bookId);
        if (stale()) return;
        if (sample.title != null) _title = sample.title;
        if (sample.isExpired(DateTime.now()) && tries == 0) continue;
        try {
          file = await _service.download(
            sample,
            bookId: widget.bookId,
            cancelToken: _cancel = CancelToken(),
            onProgress: (value) {
              if (!stale()) setState(() => _progress = value);
            },
          );
        } on SampleLinkExpired {
          if (tries > 0) {
            throw const SampleException(
                "Couldn't open this sample. Please try again.");
          }
        }
        if (stale()) {
          unawaited(EbookSampleService.deleteQuietly(file));
          return;
        }
      }
      final format = await EbookSampleService.formatOf(file);
      if (stale() || format == null) {
        unawaited(EbookSampleService.deleteQuietly(file));
        if (stale()) return;
        throw const SampleException('This sample could not be opened.');
      }
      setState(() {
        _file = file;
        _format = format;
        _sample = ReaderSample(
            bookId: widget.bookId, onRetry: () => unawaited(_open()));
      });
    } catch (e) {
      if (stale() || (e is DioException && CancelToken.isCancel(e))) return;
      setState(() {
        _offline = e is NoConnectionException;
        _error = e is NoConnectionException
            ? 'You are offline. Connect to the internet to read this sample.'
            : e is SampleException
                ? e.message
                : "Couldn't open this sample. Please try again.";
      });
    }
  }

  void _close([String? result]) {
    final router = GoRouter.maybeOf(context);
    if (router != null && router.canPop()) {
      router.pop(result);
    } else {
      Navigator.of(context).maybePop(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Provider.of<ThemeProvider>(context).isDarkMode;
    final sample = _sample;
    final file = _file;
    if (sample == null || file == null) return _buildWaiting(dark);
    return ListenableBuilder(
      listenable: sample,
      builder: (context, reader) {
        final media = MediaQuery.of(context);
        return PopScope(
          // Back from the last screen returns to the sample. (The PDF reader
          // does the same in its own back handling.)
          canPop: _format == 'pdf' || !sample.ended,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _format != 'pdf') sample.backToSample();
          },
          child: Stack(fit: StackFit.expand, children: [
            // Not read out while it is covered.
            ExcludeSemantics(excluding: sample.ended, child: reader),
            if (sample.atEnd && !sample.ended)
              Positioned(
                left: 24,
                right: 24,
                // Above the reader's bottom bar and page number.
                bottom: media.padding.bottom + 108,
                child: Center(
                    child: SampleEndPill(dark: dark, onTap: sample.goPastEnd)),
              ),
            if (sample.ended)
              Positioned.fill(
                child: SampleEndView(
                  title: _shownTitle,
                  dark: dark,
                  free: widget.free,
                  onBuy: () => _close(EbookSampleScreen.buyResult),
                  onBack: sample.backToSample,
                  onClose: _close,
                ),
              ),
          ]),
        );
      },
      child: KeyedSubtree(
          key: ValueKey(file.path), child: _buildReader(file, sample)),
    );
  }

  Widget _buildReader(File file, ReaderSample sample) {
    final build = widget.readerBuilder;
    if (build != null) return build(file, _format!, sample);
    return _format == 'epub'
        ? EpubViewerScreen(
            filePath: file.path, title: _shownTitle, sample: sample)
        : PdfEnginePolicy.buildReader(
            filePath: file.path, title: _shownTitle, sample: sample);
  }

  Widget _buildWaiting(bool dark) {
    final text = dark ? AppColors.darkTextPrimary : AppColors.textPrimary;
    final muted = dark ? AppColors.darkTextSecondary : AppColors.textSecondary;
    final accent = ebookAccent(dark: dark);
    final error = _error;
    return Scaffold(
      backgroundColor: dark ? AppColors.darkBackground : AppColors.background,
      appBar: AppBar(
        backgroundColor: dark ? AppColors.darkBackground : AppColors.background,
        elevation: 0,
        scrolledUnderElevation: 0,
        // Through the PopScope below, like Android's Back (on an EPUB
        // sample's last screen it returns to the sample).
        leading: AppBackButton(color: text),
        title: Row(children: [
          Flexible(
            child: Text(_shownTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: text)),
          ),
          const SizedBox(width: 8),
          SampleBadge(dark: dark),
        ]),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: error == null
                ? Semantics(
                    liveRegion: true,
                    label: 'Opening the sample',
                    child: CircularProgressIndicator(
                        value:
                            _progress > 0 && _progress < 1 ? _progress : null,
                        color: accent),
                  )
                : Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(
                        _offline ? Icons.wifi_off_rounded : Icons.error_outline,
                        size: 48,
                        color: muted),
                    const SizedBox(height: 16),
                    Semantics(
                      liveRegion: true,
                      child: Text(error,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: 15,
                              height: 1.45,
                              color: text)),
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton(
                        onPressed: () => unawaited(_open()),
                        child: const Text('Try again')),
                  ]),
          ),
        ),
      ),
    );
  }
}
