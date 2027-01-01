import 'dart:async';
import 'dart:math' show min;

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:material_ui/material_ui.dart';

/// A work took the focus in a list: the [index]th of [count].
class WorkFocused extends Notification {
  const WorkFocused(this.item, this.index, this.count);

  final CatalogItem item;
  final int index;
  final int count;
}

/// On a TV, a list of works under the title and the summary of the one
/// focused, over its image.
class WorkShowcase extends StatefulWidget {
  const WorkShowcase({
    super.key,
    required this.title,
    required this.rowHeight,
    required this.child,
  });

  /// Of a poster: without room for a whole one under the summary, no summary.
  final double Function(double width) rowHeight;

  /// The name of the list, until a work has the focus.
  final String title;
  final Widget child;

  @override
  State<WorkShowcase> createState() => _WorkShowcaseState();
}

class _WorkShowcaseState extends State<WorkShowcase> {
  /// Alone to change with the focus: the list is not built again.
  final _focused = ValueNotifier<WorkFocused?>(null);

  final _list = GlobalKey();

  @override
  void dispose() {
    _focused.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NotificationListener<WorkFocused>(
    onNotification: (focused) {
      _focused.value = focused;
      return true;
    },
    child: Stack(
      fit: StackFit.expand,
      children: [
        ValueListenableBuilder(
          valueListenable: _focused,
          builder: (_, focused, _) =>
              WorkBackdrop(focused?.item.tmdb?.backdropUrl),
        ),
        LayoutBuilder(
          builder: (context, box) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (box.maxHeight - WorkSummary.heightOf(context) >=
                  widget.rowHeight(box.maxWidth))
                SizedBox(
                  height: WorkSummary.heightOf(context),
                  child: ValueListenableBuilder(
                    valueListenable: _focused,
                    builder: (context, focused, _) => focused == null
                        ? Padding(
                            padding: WorkSummary.padding,
                            child: Align(
                              alignment: Alignment.bottomLeft,
                              child: Text(
                                widget.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall,
                              ),
                            ),
                          )
                        : WorkSummary(
                            item: focused.item,
                            place:
                                '${groupDigits(focused.index + 1)} sur '
                                '${groupDigits(focused.count)}',
                          ),
                  ),
                ),
              Expanded(key: _list, child: widget.child),
            ],
          ),
        ),
      ],
    ),
  );
}

/// 3400 as « 3 400 ».
String groupDigits(int n) =>
    '$n'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => '\u202f');

/// The image of a work behind a page, very dark: the text keeps its
/// contrast. It follows once the focus rests, and comes in when loaded.
class WorkBackdrop extends StatefulWidget {
  const WorkBackdrop(this.url, {super.key});

  final String? url;

  @override
  State<WorkBackdrop> createState() => _WorkBackdropState();
}

class _WorkBackdropState extends State<WorkBackdrop> {
  Timer? _rest;
  String? _shown;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(WorkBackdrop old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _follow();
  }

  @override
  void dispose() {
    _rest?.cancel();
    super.dispose();
  }

  void _follow() {
    _rest?.cancel();
    _rest = Timer(const Duration(milliseconds: 250), () async {
      final url = widget.url;
      var loaded = url != null;
      if (url != null) {
        await precacheImage(
          NetworkImage(url),
          context,
          onError: (_, _) => loaded = false,
        );
      }
      if (mounted && url == widget.url) {
        setState(() => _shown = loaded ? url : null);
      }
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200),
    layoutBuilder: (current, previous) =>
        Stack(fit: StackFit.expand, children: [...previous, ?current]),
    child: _shown == null
        ? const SizedBox.expand()
        : Image.network(
            _shown!,
            key: ValueKey(_shown),
            fit: BoxFit.cover,
            color: BtfColors.night.withValues(alpha: 0.88),
            colorBlendMode: BlendMode.srcOver,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
  );
}

/// A work in large: title, year, rating, versions, summary.
class WorkSummary extends StatelessWidget {
  const WorkSummary({super.key, required this.item, this.place});

  final CatalogItem item;

  /// « 12 sur 300 »: where it is in its list.
  final String? place;

  static const padding = EdgeInsets.fromLTRB(24, 12, 24, 8);

  /// The title, the facts and two lines; never a third of the screen.
  static double heightOf(BuildContext context) => min(
    MediaQuery.sizeOf(context).height * 0.3,
    MediaQuery.textScalerOf(context).scale(112) + padding.vertical,
  );

  @override
  Widget build(BuildContext context) {
    final tmdb = item.tmdb;
    final facts = [
      if ((tmdb?.year ?? item.year) case final year?) '$year',
      if ((tmdb?.rating ?? item.rating) case final r? when r > 0)
        r.toStringAsFixed(1).replaceAll('.', ','),
      if (item.audio.isNotEmpty) item.audio.map(languageLabel).join(', '),
      if (item.quality.isNotEmpty) item.quality.join(' · '),
    ];
    return Padding(
      padding:
          padding + EdgeInsets.only(right: MediaQuery.paddingOf(context).right),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tmdb?.title ?? item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              if (place case final place?)
                Text(place, style: const TextStyle(color: BtfColors.blush)),
            ],
          ),
          if (facts.isNotEmpty)
            Text(
              facts.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: BtfColors.blush),
            ),
          if (tmdb?.overview case final overview? when overview.isNotEmpty)
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Text(
                    overview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
