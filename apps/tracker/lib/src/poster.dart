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
            : Image.network(
                'https://image.tmdb.org/t/p/w${width > 120 ? 342 : 154}$path',
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}
