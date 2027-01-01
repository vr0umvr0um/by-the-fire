import 'package:material_ui/material_ui.dart';

/// Settings: 'large' or 'xlarge'; margins 'true' for a TV that crops.
const textSizeKey = 'tv.textSize';
const marginsKey = 'tv.margins';

/// What a TV screen is drawn with: larger texts, and the edges kept clear
/// (5 % on each side, what the TVs that crop the picture hide at most).
MediaQueryData tvMedia(
  MediaQueryData media, {
  required String? textSize,
  required bool margins,
}) {
  final factor = switch (textSize) {
    'large' => 1.15,
    'xlarge' => 1.3,
    _ => 1.0,
  };
  return media.copyWith(
    textScaler: factor == 1
        ? null
        : TextScaler.linear(media.textScaler.scale(1) * factor),
    padding: margins
        ? media.padding +
              EdgeInsets.symmetric(
                horizontal: media.size.width * 0.05,
                vertical: media.size.height * 0.05,
              )
        : null,
  );
}

/// Every screen inside the margins; dialogs and sheets keep to them alone.
class InsetTransitions extends PageTransitionsBuilder {
  const InsetTransitions(this.inner);

  final PageTransitionsBuilder inner;

  @override
  Duration get transitionDuration => inner.transitionDuration;

  @override
  Duration get reverseTransitionDuration => inner.reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      inner.delegatedTransition;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => inner.buildTransitions(
    route,
    context,
    animation,
    secondaryAnimation,
    _Inset(child: child),
  );

  @override
  bool operator ==(Object other) =>
      other is InsetTransitions && other.inner == inner;

  @override
  int get hashCode => inner.hashCode;
}

class _Inset extends StatelessWidget {
  const _Inset({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final padding = media.padding;
    return Padding(
      padding: padding,
      child: MediaQuery(
        data: media
            .removePadding(
              removeLeft: true,
              removeTop: true,
              removeRight: true,
              removeBottom: true,
            )
            .copyWith(size: padding.deflateSize(media.size)),
        child: child,
      ),
    );
  }
}

/// A video: over the margins, as large as the screen. Its controls keep to
/// them with a [SafeArea].
class FullBleed extends StatelessWidget {
  const FullBleed({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.of(Navigator.of(context).context);
    final size = screen.size;
    return OverflowBox(
      minWidth: size.width,
      maxWidth: size.width,
      minHeight: size.height,
      maxHeight: size.height,
      child: MediaQuery(data: screen, child: child),
    );
  }
}
