import 'package:material_ui/material_ui.dart';

import 'colors.dart';

/// Grey shapes where the content will be, gently pulsing, while it loads:
/// the screen keeps its layout instead of a lone spinner.
class SkeletonPulse extends StatefulWidget {
  const SkeletonPulse({super.key, required this.child});

  final Widget child;

  @override
  State<SkeletonPulse> createState() => _SkeletonPulseState();
}

class _SkeletonPulseState extends State<SkeletonPulse>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween(begin: 0.35, end: 0.8).animate(_controller),
    child: Semantics(label: 'Chargement', child: widget.child),
  );
}

/// One grey block.
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({super.key, this.width, this.height, this.radius = 8});

  final double? width;
  final double? height;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: BtfColors.blush.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

/// A grid of posters to come (films, series).
class SkeletonPosterGrid extends StatelessWidget {
  const SkeletonPosterGrid({super.key, required this.width, this.count = 18});

  final double width;
  final int count;

  @override
  Widget build(BuildContext context) => SkeletonPulse(
    child: GridView.builder(
      padding: const EdgeInsets.all(12),
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: width,
        mainAxisExtent: width * 1.5 + 48,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemCount: count,
      itemBuilder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Expanded(child: SkeletonBox(width: double.infinity)),
          const SizedBox(height: 8),
          SkeletonBox(width: width * 0.7, height: 12, radius: 4),
          const SizedBox(height: 6),
          SkeletonBox(width: width * 0.4, height: 10, radius: 4),
        ],
      ),
    ),
  );
}

/// Rows to come (channels, episodes, a list).
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.count = 8, this.leading = 48});

  final int count;

  /// Side of the picture at the start of a row; 0 for none.
  final double leading;

  @override
  Widget build(BuildContext context) => SkeletonPulse(
    // Clipped to the space there is (never an overflow).
    child: SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  if (leading > 0) ...[
                    SkeletonBox(width: leading, height: leading),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FractionallySizedBox(
                          widthFactor: i.isEven ? 0.6 : 0.45,
                          child: const SkeletonBox(height: 14, radius: 4),
                        ),
                        const SizedBox(height: 6),
                        const FractionallySizedBox(
                          widthFactor: 0.3,
                          child: SkeletonBox(height: 10, radius: 4),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
