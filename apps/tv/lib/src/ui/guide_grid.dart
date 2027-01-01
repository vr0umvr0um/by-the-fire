import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/guide.dart';
import '../data/providers.dart';
import '../data/reminders.dart';
import 'focus_tile.dart';
import 'live_screen.dart';
import 'player_screen.dart';

/// How live TV shows the channels: a plain list, the programme guide, or
/// what is on now and next.
enum LiveView { list, guide, nowNext }

final liveViewProvider = NotifierProvider<LiveViewMode, LiveView>(
  LiveViewMode.new,
);

class LiveViewMode extends Notifier<LiveView> {
  @override
  LiveView build() => LiveView.list;

  void set(LiveView view) => state = view;
}

/// Setting: hours shown at once in the guide, 2, 3 or 4.
const guideSpanKey = 'tv.guide.span';
const guideSpans = [2, 3, 4];

Duration guideSpanOf(CatalogStore store) => Duration(
  hours: switch (int.tryParse(store.setting(guideSpanKey) ?? '')) {
    final h? when guideSpans.contains(h) => h,
    _ => 3,
  },
);

/// Minutes between two times above the guide: half hours while 40 points
/// hold « 20:30 », else hours.
int guideTickMinutes({required double perMinute}) =>
    30 * perMinute >= 40 ? 30 : 60;

/// The programme guide: one row per channel, the programmes of a two to
/// four hour window laid out along the time. A programme on air plays the
/// channel, a later one tells what it is about.
class GuideGrid extends ConsumerStatefulWidget {
  const GuideGrid({super.key, required this.playlist, this.onLongPress});

  final LivePlaylist playlist;
  final void Function(CatalogItem item)? onLongPress;

  @override
  ConsumerState<GuideGrid> createState() => _GuideGridState();
}

class _GuideGridState extends ConsumerState<GuideGrid> {
  late Duration _span = guideSpanOf(ref.read(catalogStoreProvider));
  static const _step = Duration(hours: 2);

  late DateTime _start = _startFor(DateTime.now());

  static DateTime _halfHour(DateTime t) =>
      DateTime(t.year, t.month, t.day, t.hour, t.minute < 30 ? 0 : 30);

  /// At least half an hour before now: what is on air stays readable.
  static DateTime _startFor(DateTime now) =>
      _halfHour(now.subtract(const Duration(minutes: 30)));

  void _shift(Duration d) => setState(() => _start = _start.add(d));

  /// 2, 3, 4 hours, then 2 again; kept.
  void _nextSpan() {
    final hours =
        guideSpans[(guideSpans.indexOf(_span.inHours) + 1) % guideSpans.length];
    ref.read(catalogStoreProvider).setSetting(guideSpanKey, '$hours');
    setState(() => _span = Duration(hours: hours));
  }

  /// Programmes of this genre stand out, the others fade.
  EpgGenre? _genre;

