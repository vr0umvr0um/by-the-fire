import 'dart:math';

import 'package:flutter/rendering.dart';

/// Columns of at most [maxCrossAxisExtent], in rows as high as a 2:3 poster
/// of the real column width, plus [caption].
class PosterGridDelegate extends SliverGridDelegateWithMaxCrossAxisExtent {
  const PosterGridDelegate({
    required super.maxCrossAxisExtent,
    this.caption = 48,
  }) : super(crossAxisSpacing: 8, mainAxisSpacing: 8);

  /// Height for the text under the poster.
  final double caption;

  /// Columns, and height of a row without its spacing, in a grid this wide.
  ({int columns, double height}) rows(double width) {
    final columns = max(
      1,
      (width / (maxCrossAxisExtent + crossAxisSpacing)).ceil(),
    );
    final column = (width - crossAxisSpacing * (columns - 1)) / columns;
    return (columns: columns, height: max(0, column) * 1.5 + caption);
  }

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final (:columns, :height) = rows(constraints.crossAxisExtent);
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      mainAxisExtent: height,
      crossAxisSpacing: crossAxisSpacing,
      mainAxisSpacing: mainAxisSpacing,
    ).getLayout(constraints);
  }

  @override
  bool shouldRelayout(PosterGridDelegate oldDelegate) =>
      oldDelegate.caption != caption || super.shouldRelayout(oldDelegate);
}
