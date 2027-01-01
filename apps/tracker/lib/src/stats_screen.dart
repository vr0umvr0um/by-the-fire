import 'dart:math';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'person_screen.dart';
import 'work_screen.dart';

/// Bumped when running times or genres arrive from TMDB.
final factsRevisionProvider = NotifierProvider<CatalogRevision, int>(
  CatalogRevision.new,
);

/// The statistics of the last twelve months, or of one year.
final statsProvider = Provider.autoDispose.family<TrackerStats, int?>((
  ref,
  year,
) {
  ref.watch(userDataRevisionProvider);
  ref.watch(factsRevisionProvider);
  return ref.watch(catalogStoreProvider).trackerStats(year: year);
});

/// Reading the running times and genres TMDB was never asked about:
/// (done, total), null when there is nothing to read.
final factsFetchProvider = NotifierProvider<FactsFetch, (int, int)?>(
  FactsFetch.new,
);

class FactsFetch extends Notifier<(int, int)?> {
  bool _running = false;

  @override
  (int, int)? build() => null;

  /// Reads what is missing, four at a time; stops quietly offline or
  /// without a key.
  Future<void> run() async {
    if (_running) return;
    final store = ref.read(catalogStoreProvider);
    final missing = store.missingFacts();
    if (missing.isEmpty) return;
    final key = await ref.read(tmdbKeyProvider.future);
    if (key == null) return;
    _running = true;
    final client = TmdbClient(
      key,
      language: ref.read(tmdbLanguageProvider),
      retries: 2,
    );
    var done = 0;
    state = (0, missing.length);
    try {
      final queue = missing.toList();
      Future<void> worker() async {
        while (queue.isNotEmpty) {
          final (kind, id) = queue.removeLast();
          final facts = await client.facts(kind, id);
          if (facts != null) store.cacheFacts(kind, id, facts);
          done++;
          if (!ref.mounted) return;
          state = (done, missing.length);
          if (done % 25 == 0) _bump();
        }
      }

      await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    } on Object {
      // Offline or refused: the estimates stay, the rest is read next time.
    } finally {
      client.close();
      _running = false;
      if (ref.mounted) {
        state = null;
        _bump();
      }
    }
  }

  /// New facts for the statistics, new posters for the library.
  void _bump() {
    ref.read(factsRevisionProvider.notifier).bump();
    ref.read(userDataRevisionProvider.notifier).bump();
  }
}

/// « 1 234 h » or « 45 min ».
String formatDuration(int minutes) {
  if (minutes < 60) return '$minutes min';
  return '${_thousands(minutes ~/ 60)} h';
}

String _thousands(int n) {
  final s = n.toString();
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(' ');
    out.write(s[i]);
  }
  return out.toString();
}

const _monthsShort = [
  'janv.',
  'févr.',
  'mars',
  'avr.',
  'mai',
  'juin',
  'juil.',
  'août',
  'sept.',
  'oct.',
  'nov.',
  'déc.',
];

/// The statistics: totals, the last twelve months, genres, series.
class StatsScreen extends ConsumerStatefulWidget {
  const StatsScreen({super.key});

