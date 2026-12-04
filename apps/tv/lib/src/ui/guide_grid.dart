import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/guide.dart';
import 'focus_tile.dart';
import 'live_screen.dart';
import 'player_screen.dart';

/// Whether live TV shows the programme guide rather than the plain list.
final liveGuideModeProvider = NotifierProvider<LiveGuideMode, bool>(
  LiveGuideMode.new,
);

class LiveGuideMode extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool guide) => state = guide;
}

/// The programme guide: one row per channel, the programmes of a three hour
/// window laid out along the time. A programme on air plays the channel, a
/// later one tells what it is about.
class GuideGrid extends ConsumerStatefulWidget {
  const GuideGrid({super.key, required this.playlist, this.onLongPress});

  final LivePlaylist playlist;
  final void Function(CatalogItem item)? onLongPress;

  @override
  ConsumerState<GuideGrid> createState() => _GuideGridState();
}

class _GuideGridState extends ConsumerState<GuideGrid> {
  static const _span = Duration(hours: 3);
  static const _step = Duration(hours: 2);
  static const _rowHeight = 64.0;

  late DateTime _start = _startFor(DateTime.now());

  static DateTime _halfHour(DateTime t) =>
      DateTime(t.year, t.month, t.day, t.hour, t.minute < 30 ? 0 : 30);

  /// At least half an hour before now: what is on air stays readable.
  static DateTime _startFor(DateTime now) =>
      _halfHour(now.subtract(const Duration(minutes: 30)));

  void _shift(Duration d) => setState(() => _start = _start.add(d));

