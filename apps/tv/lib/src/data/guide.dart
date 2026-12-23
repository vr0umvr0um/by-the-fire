import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'guide_runner.dart';
import 'providers.dart';

/// Bumped when guide data arrives: now/next and the guide grid reload.
final guideRevisionProvider = NotifierProvider<CatalogRevision, int>(
  CatalogRevision.new,
);

/// The time, every 30 seconds: programmes move on by themselves.
final clockProvider = NotifierProvider<Clock, DateTime>(Clock.new);

class Clock extends Notifier<DateTime> {
  @override
  DateTime build() {
    final timer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => state = DateTime.now(),
    );
    ref.onDispose(timer.cancel);
    return DateTime.now();
  }
}

/// The time for a widget that shows programmes, rebuilt as they move on
/// and as guide data arrives, but only while its screen is in front. The
/// lists behind a player would otherwise be built again every 30 s, which
/// a small TV box pays with a stutter of the video.
DateTime watchGuideTime(WidgetRef ref, BuildContext context) {
  if (!(ModalRoute.isCurrentOf(context) ?? true)) {
    return ref.read(clockProvider);
  }
  ref.watch(guideRevisionProvider);
  return ref.watch(clockProvider);
}

typedef NowNext = ({EpgProgramme? current, EpgProgramme? next});

/// Programmes of a channel: from the full guide when there is one, else
/// from the short guide of Xtream, asked for as channels show up and kept
/// in memory (never written from the UI isolate).
final epgServiceProvider = Provider<EpgService>(EpgService.new);

class EpgService {
  EpgService(this._ref);

  final Ref _ref;
  final _cache = <(int, String), (DateTime, List<EpgProgramme>)>{};
  final _pending = <(int, String)>{};
  final _queue = <CatalogItem>[];
  int _running = 0;
  Timer? _bump;

  static const _parallel = 4;

  // Every row of a long channel list asks at each rebuild: kept until the
  // clock ticks or the guide changes.
  final _nowNext = <(int, String), NowNext>{};
  final _shifts = <int, Duration>{};
  (int, DateTime)? _nowNextAt;

  NowNext nowNext(CatalogItem item, DateTime now) {
    final at = (_ref.read(guideRevisionProvider), now);
    if (_nowNextAt != at) {
      _nowNext.clear();
      _shifts.clear();
      _nowNextAt = at;
    }
    return _nowNext[(item.sourceId, item.epgKey)] ??= _readNowNext(item, now);
  }

  NowNext _readNowNext(CatalogItem item, DateTime now) {
    final store = _ref.read(catalogStoreProvider);
    final shift = _shifts[item.sourceId] ??= store.guideShift(item.sourceId);
    final fromGuide = store.nowNextOf(item, now, shift: shift);
    if (fromGuide.current != null || fromGuide.next != null) return fromGuide;
    final list = _short(item, now.add(const Duration(hours: 1)), shift: shift);
    final upcoming = list.where((p) => p.stop.isAfter(now)).toList();
    if (upcoming.isEmpty) return (current: null, next: null);
    final first = upcoming.first;
    return first.isOnAir(now)
        ? (current: first, next: upcoming.length > 1 ? upcoming[1] : null)
        : (current: null, next: first);
  }

  List<EpgProgramme> programmes(CatalogItem item, DateTime from, DateTime to) {
    final store = _ref.read(catalogStoreProvider);
    final fromGuide = store.programmes(item.sourceId, item.epgKey, from, to);
    if (fromGuide.isNotEmpty) return fromGuide;
    return [
      for (final p in _short(item, to))
        if (p.stop.isAfter(from) && p.start.isBefore(to)) p,
    ];
  }

  /// Short guide of an Xtream channel; asks for it again when it ends
  /// before [until] (not more than every 10 minutes).
  List<EpgProgramme> _short(
    CatalogItem item,
    DateTime until, {
    Duration? shift,
  }) {
    final source = _ref
        .read(sourcesProvider)
        .where((s) => s.id == item.sourceId)
        .firstOrNull;
    if (source?.kind != SourceKind.xtream) return const [];
    // Keyed by guide: the copies of a channel share their programmes.
    final key = (item.sourceId, item.epgKey);
    final cached = _cache[key];
    final now = DateTime.now();
    final stale =
        cached == null ||
        (now.difference(cached.$1) > const Duration(minutes: 10) &&
            (cached.$2.isEmpty || cached.$2.last.stop.isBefore(until)));
    if (stale && _pending.add(key)) {
      _queue.add(item);
      _next();
    }
    shift ??= _ref.read(catalogStoreProvider).guideShift(item.sourceId);
    return [
      for (final p in cached?.$2 ?? const <EpgProgramme>[]) p.shifted(shift),
    ];
  }

  void _next() {
    while (_running < _parallel && _queue.isNotEmpty) {
      // Most recent first: what is on screen now.
      final item = _queue.removeLast();
      _running++;
      _fetch(item).whenComplete(() {
        _running--;
        _pending.remove((item.sourceId, item.epgKey));
        _next();
      });
    }
  }