  @override
  ConsumerState<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends ConsumerState<StatsScreen> {
  /// The year shown (« Mon année »); null for everything.
  int? _year;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => ref.read(factsFetchProvider.notifier).run(),
    );
  }

  /// Hours by day of the week and by time of day.
  List<Widget> _rhythm(TrackerStats s, TextTheme text) => [
    const SizedBox(height: 28),
    Text('Par jour de la semaine', style: text.titleMedium),
    const SizedBox(height: 12),
    _GenreBars([
      for (final (i, d) in const [
        'Lundi',
        'Mardi',
        'Mercredi',
        'Jeudi',
        'Vendredi',
        'Samedi',
        'Dimanche',
      ].indexed)
        (d, s.byWeekday[i]),
    ]),
    const SizedBox(height: 28),
    Text('Au fil de la journée', style: text.titleMedium),
    const SizedBox(height: 12),
    _GenreBars([
      for (final (label, from, to) in const [
        ('Matin', 6, 12),
        ('Après-midi', 12, 18),
        ('Soirée', 18, 24),
        ('Nuit', 0, 6),
      ])
        (label, s.byHour.sublist(from, to).fold(0, (a, b) => a + b)),
    ]),
  ];

  /// The series watched most, the actors seen most.
  List<Widget> _tops(BuildContext context, TrackerStats s, TextTheme text) => [
    if (s.topSeries.isNotEmpty) ...[
      const SizedBox(height: 28),
      Text('Séries les plus regardées', style: text.titleMedium),
      const SizedBox(height: 4),
      for (final (title, n) in s.topSeries)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(title),
          trailing: Text('$n épisodes'),
        ),
    ],
    if (s.topActors.isNotEmpty) ...[
      const SizedBox(height: 28),
      Text('Acteurs les plus vus', style: text.titleMedium),
      const SizedBox(height: 4),
      for (final a in s.topActors)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: PersonAvatar(
            a.photo == null
                ? null
                : 'https://image.tmdb.org/t/p/w185${a.photo}',
          ),
          title: Text(a.name),
          trailing: Text('${a.works} titres'),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PersonScreen(id: a.id, name: a.name),
            ),
          ),
        ),
    ],
  ];

  /// The works of [kind] rated 7 or more, the best first.
  List<Widget> _bestRated(String label, TmdbKind kind, TextTheme text) {
    final store = ref.read(catalogStoreProvider);
    final ratings = store.ratings(kind);
    final best = [
      for (final (id, title) in likedWorks(store, kind))
        if (ratings[id] case final rating?) (id, title, rating),
    ].take(10);
    if (best.isEmpty) return const [];
    return [
      const SizedBox(height: 28),
      Text(label, style: text.titleMedium),
      const SizedBox(height: 4),
      for (final (id, title, rating) in best)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(title),
          trailing: Text('$rating/10'),
          onTap: () => openWork(context, kind, id, title),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(statsProvider(_year));
    final years = ref.read(catalogStoreProvider).watchYears();
    final fetch = ref.watch(factsFetchProvider);
    final theme = Theme.of(context).textTheme;
    final text = theme.copyWith(
      titleMedium: theme.titleMedium?.copyWith(color: BtfColors.rose),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Statistiques')),
      body: s.isEmpty && _year == null
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Rien de vu pour l’instant : coche des épisodes ou des '
                  'films, ou importe ton historique dans les Réglages.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                if (years.isNotEmpty)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final y in [null, ...years])
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(y == null ? 'Tout' : 'Mon année $y'),
                              selected: _year == y,
                              onSelected: (_) => setState(() => _year = y),
                            ),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                if (_year case final year?)
                  _YearRecap(
                    year: year,
                    stats: s,
                    previous: ref.watch(statsProvider(year - 1)),
                  ),
                if (fetch case (final done, final total))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Durées et genres depuis TMDB : $done/$total'),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(
                          value: total == 0 ? null : done / total,
                        ),
                      ],
                    ),
                  ),
                _Totals(s),
                const SizedBox(height: 28),
                Text('Heures par mois', style: text.titleMedium),
                const SizedBox(height: 4),
                Text(
                  _year == null
                      ? 'Les douze derniers mois. Touche une barre pour le '
                            'détail.'
                      : 'De janvier à décembre $_year. Touche une barre pour '
                            'le détail.',
                  style: const TextStyle(fontSize: 12, color: BtfColors.blush),
                ),
                const SizedBox(height: 12),
                _MonthChart(s.months),
                if (s.genres.isNotEmpty) ...[
                  const SizedBox(height: 28),
                  Text('Par genre', style: text.titleMedium),
                  const SizedBox(height: 12),
                  _GenreBars(s.genres.take(8).toList()),
                ],
                if (s.filmsByDecade.length > 1) ...[
                  const SizedBox(height: 28),
                  Text('Films par décennie', style: text.titleMedium),
                  const SizedBox(height: 12),
                  _GenreBars([
                    for (final (d, n) in s.filmsByDecade) ('Années $d', n),
                  ], value: (n) => '$n film${n > 1 ? 's' : ''}'),
                ],
                if (s.minutes > 0) ..._rhythm(s, text),
                ..._tops(context, s, text),
                if (_year == null) ...[
                  ..._bestRated(
                    'Tes séries les mieux notées',
                    TmdbKind.tv,
                    text,
                  ),
                  ..._bestRated(
                    'Tes films les mieux notés',
                    TmdbKind.movie,
                    text,
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  '${s.seriesStarted} séries commencées, '
                  '${s.seriesFollowing} en cours. Revisionnages compris. '
                  'Sans durée TMDB, un épisode compte $episodeGuess min et '
                  'un film $movieGuess min.',
                  style: const TextStyle(fontSize: 12, color: BtfColors.blush),
                ),
              ],
            ),
    );
  }
}

