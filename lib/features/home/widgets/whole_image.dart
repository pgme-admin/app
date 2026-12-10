import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// Image ratios already seen this run, so a banner keeps its size on every
/// later visit instead of starting at 16:9 again.
class WholeImageRatios {
  WholeImageRatios._();

  static final Map<String, double> _cache = {};
  static final Map<String, Future<double?>> _pending = {};

  /// Width / height of [key]'s image, when known.
  static double? cached(String key) => _cache[key];

  /// Tests only.
  static void clear() {
    _cache.clear();
    _pending.clear();
  }

  /// The ratio of the image [provider] draws (one decode, shared by everyone
  /// asking for the same [key]); null when it cannot be loaded.
  static Future<double?> resolve(String key, ImageProvider provider) {
    final known = _cache[key];
    if (known != null) return Future.value(known);
    return _pending.putIfAbsent(key, () {
      final completer = Completer<double?>();
      final stream = provider.resolve(ImageConfiguration.empty);
      late final ImageStreamListener listener;
      void done(double? ratio) {
        stream.removeListener(listener);
        _pending.remove(key);
        if (ratio != null) _cache[key] = ratio;
        if (!completer.isCompleted) completer.complete(ratio);
      }

      listener = ImageStreamListener(
        (info, _) {
          final w = info.image.width;
          final h = info.image.height;
          info.dispose();
          done(w > 0 && h > 0 ? w / h : null);
        },
        onError: (_, __) => done(null),
      );
      stream.addListener(listener);
      return completer.future;
    });
  }

  /// The provider the app uses for a network banner.
  static ImageProvider network(String url) => CachedNetworkImageProvider(url);
}

/// A designed banner shown WHOLE: never cropped (Aviraj, 28 Nov: "the banner
/// is cut off"). It takes the image's own aspect ratio once the image is
/// known ([fallbackRatio] until then), kept between [minRatio] (tallest) and
/// [maxRatio] (widest) so an odd upload cannot fill the screen; inside those
/// limits the picture is letterboxed on [background], never cut.
class WholeImage extends StatefulWidget {
  final String url;

  /// Overrides the network image (tests, bundled art).
  final ImageProvider? provider;
  final double fallbackRatio;
  final double minRatio;
  final double maxRatio;
  final Color background;
  final BorderRadius borderRadius;

  /// Drawn when the image cannot be loaded.
  final Widget? error;
  final String? semanticLabel;

  const WholeImage({
    super.key,
    required this.url,
    required this.background,
    this.provider,
    this.fallbackRatio = 16 / 9,
    this.minRatio = 0.8,
    this.maxRatio = 3.0,
    this.borderRadius = BorderRadius.zero,
    this.error,
    this.semanticLabel,
  });

  @override
  State<WholeImage> createState() => _WholeImageState();
}

class _WholeImageState extends State<WholeImage> {
  double? _ratio;

  ImageProvider get _provider => widget.provider ?? WholeImageRatios.network(widget.url);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant WholeImage old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url || old.provider != widget.provider) _load();
  }

  void _load() {
    final url = widget.url;
    _ratio = WholeImageRatios.cached(url);
    if (_ratio != null) return;
    WholeImageRatios.resolve(url, _provider).then((r) {
      if (!mounted || r == null || widget.url != url) return;
      setState(() => _ratio = r);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ratio = (_ratio ?? widget.fallbackRatio).clamp(widget.minRatio, widget.maxRatio).toDouble();
    return AspectRatio(
      aspectRatio: ratio,
      child: ClipRRect(
        borderRadius: widget.borderRadius,
        child: ColoredBox(
          color: widget.background,
          child: Image(
            image: _provider,
            fit: BoxFit.contain,
            width: double.infinity,
            height: double.infinity,
            semanticLabel: widget.semanticLabel,
            excludeFromSemantics: widget.semanticLabel == null,
            errorBuilder: (context, _, __) => widget.error ?? const SizedBox.expand(),
          ),
        ),
      ),
    );
  }
}