  Future<void> _fetch(CatalogItem item) async {
    // This copy of the channel first, then other copies with the same
    // guide id: providers often fill the short guide of one copy only.
    final epgId = item.epgId;
    final streams = [
      item.externalId,
      if (epgId != null && epgId.isNotEmpty)
        for (final s
            in _ref
                .read(catalogStoreProvider)
                .streamsOfGuide(item.sourceId, epgId))
          if (s != item.externalId) s,
    ];
    var list = const <EpgProgramme>[];
    for (final stream in streams.take(4)) {
      try {
        list =
            await withXtream(_ref, item.sourceId, (c) => c.shortEpg(stream)) ??
            const [];
      } on Object {
        list = const [];
      }
      if (list.isNotEmpty) break;
    }
    _cache[(item.sourceId, item.epgKey)] = (DateTime.now(), list);
    if (list.isNotEmpty) {
      _bump ??= Timer(const Duration(milliseconds: 300), () {
        _bump = null;
        _ref.read(guideRevisionProvider.notifier).bump();
      });
    }
  }
}

/// State of the full guide of a source.
class GuideStatus {
  const GuideStatus({this.running = false, this.programmes = 0, this.error});

  final bool running;
  final int programmes;
  final String? error;
}

final guideControllerProvider =
    NotifierProvider<GuideController, Map<int, GuideStatus>>(
      GuideController.new,
    );

/// Reads the full guides (XMLTV) in the background, one source at a time.
class GuideController extends Notifier<Map<int, GuideStatus>> {
  /// A guide older than this is read again when the app starts.
  static const maxAge = Duration(hours: 12);

  final _runners = <int, GuideRunner>{};

  /// Sources whose guide settings changed: read again as soon as possible.
  final _requested = <int>{};

  @override
  Map<int, GuideStatus> build() {
    ref.onDispose(() {
      for (final r in _runners.values) {
        r.stop();
      }
    });
    return const {};
  }

  void _set(int sourceId, GuideStatus status) =>
      state = {...state, sourceId: status};

  /// Where the full guide of a source comes from, or null: a custom
  /// address, the Xtream provider's guide if chosen, or the address given
  /// in the M3U header.
  Future<String?> location(CatalogSource source) async {
    final secrets = ref.read(sourceSecretsProvider);
    final settings = await secrets.guide(source.id);
    if (settings.url != null && settings.url!.isNotEmpty) return settings.url;
    if (source.kind == SourceKind.xtream) {
      if (!settings.full) return null;
      final credentials = await secrets.xtream(source.id);
      return credentials?.xmltvUrl.toString();
    }
    final m3u = await secrets.m3uLocation(source.id);
    return m3u == null
        ? null
        : m3uGuideUrl(
            m3u,
            headers: ref.read(catalogStoreProvider).sourceHeaders(source.id),
            proxy: ref.read(catalogStoreProvider).sourceProxy(source.id),
          );
  }

  /// Reads the full guide of a source again, if it has one.
  Future<void> refresh(int sourceId) async {
    final path = ref.read(dbPathProvider);
    if (path == null || _runners.containsKey(sourceId)) return;
    // The import holds the database for a while: the guide waits for it.
    if (ref.read(importControllerProvider)[sourceId]?.running ?? false) return;
    final source = ref
        .read(sourcesProvider)
        .where((s) => s.id == sourceId)
        .firstOrNull;
    if (source == null) return;
    _requested.remove(sourceId);
    final location = await this.location(source);
    if (location == null) {
      final store = ref.read(catalogStoreProvider);
      if (store.epgRefresh(sourceId) != null) {
        store.clearGuide(sourceId);
        ref.read(guideRevisionProvider.notifier).bump();
      }
      _set(sourceId, const GuideStatus());
      return;
    }
    final runner = GuideRunner.start(
      dbPath: path,
      sourceId: sourceId,
      location: location,
    );
    _runners[sourceId] = runner;
    _set(sourceId, const GuideStatus(running: true));
    final revision = ref.read(guideRevisionProvider.notifier);
    await for (final event in runner.events) {
      switch (event) {
        case GuideProgressed(:final programmes):
          _set(sourceId, GuideStatus(running: true, programmes: programmes));
        case GuideFinished(:final programmes):
          _set(sourceId, GuideStatus(programmes: programmes));
          revision.bump();
        case GuideFailed(:final message):
          _set(sourceId, GuideStatus(error: message));
      }
    }
    _runners.remove(sourceId);
    // Settings changed while reading: read with the new ones.
    if (_requested.contains(sourceId)) await refresh(sourceId);
  }

  /// The guide of a source is read again after its next import.
  void markForRefresh(int sourceId) => _requested.add(sourceId);

  /// Reads again the guides older than [maxAge] (of one source, or all).
  void refreshStale([int? sourceId]) {
    final store = ref.read(catalogStoreProvider);
    final now = DateTime.now();
    for (final source in ref.read(sourcesProvider)) {
      if (sourceId != null && source.id != sourceId) continue;
      final last = store.epgRefresh(source.id)?.refreshedAt;
      if (last == null ||
          now.difference(last) > maxAge ||
          _requested.contains(source.id)) {
        unawaited(refresh(source.id));
      }
    }
  }
}