  @override
  Widget build(BuildContext context) {
    ref.watch(guideRevisionProvider);
    final now = ref.watch(clockProvider);
    final end = _start.add(_span);
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 600;
        final channelWidth = narrow ? 132.0 : 210.0;
        final perMinute =
            (constraints.maxWidth - channelWidth - 16) / _span.inMinutes;
        double x(DateTime t) => t.difference(_start).inSeconds / 60 * perMinute;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
              child: Row(
                children: [
                  SizedBox(
                    width: channelWidth,
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: '2 h plus tôt',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.chevron_left),
                          onPressed: () => _shift(-_step),
                        ),
                        if (!narrow)
                          Expanded(
                            child: TextButton(
                              onPressed: () => setState(
                                () => _start = _startFor(DateTime.now()),
                              ),
                              child: Text(
                                guideDayLabel(_start, now),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        IconButton(
                          tooltip: '2 h plus tard',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.chevron_right),
                          onPressed: () => _shift(_step),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: SizedBox(
                      height: 24,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          for (var m = 0; m < _span.inMinutes; m += 30)
                            Positioned(
                              left: m * perMinute,
                              child: Text(
                                formatClock(_start.add(Duration(minutes: m))),
                                style: const TextStyle(
                                  color: BtfColors.blush,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  // The line of the present time.
                  if (now.isAfter(_start) && now.isBefore(end))
                    Positioned(
                      left: 8 + channelWidth + x(now),
                      top: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        child: Container(
                          width: 2,
                          color: BtfColors.rose.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  ListView.builder(
                    padding: const EdgeInsets.all(8),
                    itemExtent: _rowHeight,
                    itemCount: widget.playlist.length,
                    itemBuilder: (context, i) {
                      final item = widget.playlist[i];
                      if (item == null) return const SizedBox.shrink();
                      return _GuideRow(
                        item: item,
                        programmes: ref
                            .read(epgServiceProvider)
                            .programmes(item, _start, end),
                        now: now,
                        start: _start,
                        end: end,
                        x: x,
                        channelWidth: channelWidth,
                        onPlay: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => PlayerScreen(
                              playlist: widget.playlist,
                              index: i,
                            ),
                          ),
                        ),
                        onLongPress: widget.onLongPress == null
                            ? null
                            : () => widget.onLongPress!(item),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// "Auj. 22:30", "Demain 00:30", "Hier 21:00", "6/12 20:00".
String guideDayLabel(DateTime start, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(start.year, start.month, start.day);
  final days = day.difference(today).inDays;
  final name = switch (days) {
    0 => 'Auj.',
    1 => 'Demain',
    -1 => 'Hier',
    _ => '${day.day}/${day.month}',
  };
  return '$name ${formatClock(start)}';
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

class _GuideRow extends StatelessWidget {
  const _GuideRow({
    required this.item,
    required this.programmes,
    required this.now,
    required this.start,
    required this.end,
    required this.x,
    required this.channelWidth,
    required this.onPlay,
    this.onLongPress,
  });

  final CatalogItem item;
  final List<EpgProgramme> programmes;
  final DateTime now;
  final DateTime start;
  final DateTime end;
  final double Function(DateTime) x;
  final double channelWidth;
  final VoidCallback onPlay;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final cells = <Widget>[];
    var cursor = start;
    for (final p in programmes) {
      final from = p.start.isBefore(start) ? start : p.start;
      final to = p.stop.isAfter(end) ? end : p.stop;
      if (!to.isAfter(from) || from.isBefore(cursor)) continue;
      if (from.isAfter(cursor)) {
        cells.add(SizedBox(width: x(from) - x(cursor)));
      }
      final onAir = p.isOnAir(now);
      final width = x(to) - x(from);
      cells.add(
        SizedBox(
          width: width,
          child: Padding(
            padding: const EdgeInsets.all(2),
            // The whole title and the times on hover: a narrow or cut tile
            // says too little.
            child: Tooltip(
              message:
                  '${formatClock(p.start)} – ${formatClock(p.stop)} · ${p.title}',
              waitDuration: const Duration(milliseconds: 400),
              child: FocusTile(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                selected: onAir,
                onTap: onAir || p.stop.isBefore(now)
                    ? onPlay
                    : () => _showProgramme(context, p),
                onLongPress: () => _showProgramme(context, p),
                // Too narrow for a readable word: the tile alone (a long
                // press shows the programme).
                child: width < 48
                    ? const SizedBox.expand()
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: p.stop.isBefore(now)
                                  ? BtfColors.blush
                                  : null,
                            ),
                          ),
                          if (width >= 64)
                            Text(
                              formatClock(p.start),
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              softWrap: false,
                              style: const TextStyle(
                                color: BtfColors.blush,
                                fontSize: 11,
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      );
      cursor = to;
    }
    return Row(
      children: [
        SizedBox(
          width: channelWidth,
          child: FocusTile(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            onTap: onPlay,
            onLongPress: onLongPress,
            child: Opacity(
              opacity: programmes.isEmpty ? 0.55 : 1,
              child: Row(
                children: [
                  ChannelLogo(url: item.logo, size: 36),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: item.quality.isEmpty ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                        // Two copies of a channel differ by their quality.
                        if (item.quality.isNotEmpty)
                          Text(
                            item.quality.join(' · '),
                            maxLines: 1,
                            style: const TextStyle(
                              color: BtfColors.blush,
                              fontSize: 11,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (cells.isEmpty)
          // No guide for this channel: an empty, quiet row.
          const Spacer()
        else
          Expanded(
            child: ClipRect(child: Row(children: cells)),
          ),
      ],
    );
  }

  Future<void> _showProgramme(
    BuildContext context,
    EpgProgramme p,
  ) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(p.title),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The day too when it is not today (the guide goes days
            // ahead).
            Text(
              '${item.title} · '
              '${_sameDay(p.start, DateTime.now()) ? formatClock(p.start) : guideDayLabel(p.start, DateTime.now())}'
              ' – ${formatClock(p.stop)}',
              style: const TextStyle(color: BtfColors.blush),
            ),
            if (p.description case final d?) ...[
              const SizedBox(height: 12),
              Text(d),
            ],
          ],
        ),
      ),
      actions: [
        if (p.isOnAir(DateTime.now()))
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              onPlay();
            },
            child: const Text('Regarder'),
          ),
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
      ],
    ),
  );
}