/// The totals, two by two on a phone, every tile as wide and as high as its neighbour.
class _Totals extends StatelessWidget {
  const _Totals(this.stats);

  final TrackerStats stats;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final tiles = [
      _Tile(
        formatDuration(s.minutes),
        s.knownShare < 0.95 ? 'regardées (environ)' : 'regardées',
      ),
      _Tile(_thousands(s.episodes), 'épisodes'),
      _Tile(_thousands(s.movies), 'films'),
      _Tile('${s.seriesFinished}', 'séries terminées'),
      if (s.longestStreak > 1)
        _Tile('${s.longestStreak}', 'jours d’affilée au plus'),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final columns = max(2, box.maxWidth ~/ 168);
        return Column(
          spacing: 8,
          children: [
            for (var i = 0; i < tiles.length; i += columns)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    for (final t in tiles.skip(i).take(columns))
                      Expanded(child: t),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.value, this.label);

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: BtfColors.dusk,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: Theme.of(context).textTheme.headlineMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        Text(label, style: const TextStyle(color: BtfColors.blush)),
      ],
    ),
  );
}

/// One series, one hue: bars from a single baseline, thin, rounded at the
/// top; the detail of a month in its tooltip.
class _MonthChart extends StatelessWidget {
  const _MonthChart(this.months);

  final List<MonthStats> months;

