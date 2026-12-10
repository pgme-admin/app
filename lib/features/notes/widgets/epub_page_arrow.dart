import 'package:flutter/material.dart';

/// The previous or next page button at the side of the book (paginated
/// mode, Android and iOS). It turns the page through the reader, like a
/// swipe or an edge tap.
///
/// It comes and goes with the reader controls. In full screen it is neither
/// drawn nor tappable, so a tap where it sits reaches the page and brings
/// the controls back instead of turning the page (it used to stay tappable
/// at 12 % opacity, where nobody could see it). While shown it fades to
/// [dim] after a few seconds and stays tappable.
class EpubPageArrow extends StatelessWidget {
  const EpubPageArrow({
    super.key,
    required this.forward,
    required this.shown,
    required this.dim,
    required this.isDark,
    required this.onTap,
  });

  final bool forward;

  /// The reader controls are on screen.
  final bool shown;

  /// Faded after a few seconds without use.
  final bool dim;
  final bool isDark;

  /// Called with where the tap went down (global), for the note dot check.
  final ValueChanged<Offset?> onTap;

  @override
  Widget build(BuildContext context) {
    Offset? at;
    return IgnorePointer(
      ignoring: !shown,
      child: AnimatedOpacity(
        opacity: !shown ? 0 : (dim ? 0.12 : 1),
        duration: const Duration(milliseconds: 300),
        child: Material(
          color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.08),
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTapDown: (details) => at = details.globalPosition,
            onTap: () => onTap(at),
            child: Tooltip(
              message: forward ? 'Next page' : 'Previous page',
              child: SizedBox(
                  width: 36,
                  height: 56,
                  child: Icon(forward ? Icons.chevron_right : Icons.chevron_left,
                      size: 26, color: isDark ? Colors.white70 : Colors.black54)),
            ),
          ),
        ),
      ),
    );
  }
}
