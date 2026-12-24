import 'dart:async';

import 'package:btf_ui/btf_ui.dart';
import 'package:material_ui/material_ui.dart';

/// A TMDB poster (`/abc.jpg`), or a plain card when there is none.
class Poster extends StatelessWidget {
  const Poster(this.path, {super.key, this.width = 56});

  final String? path;
  final double width;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      color: BtfColors.dusk,
      alignment: Alignment.center,
      child: const Icon(Icons.movie_outlined, color: BtfColors.blush),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: width,
        height: width * 1.5,
        child: path == null
            ? fallback
            : RetriedImage(
                'https://image.tmdb.org/t/p/w${width > 120 ? 342 : 154}$path',
                fallback: fallback,
              ),
      ),
    );
  }
}

/// A network image asked for again every minute while it fails: the tabs
/// stay alive, one missed offline would stay missing until the next launch.
class RetriedImage extends StatefulWidget {
  const RetriedImage(this.url, {super.key, required this.fallback});

  final String url;
  final Widget fallback;

  @override
  State<RetriedImage> createState() => _RetriedImageState();
}

class _RetriedImageState extends State<RetriedImage> {
  int _attempt = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _retryLater() => _timer ??= Timer(const Duration(minutes: 1), () {
    _timer = null;
    setState(() => _attempt++);
  });

  @override
  Widget build(BuildContext context) => Image.network(
    widget.url,
    key: ValueKey(_attempt),
    fit: BoxFit.cover,
    errorBuilder: (_, _, _) {
      _retryLater();
      return widget.fallback;
    },
  );
}