  @override
  Widget build(BuildContext context) {
    final most = months.map((m) => m.minutes).fold(0, max);
    const height = 140.0;
    final top = months.indexWhere((m) => m.minutes == most);
    return Column(
      children: [
        // The highest bar gives the scale.
        if (most > 0)
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: months.length < 2
                      ? Alignment.center
                      : Alignment(2 * top / (months.length - 1) - 1, 0),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '${formatDuration(most)} en '
                      '${_monthsShort[months[top].month.month - 1]}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final m in months)
                Expanded(
                  child: Tooltip(
                    triggerMode: TooltipTriggerMode.tap,
                    message:
                        '${monthNames[m.month.month - 1]} ${m.month.year} : '
                        '${formatDuration(m.minutes)}\n'
                        '${m.episodes} épisodes, ${m.movies} films',
                    child: Container(
                      // The hit target is the whole column, not the bar.
                      color: Colors.transparent,
                      alignment: Alignment.bottomCenter,
                      child: Container(
                        width: 18,
                        height: most == 0
                            ? 0
                            : max(
                                m.minutes / most * height,
                                m.minutes > 0 ? 2 : 0,
                              ),
                        decoration: const BoxDecoration(
                          color: BtfColors.violet,
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(4),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1, color: BtfColors.dusk),
        const SizedBox(height: 4),
        Row(
          children: [
            for (final (i, m) in months.indexed)
              Expanded(
                child: Text(
                  i.isEven ? _monthsShort[m.month.month - 1] : '',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11, color: BtfColors.blush),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Magnitude by genre: horizontal bars, the name before, the value after.
class _GenreBars extends StatelessWidget {
  const _GenreBars(this.genres, {this.value = formatDuration});

  final List<(String, int)> genres;

  /// The number written beside a bar.
  final String Function(int) value;

  @override
  Widget build(BuildContext context) {
    final most = genres.map((g) => g.$2).fold(1, max);
    final scaler = MediaQuery.textScalerOf(context);
    return Column(
      children: [
        for (final (name, minutes) in genres)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Text(name, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 4,
                  child: ExcludeSemantics(
                    child: LinearProgressIndicator(
                      value: minutes / most,
                      minHeight: 12,
                      color: BtfColors.violet,
                      backgroundColor: BtfColors.dusk,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                SizedBox(
                  width: scaler.scale(64),
                  child: Text(
                    value(minutes),
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// « Mon année »: the year told in a few lines.
class _YearRecap extends StatelessWidget {
  const _YearRecap({required this.year, required this.stats, this.previous});

  final int year;
  final TrackerStats stats;

  /// The year before, to compare.
  final TrackerStats? previous;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final best = s.bestMonth;
    final favourite = s.films.where((f) => f.$2 != null).firstOrNull;
    final lines = <(IconData, String)>[
      if (s.isEmpty)
        (Icons.hourglass_empty, 'Rien de vu en $year pour l’instant.')
      else ...[
        (
          Icons.schedule,
          '${formatDuration(s.minutes)} devant l’écran, '
              'sur ${s.activeDays} ${s.activeDays > 1 ? 'jours' : 'jour'}',
        ),
        (
          Icons.tv,
          '${_thousands(s.episodes)} épisodes et '
              '${_thousands(s.movies)} ${s.movies > 1 ? 'films' : 'film'}',
        ),
        if (previous case final p? when p.minutes > 0)
          (
            Icons.compare_arrows,
            switch (((s.minutes - p.minutes) * 100 / p.minutes).round()) {
              0 => 'Autant qu’en ${year - 1}',
              final d when d > 0 => '$d % de plus qu’en ${year - 1}',
              final d => '${-d} % de moins qu’en ${year - 1}',
            },
          ),
        if (s.longestStreak > 1)
          (
            Icons.local_fire_department_outlined,
            '${s.longestStreak} jours d’affilée au plus',
          ),
        if (s.finishedSeries.isNotEmpty)
          (
            Icons.flag_outlined,
            '${s.finishedSeries.length > 1 ? 'Séries terminées' : 'Série terminée'}'
                ' : ${s.finishedSeries.join(', ')}',
          ),
        if (best != null)
          (
            Icons.calendar_month,
            'Ton grand mois : ${monthNames[best.month.month - 1]} '
                '(${formatDuration(best.minutes)})',
          ),
        if (s.genres.firstOrNull case (final genre, _))
          (Icons.local_offer_outlined, 'Ton genre : $genre'),
        if (s.topSeries.firstOrNull case (final title, final n))
          (Icons.star_outline, 'Ta série de l’année : $title ($n épisodes)'),
        if (favourite case (final title, final rating?))
          (Icons.movie_outlined, 'Ton film préféré : $title ($rating/10)'),
      ],
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 20),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Mon année $year',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(color: BtfColors.rose),
            ),
            const SizedBox(height: 8),
            for (final (icon, line) in lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(icon, size: 20, color: BtfColors.blush),
                    const SizedBox(width: 12),
                    Expanded(child: Text(line)),
                  ],
                ),
              ),
            if (s.films.length > 1) ...[
              const SizedBox(height: 8),
              Text(
                'Films vus : ${s.films.take(12).map((f) => f.$1).join(', ')}'
                '${s.films.length > 12 ? '…' : ''}',
                style: const TextStyle(fontSize: 12, color: BtfColors.blush),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