  /// « Aller à… »: now, tonight, tomorrow…
  Future<void> _jump() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    DateTime at(int day, int hour, [int minute = 0]) =>
        today.add(Duration(days: day, hours: hour, minutes: minute));
    final choices = [
      ('Maintenant', now),
      if (now.hour < 20) ('Ce soir', at(0, 20, 30)),
      ('Cette nuit', at(0, 23)),
      ('Demain matin', at(1, 8)),
      ('Demain midi', at(1, 12)),
      ('Demain soir', at(1, 20, 30)),
      ('Hier soir', at(-1, 20, 30)),
    ];
    final picked = await showDialog<DateTime>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Aller à'),
        children: [
          for (final (i, (label, time)) in choices.indexed)
            ListTile(
              autofocus: i == 0,
              title: Text(label),
              trailing: Text(
                guideDayLabel(time, now),
                style: const TextStyle(color: BtfColors.blush),
              ),
              onTap: () => Navigator.pop(context, time),
            ),
        ],
      ),
    );
    // The window starts half an hour before: what begins is in sight.
    if (picked != null && mounted) setState(() => _start = _startFor(picked));
  }

  /// The width of the window, back to now when away, and the genres when
  /// the guide gives them.
  Widget _tools(DateTime now, {required bool genres}) {
    const small = EdgeInsets.symmetric(horizontal: 12, vertical: 4);
    final away = _start != _startFor(now);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Row(
        children: [
          if (away) ...[
            FocusTile(
              padding: small,
              onTap: () => setState(() => _start = _startFor(DateTime.now())),
              child: const Text('Maintenant', style: TextStyle(fontSize: 13)),
            ),
            const SizedBox(width: 6),
          ],
          FocusTile(
            padding: small,
            onTap: _nextSpan,
            child: Text(
              '${_span.inHours} h',
              style: const TextStyle(fontSize: 13),
            ),
          ),
          const SizedBox(width: 6),
          if (genres) Expanded(child: _genreChips()),
        ],
      ),
    );
  }

  /// Highlights one kind of programme.
  Widget _genreChips() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final g in [null, ...EpgGenre.values])
            if (g != EpgGenre.other)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FocusTile(
                  selected: _genre == g,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  onTap: () => setState(() => _genre = g),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (g != null) ...[
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: genreColour(g),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Text(
                        g?.label ?? 'Tout',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }

  /// The day, the arrows of two hours, the half hours.
  Widget _timeBar(
    DateTime now,
    bool narrow,
    double channelWidth,
    double perMinute,
  ) {
    final present = now.difference(_start).inSeconds / 60 * perMinute;
    return Padding(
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
                      onPressed: _jump,
                      child: Text(
                        guideDayLabel(_start, now),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                if (narrow)
                  IconButton(
                    tooltip: 'Aller à…',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.schedule),
                    onPressed: _jump,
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
                  for (
                    var m = 0;
                    m < _span.inMinutes;
                    m += guideTickMinutes(perMinute: perMinute)
                  )
                    // Not under the label of the present time.
                    if ((m * perMinute + 16 - present).abs() > 44)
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
                  if (now.isAfter(_start) && now.isBefore(_start.add(_span)))
                    Positioned(
                      left: present,
                      child: FractionalTranslation(
                        translation: const Offset(-0.5, 0),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: BtfColors.rose,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            formatClock(now),
                            style: const TextStyle(
                              color: BtfColors.night,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = watchGuideTime(ref, context);
    final end = _start.add(_span);
    ref.watch(remindersProvider);
    final sourceId = widget.playlist[0]?.sourceId;
    final genres =
        sourceId != null &&
        ref.read(catalogStoreProvider).hasEpgCategories(sourceId);
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 600;
        final channelWidth = narrow ? 132.0 : 210.0;
        final perMinute =
            (constraints.maxWidth - channelWidth - 16) / _span.inMinutes;
        double x(DateTime t) => t.difference(_start).inSeconds / 60 * perMinute;
        // The tools and the day arrows: « Up » from the channels, never
        // « Right » from the categories (one header each, so that both
        // rows are passed through).
        return HeaderAbove(
          header: _tools(now, genres: genres),
          body: HeaderAbove(
            header: _timeBar(now, narrow, channelWidth, perMinute),
            body: _grid(now, end, channelWidth, x),
          ),
        );
      },
    );
  }

  /// The channels, their programmes and the line of the present time.
  Widget _grid(
    DateTime now,
    DateTime end,
    double channelWidth,
    double Function(DateTime) x,
  ) {
    final reminders = ref.read(remindersProvider.notifier);
    return Stack(
      children: [
        ListView.builder(
          padding: const EdgeInsets.all(8),
          itemExtent: rowExtent(context, 64),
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
              onPlay: () => openChannel(context, widget.playlist, i),
              highlight: _genre,
              reminded: (p) => reminders.has(item, p),
              onRemind: (p) {
                final had = reminders.has(item, p);
                reminders.toggle(item, p);
                ScaffoldMessenger.maybeOf(context)
                  ?..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(
                      content: Text(
                        had
                            ? 'Rappel retiré'
                            : 'Rappel à ${formatClock(p.start)} : '
                                  '${p.title}',
                      ),
                    ),
                  );
              },
              onLongPress: widget.onLongPress == null
                  ? null
                  : () => widget.onLongPress!(item),
            );
          },
        ),
        // The line of the present time.
        if (now.isAfter(_start) && now.isBefore(end))
          Positioned(
            left: 8 + channelWidth + x(now) - 1,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Container(width: 3, color: BtfColors.rose),
            ),
          ),
      ],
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
    required this.reminded,
    required this.onRemind,
    this.highlight,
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

  final bool Function(EpgProgramme p) reminded;
  final void Function(EpgProgramme p) onRemind;

  /// The genre that stands out; null for all.
  final EpgGenre? highlight;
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
      cells.add(_cell(context, p, x(to) - x(from)));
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
                  ChannelLogo(
                    url: item.logo,
                    size: channelWidth < 200
                        ? ChannelLogo.narrowSize
                        : ChannelLogo.listSize,
                  ),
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

  /// One programme, [width] wide: its genre's colour, the time, a reminder.
  Widget _cell(BuildContext context, EpgProgramme p, double width) {
    final onAir = p.isOnAir(now);
    final genre = p.genre;
    final colour = genreColour(genre);
    final faded = highlight != null && genre != highlight;
    final alarm = reminded(p);
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.all(2),
        // The whole title and the times on hover: a narrow or cut tile
        // says too little.
        child: Tooltip(
          message:
              '${formatClock(p.start)} – ${formatClock(p.stop)} · ${p.title}'
              '${genre == EpgGenre.other ? '' : ' · ${p.category}'}'
              '${alarm ? ' · rappel prévu' : ''}',
          waitDuration: const Duration(milliseconds: 400),
          child: Opacity(
            opacity: faded
                ? 0.35
                : p.stop.isBefore(now)
                ? 0.6
                : 1,
            child: FocusTile(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              selected: onAir,
              // The programme on air plays; the others say what they
              // are (and offer a reminder).
              onTap: onAir ? onPlay : () => _showProgramme(context, p),
              onLongPress: () => _showProgramme(context, p),
              // Too narrow for a readable word: the tile alone (a long
              // press shows the programme).
              child: Container(
                // The colour of its genre, on the left edge.
                decoration: colour == null
                    ? null
                    : BoxDecoration(
                        border: Border(
                          left: BorderSide(color: colour, width: 3),
                        ),
                      ),
                padding: colour == null ? null : const EdgeInsets.only(left: 6),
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
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    formatClock(p.start),
                                    maxLines: 1,
                                    overflow: TextOverflow.clip,
                                    softWrap: false,
                                    style: const TextStyle(
                                      color: BtfColors.blush,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                                if (alarm && width >= 96)
                                  const Padding(
                                    padding: EdgeInsets.only(left: 4),
                                    child: Icon(
                                      Icons.alarm,
                                      size: 12,
                                      color: BtfColors.rose,
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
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
        if (p.start.isAfter(DateTime.now()))
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              onRemind(p);
            },
            child: Text(reminded(p) ? 'Retirer le rappel' : 'Me rappeler'),
          ),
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

/// Colour of a kind of programme in the guide; null for the others.
Color? genreColour(EpgGenre genre) => switch (genre) {
  EpgGenre.movie => const Color(0xFFB085F5),
  EpgGenre.series => const Color(0xFF4DB6AC),
  EpgGenre.sport => const Color(0xFF81C784),
  EpgGenre.news => const Color(0xFF64B5F6),
  EpgGenre.kids => const Color(0xFFFFB74D),
  EpgGenre.documentary => const Color(0xFFD7B98E),
  EpgGenre.other => null,
};
