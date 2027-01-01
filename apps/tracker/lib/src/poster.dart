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

/// Three posters side by side on a 360 dp phone, on every screen.
const posterCardWidth = 104.0;
const posterCardGap = 8.0;

/// Two lines of title and one under it, with the user's text size.
double posterCaptionHeight(BuildContext context) =>
    6 + MediaQuery.textScalerOf(context).scale(52);

/// The title and the line under every poster, the same on every screen.
class PosterCaption extends StatelessWidget {
  const PosterCaption(this.title, this.line, {super.key});

  final String title;
  final String? line;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 4),
      Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13, height: 1.2),
      ),
      if (line case final line? when line.isNotEmpty)
        Text(
          line,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: BtfColors.blush),
        ),
    ],
  );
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
