import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path_provider/path_provider.dart';

enum ListeningPeriod { today, week, month, allTime }

enum ListeningSource { download, cache, network, unknown }

class ListeningSample {
  const ListeningSample({
    required this.at,
    required this.songKey,
    required this.title,
    required this.artist,
    required this.listenedMs,
    required this.plays,
    required this.source,
    required this.quality,
    this.album = '',
    this.coverUrl = '',
    this.playlistId,
    this.playlistName = '',
    this.hour,
    this.requestedQuality = '',
    this.sessionId,
    this.completedPlays = 0,
    this.quickSkips = 0,
    this.singleRepeats = 0,
  });

  final DateTime at;
  final String songKey;
  final String title;
  final String artist;
  final int listenedMs;
  final int plays;
  final ListeningSource source;
  final String quality;
  final String album;
  final String coverUrl;
  final String? playlistId;
  final String playlistName;
  final int? hour;
  final String requestedQuality;
  final String? sessionId;
  final int completedPlays;
  final int quickSkips;
  final int singleRepeats;
}

class ListeningDay {
  const ListeningDay({
    required this.date,
    required this.listenedMs,
    required this.plays,
  });

  final DateTime date;
  final int listenedMs;
  final int plays;
}

class ListeningRank {
  const ListeningRank({
    required this.label,
    required this.listenedMs,
    required this.plays,
    this.detail = '',
    this.note = '',
    this.songKey,
    this.coverUrl = '',
    this.source = '',
  });

  final String label;
  final String detail;
  final int listenedMs;
  final int plays;
  final String note;
  final String? songKey;
  final String coverUrl;
  final String source;
}

class ListeningReport {
  ListeningReport({
    this.startedAt,
    required this.listenedMs,
    required this.plays,
    required this.songCount,
    required this.artistCount,
    required this.activeDays,
    required List<ListeningDay> days,
    required List<ListeningRank> songs,
    required List<ListeningRank> artists,
    required List<ListeningRank> sources,
    required List<ListeningRank> qualities,
    this.detailedSince,
    this.previousListenedMs,
    this.previousPlays,
    this.peakDay,
    List<ListeningRank> hours = const [],
    List<ListeningRank> albums = const [],
    List<ListeningRank> playlists = const [],
    List<ListeningRank> firstListens = const [],
    List<ListeningRank> repeatedSongs = const [],
    List<ListeningRank> rediscoveredSongs = const [],
    List<ListeningRank> qualityChoices = const [],
    this.completedPlays = 0,
    this.quickSkips = 0,
    this.singleRepeats = 0,
    this.longestSessionMs = 0,
  }) : days = List.unmodifiable(days),
       songs = List.unmodifiable(songs),
       artists = List.unmodifiable(artists),
       sources = List.unmodifiable(sources),
       qualities = List.unmodifiable(qualities),
       hours = List.unmodifiable(hours),
       albums = List.unmodifiable(albums),
       playlists = List.unmodifiable(playlists),
       firstListens = List.unmodifiable(firstListens),
       repeatedSongs = List.unmodifiable(repeatedSongs),
       rediscoveredSongs = List.unmodifiable(rediscoveredSongs),
       qualityChoices = List.unmodifiable(qualityChoices);

  final DateTime? startedAt;
  final int listenedMs;
  final int plays;
  final int songCount;
  final int artistCount;
  final int activeDays;
  final List<ListeningDay> days;
  final List<ListeningRank> songs;
  final List<ListeningRank> artists;
  final List<ListeningRank> sources;
  final List<ListeningRank> qualities;
  final DateTime? detailedSince;
  final int? previousListenedMs;
  final int? previousPlays;
  final ListeningDay? peakDay;
  final List<ListeningRank> hours;
  final List<ListeningRank> albums;
  final List<ListeningRank> playlists;
  final List<ListeningRank> firstListens;
  final List<ListeningRank> repeatedSongs;
  final List<ListeningRank> rediscoveredSongs;
  final List<ListeningRank> qualityChoices;
  final int completedPlays;
  final int quickSkips;
  final int singleRepeats;
  final int longestSessionMs;
}

class AnnualSeasonSummary {
  const AnnualSeasonSummary({
    required this.index,
    required this.name,
    required this.subtitle,
    required this.monthsLabel,
    required this.listenedMs,
    required this.plays,
    this.topSong,
    this.topArtist,
  });

  final int index;
  final String name;
  final String subtitle;
  final String monthsLabel;
  final int listenedMs;
  final int plays;
  final ListeningRank? topSong;
  final ListeningRank? topArtist;

  bool get hasActivity => listenedMs > 0;
}

class AnnualPersona {
  const AnnualPersona({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.quote,
    required this.tags,
  });

  final String id;
  final String title;
  final String subtitle;
  final String quote;
  final List<String> tags;
}

class AnnualReportData {
  AnnualReportData({
    required this.year,
    required this.listenedMs,
    required this.plays,
    required this.songCount,
    required this.artistCount,
    required this.activeDays,
    required this.longestStreakDays,
    required this.longestSessionMs,
    required this.completedPlays,
    required this.singleRepeats,
    required this.quickSkips,
    required List<int> monthlyMs,
    required List<int> monthlyPlays,
    required List<int> hourlyMs,
    required List<int> hourlyPlays,
    required List<AnnualSeasonSummary> seasons,
    required List<ListeningRank> topSongs,
    required List<ListeningRank> topArtists,
    required List<ListeningRank> topAlbums,
    required List<ListeningRank> topPlaylists,
    required List<ListeningRank> qualities,
    required List<ListeningRank> sources,
    required this.losslessMs,
    required this.offlineMs,
    required this.lateNightMs,
    required this.lateNightPlays,
    required this.persona,
    this.firstActiveDate,
    this.lastActiveDate,
    this.peakMonth,
    this.peakDay,
    this.peakHour,
    this.latestNightHour,
    this.firstSongOfYear,
    this.mostRepeatedSong,
    this.lateNightTopSong,
    this.rediscoveredSong,
    this.artistTopCovers = const {},
  }) : monthlyMs = List.unmodifiable(monthlyMs),
       monthlyPlays = List.unmodifiable(monthlyPlays),
       hourlyMs = List.unmodifiable(hourlyMs),
       hourlyPlays = List.unmodifiable(hourlyPlays),
       seasons = List.unmodifiable(seasons),
       topSongs = List.unmodifiable(topSongs),
       topArtists = List.unmodifiable(topArtists),
       topAlbums = List.unmodifiable(topAlbums),
       topPlaylists = List.unmodifiable(topPlaylists),
       qualities = List.unmodifiable(qualities),
       sources = List.unmodifiable(sources);

  final int year;
  final int listenedMs;
  final int plays;
  final int songCount;
  final int artistCount;
  final int activeDays;
  final int longestStreakDays;
  final int longestSessionMs;
  final int completedPlays;
  final int singleRepeats;
  final int quickSkips;
  final List<int> monthlyMs;
  final List<int> monthlyPlays;
  final List<int> hourlyMs;
  final List<int> hourlyPlays;
  final List<AnnualSeasonSummary> seasons;
  final List<ListeningRank> topSongs;
  final List<ListeningRank> topArtists;
  final List<ListeningRank> topAlbums;
  final List<ListeningRank> topPlaylists;
  final List<ListeningRank> qualities;
  final List<ListeningRank> sources;
  final int losslessMs;
  final int offlineMs;
  final int lateNightMs;
  final int lateNightPlays;
  final AnnualPersona persona;
  final DateTime? firstActiveDate;
  final DateTime? lastActiveDate;
  final int? peakMonth;
  final ListeningDay? peakDay;
  final int? peakHour;
  final int? latestNightHour;
  final ListeningRank? firstSongOfYear;
  final ListeningRank? mostRepeatedSong;
  final ListeningRank? lateNightTopSong;
  final ListeningRank? rediscoveredSong;
  final Map<String, String> artistTopCovers;

  bool get hasActivity => listenedMs > 0;
  double get losslessRatio => listenedMs > 0 ? (losslessMs / listenedMs).clamp(0.0, 1.0) : 0.0;
  double get offlineRatio => listenedMs > 0 ? (offlineMs / listenedMs).clamp(0.0, 1.0) : 0.0;
  double get lateNightRatio => listenedMs > 0 ? (lateNightMs / listenedMs).clamp(0.0, 1.0) : 0.0;
  double get completionRatio => plays > 0 ? (completedPlays / plays).clamp(0.0, 1.0) : 0.0;
}

class ListeningStatsService {
  ListeningStatsService({File? file, DateTime Function()? clock})
    // Keep the injected file parameter public.
    // ignore: prefer_initializing_formals
    : _file = file,
      _clock = clock ?? DateTime.now;

  static final instance = ListeningStatsService();
  File? _file;
  final DateTime Function() _clock;
  final _changes = StreamController<void>.broadcast();
  Future<void> _pending = Future.value();
  bool _loaded = false;
  int _generation = 0;
  DateTime? _startedAt;
  DateTime? _detailedSince;
  Map<String, _ListeningRow> _rows = {};
  Map<String, _SessionSlice> _sessions = {};
  Map<String, String> _covers = {};
  int _dataVersion = 0;
  final Map<ListeningPeriod, ({DateTime today, int version, ListeningReport report})>
  _reportCache = {};

  int get generation => _generation;
  Stream<void> get changes => _changes.stream;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<File> _storage() async => _file ??= File(
    '${(await getApplicationSupportDirectory()).path}/listening_stats.json',
  );

  Future<void> _load() async {
    if (_loaded) return;
    final file = await _storage();
    if (!await file.exists()) {
      _loaded = true;
      return;
    }
    final data = jsonDecode(await file.readAsString());
    if (data is! Map ||
        (data['version'] != 1 &&
            data['version'] != 2 &&
            data['version'] != 3) ||
        data['rows'] is! List) {
      throw const FormatException('Invalid listening history');
    }
    final version = data['version'] as int;
    final loaded = <String, _ListeningRow>{};
    final sessions = <String, _SessionSlice>{};
    for (final value in data['rows'] as List) {
      final raw = _ListeningRow.fromJson(value);
      if (raw.sessionId != null && raw.listenedMs > 0) {
        final sKey = '${raw.date.toIso8601String()}|${raw.sessionId!}';
        final oldSession = sessions[sKey];
        sessions[sKey] = _SessionSlice(
          date: raw.date,
          id: raw.sessionId!,
          ms: (oldSession?.ms ?? 0) + raw.listenedMs,
        );
      }
      final row = raw.withoutSession();
      final existing = loaded[row.key];
      if (existing != null) {
        if (version >= 3) {
          throw const FormatException('Duplicate listening history row');
        }
        loaded[row.key] = existing.add(row);
      } else {
        loaded[row.key] = row;
      }
    }
    final rawCovers = data['covers'];
    final covers = <String, String>{};
    if (rawCovers != null) {
      if (rawCovers is! Map) {
        throw const FormatException('Invalid listening cover metadata');
      }
      for (final entry in rawCovers.entries) {
        if (entry.key is! String || entry.value is! String) {
          throw const FormatException('Invalid listening cover entry');
        }
        final url = (entry.value as String).trim();
        if (url.isNotEmpty) covers[entry.key as String] = url;
      }
    }
    final rawSessions = data['sessions'];
    if (rawSessions != null) {
      if (rawSessions is! List) {
        throw const FormatException('Invalid listening sessions');
      }
      for (final item in rawSessions) {
        final slice = _SessionSlice.fromJson(item);
        final sKey = '${slice.date.toIso8601String()}|${slice.id}';
        final old = sessions[sKey];
        sessions[sKey] = _SessionSlice(
          date: slice.date,
          id: slice.id,
          ms: (old?.ms ?? 0) + slice.ms,
        );
      }
    }
    final started = data['startedAt'];
    final parsedStart = started is String ? DateTime.tryParse(started) : null;
    if ((started != null && parsedStart == null) ||
        (loaded.isNotEmpty && parsedStart == null)) {
      throw const FormatException('Invalid listening history start');
    }
    _rows = loaded;
    _sessions = sessions;
    _covers = covers;
    _startedAt = parsedStart?.toLocal();
    final detailed = data['detailedSince'];
    final parsedDetailed = detailed is String
        ? DateTime.tryParse(detailed)
        : null;
    if (detailed != null && parsedDetailed == null) {
      throw const FormatException('Invalid detailed listening history start');
    }
    _detailedSince = parsedDetailed?.toLocal();
    _dataVersion++;
    _reportCache.clear();
    _loaded = true;
  }

  Future<void> _save(
    Map<String, _ListeningRow> rows,
    Map<String, _SessionSlice> sessions,
    Map<String, String> covers,
    DateTime? started,
    DateTime? detailedSince,
  ) async {
    final file = await _storage();
    await file.parent.create(recursive: true);
    final payload = <String, Object?>{
      'version': 3,
      'startedAt': started?.toIso8601String(),
      if (detailedSince != null)
        'detailedSince': detailedSince.toIso8601String(),
      if (covers.isNotEmpty) 'covers': covers,
      if (sessions.isNotEmpty)
        'sessions': sessions.values.map((s) => s.toJson()).toList(),
      'rows': rows.values.map((row) => row.toJson()).toList(),
    };
    final encoded = rows.length >= 250
        ? await Isolate.run(() => jsonEncode(payload))
        : jsonEncode(payload);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(encoded, flush: true);
    await temp.rename(file.path);
    _rows = rows;
    _sessions = sessions;
    _covers = covers;
    _startedAt = started;
    _detailedSince = detailedSince;
    _dataVersion++;
    _reportCache.clear();
    _loaded = true;
  }

  /// Samples contain elapsed deltas, rather than player position or totals.
  Future<void> append(
    List<ListeningSample> samples, {
    required int generation,
  }) {
    final batch = List<ListeningSample>.of(samples);
    return _serialize(() async {
      if (generation != _generation || batch.isEmpty) return;
      await _load();
      if (generation != _generation) return;
      final next = Map<String, _ListeningRow>.of(_rows);
      final nextSessions = Map<String, _SessionSlice>.of(_sessions);
      final nextCovers = Map<String, String>.of(_covers);
      var started = _startedAt;
      var detailedSince = _detailedSince;
      var changed = false;
      for (final sample in batch) {
        final ms = sample.listenedMs < 0 ? 0 : sample.listenedMs;
        final plays = sample.plays < 0 ? 0 : sample.plays;
        final completed = sample.completedPlays < 0 ? 0 : sample.completedPlays;
        final skips = sample.quickSkips < 0 ? 0 : sample.quickSkips;
        final repeats = sample.singleRepeats < 0 ? 0 : sample.singleRepeats;
        if (sample.songKey.isEmpty ||
            (ms == 0 &&
                plays == 0 &&
                completed == 0 &&
                skips == 0 &&
                repeats == 0)) {
          continue;
        }
        final at = sample.at.toLocal();
        final day = _day(at);
        final row = _ListeningRow(
          date: day,
          songKey: sample.songKey,
          title: sample.title.trim(),
          artist: sample.artist.trim(),
          listenedMs: ms,
          plays: plays,
          source: sample.source,
          quality: sample.quality.trim().isEmpty
              ? '未确认'
              : sample.quality.trim(),
          album: sample.album.trim(),
          playlistId: _nonEmpty(sample.playlistId),
          playlistName: sample.playlistName.trim(),
          hour: sample.hour != null && sample.hour! >= 0 && sample.hour! < 24
              ? sample.hour
              : at.hour,
          requestedQuality: sample.requestedQuality.trim(),
          completedPlays: completed,
          quickSkips: skips,
          singleRepeats: repeats,
        );
        final previous = next[row.key];
        next[row.key] = previous == null ? row : previous.add(row);
        final sessionId = _nonEmpty(sample.sessionId);
        if (sessionId != null && ms > 0) {
          final sKey = '${day.toIso8601String()}|$sessionId';
          final oldSession = nextSessions[sKey];
          nextSessions[sKey] = _SessionSlice(
            date: day,
            id: sessionId,
            ms: (oldSession?.ms ?? 0) + ms,
          );
        }
        final cover = sample.coverUrl.trim();
        if (cover.isNotEmpty) {
          nextCovers[sample.songKey] = cover;
        }
        if (started == null || at.isBefore(started)) started = at;
        if (detailedSince == null || at.isBefore(detailedSince)) {
          detailedSince = at;
        }
        changed = true;
      }
      if (!changed) return;
      final compactedSessions = _compactSessions(
        nextSessions,
        _day(_clock().toLocal()),
      );
      await _save(next, compactedSessions, nextCovers, started, detailedSince);
      _changes.add(null);
    });
  }

  static Map<String, _SessionSlice> _compactSessions(
    Map<String, _SessionSlice> sessions,
    DateTime today,
  ) {
    if (sessions.length <= 250) return sessions;
    final cutoff = DateTime(today.year, today.month, today.day - 3);
    final sessionDates = <String, Set<DateTime>>{};
    for (final slice in sessions.values) {
      (sessionDates[slice.id] ??= {}).add(slice.date);
    }
    final result = <String, _SessionSlice>{};
    final oldBestByDay = <DateTime, MapEntry<String, _SessionSlice>>{};
    for (final entry in sessions.entries) {
      final slice = entry.value;
      final multiDay = (sessionDates[slice.id]?.length ?? 0) > 1;
      if (!slice.date.isBefore(cutoff) || multiDay) {
        result[entry.key] = slice;
      } else {
        final existing = oldBestByDay[slice.date];
        if (existing == null || slice.ms > existing.value.ms) {
          oldBestByDay[slice.date] = entry;
        }
      }
    }
    for (final entry in oldBestByDay.values) {
      result[entry.key] = entry.value;
    }
    return result;
  }

  Future<ListeningReport> report(
    ListeningPeriod period,
  ) => _serialize(() async {
    await _load();
    final today = _day(_clock().toLocal());
    final cached = _reportCache[period];
    if (cached != null &&
        cached.today == today &&
        cached.version == _dataVersion) {
      return cached.report;
    }
    final metadata = <String, ({String title, String artist})>{};
    final listeningDates = <String, Set<DateTime>>{};
    final playlistNames = <String, String>{};
    for (final row in _rows.values) {
      final old = metadata[row.songKey];
      metadata[row.songKey] = (
        title: _knownTitle(row.title) ? row.title : (old?.title ?? '未知歌曲'),
        artist: _knownArtist(row.artist) ? row.artist : (old?.artist ?? '未知歌手'),
      );
      if (row.listenedMs > 0 && !row.date.isAfter(today)) {
        (listeningDates[row.songKey] ??= {}).add(row.date);
      }
      if (row.playlistId != null && row.playlistName.isNotEmpty) {
        playlistNames[row.playlistId!] = row.playlistName;
      }
    }
    DateTime? start = switch (period) {
      ListeningPeriod.today => today,
      ListeningPeriod.week => DateTime(
        today.year,
        today.month,
        today.day - today.weekday + 1,
      ),
      ListeningPeriod.month => DateTime(today.year, today.month),
      ListeningPeriod.allTime => null,
    };
    if (period == ListeningPeriod.allTime) {
      for (final row in _rows.values) {
        if (!row.date.isAfter(today) &&
            (start == null || row.date.isBefore(start))) {
          start = row.date;
        }
      }
    }
    final days = <DateTime, _ListeningTotal>{};
    if (start != null) {
      for (
        var day = start;
        !day.isAfter(today);
        day = DateTime(day.year, day.month, day.day + 1)
      ) {
        days[day] = _ListeningTotal();
      }
    }
    final songs = <String, _ListeningTotal>{};
    final artists = <String, _ListeningTotal>{};
    final sources = <String, _ListeningTotal>{};
    final qualities = <String, _ListeningTotal>{};
    final hours = <String, _ListeningTotal>{};
    final albums = <String, _ListeningTotal>{};
    final albumLabels = <String, String>{};
    final albumArtists = <String, String>{};
    final albumCovers = <String, String>{};
    final playlists = <String, _ListeningTotal>{};
    final playlistCovers = <String, String>{};
    final qualityChoices = <String, _ListeningTotal>{};
    final choiceLabels = <String, String>{};
    final choiceDetails = <String, String>{};
    final sessions = <String, int>{};
    final rediscovered = <String, _ListeningTotal>{};
    final firstDates = <String, DateTime>{};
    final revisitDates = <String, Set<DateTime>>{};
    final revisitGaps = <String, int>{};
    for (final entry in listeningDates.entries) {
      final dates = entry.value.toList()..sort();
      firstDates[entry.key] = dates.first;
      for (var index = 1; index < dates.length; index++) {
        // UTC calendar dates avoid daylight-saving changes in day lengths.
        final previous = dates[index - 1];
        final current = dates[index];
        final gap = DateTime.utc(current.year, current.month, current.day)
            .difference(
              DateTime.utc(previous.year, previous.month, previous.day),
            )
            .inDays;
        if (gap >= 7 && days.containsKey(current)) {
          (revisitDates[entry.key] ??= {}).add(current);
          if (gap > (revisitGaps[entry.key] ?? 0)) {
            revisitGaps[entry.key] = gap;
          }
        }
      }
    }
    var totalMs = 0;
    var totalPlays = 0;
    var completedPlays = 0;
    var quickSkips = 0;
    var singleRepeats = 0;
    for (final row in _rows.values) {
      final daily = days[row.date];
      if (daily == null) continue;
      daily.add(row);
      totalMs += row.listenedMs;
      totalPlays += row.plays;
      completedPlays += row.completedPlays;
      quickSkips += row.quickSkips;
      singleRepeats += row.singleRepeats;
      (songs[row.songKey] ??= _ListeningTotal()).add(row);
      for (final artist in _artists(metadata[row.songKey]!.artist)) {
        (artists[artist] ??= _ListeningTotal()).add(row);
      }
      (sources[_sourceLabel(row.source)] ??= _ListeningTotal()).add(row);
      (qualities[row.quality] ??= _ListeningTotal()).add(row);
      if (row.hour != null) {
        final hour = row.hour!;
        final label =
            '${hour.toString().padLeft(2, '0')}:00–'
            '${((hour + 1) % 24).toString().padLeft(2, '0')}:00';
        (hours[label] ??= _ListeningTotal()).add(row);
      }
      if (row.album.isNotEmpty) {
        final artist = metadata[row.songKey]!.artist;
        final key = jsonEncode([row.album, artist]);
        albumLabels[key] = row.album;
        albumArtists[key] = artist;
        final cover = _covers[row.songKey];
        if (cover != null && cover.isNotEmpty && !albumCovers.containsKey(key)) {
          albumCovers[key] = cover;
        }
        (albums[key] ??= _ListeningTotal()).add(row);
      }
      if (row.playlistId != null) {
        final pid = row.playlistId!;
        final cover = _covers[row.songKey];
        if (cover != null &&
            cover.isNotEmpty &&
            !playlistCovers.containsKey(pid)) {
          playlistCovers[pid] = cover;
        }
        (playlists[pid] ??= _ListeningTotal()).add(row);
      }
      if (row.requestedQuality.isNotEmpty) {
        final key = jsonEncode([row.requestedQuality, row.quality]);
        choiceLabels[key] = row.requestedQuality;
        choiceDetails[key] = '实际音质：${row.quality}';
        (qualityChoices[key] ??= _ListeningTotal()).add(row);
      }
      if (revisitDates[row.songKey]?.contains(row.date) ?? false) {
        (rediscovered[row.songKey] ??= _ListeningTotal()).add(row);
      }
    }
    for (final slice in _sessions.values) {
      if (!days.containsKey(slice.date)) continue;
      sessions.update(
        slice.id,
        (ms) => ms + slice.ms,
        ifAbsent: () => slice.ms,
      );
    }
    final actualSongs = Map<String, _ListeningTotal>.of(songs)
      ..removeWhere((_, total) => total.ms <= 0);
    final actualArtists = Map<String, _ListeningTotal>.of(artists)
      ..removeWhere((_, total) => total.ms <= 0);
    final firstListens = _discoveryRanks(
      actualSongs.keys.where((key) => days.containsKey(firstDates[key])),
      totals: actualSongs,
      metadata: metadata,
      covers: _covers,
      order: (a, b) => firstDates[b]!.compareTo(firstDates[a]!),
      note: (key) => _dayLabel(firstDates[key]!),
    );
    final repeatedSongs = _discoveryRanks(
      actualSongs.keys.where((key) => actualSongs[key]!.plays >= 2),
      totals: actualSongs,
      metadata: metadata,
      covers: _covers,
      order: (a, b) {
        final byPlays = actualSongs[b]!.plays.compareTo(actualSongs[a]!.plays);
        return byPlays != 0
            ? byPlays
            : actualSongs[b]!.ms.compareTo(actualSongs[a]!.ms);
      },
      note: (key) => '${actualSongs[key]!.plays} 次',
    );
    final rediscoveredRanks = _discoveryRanks(
      rediscovered.keys,
      totals: rediscovered,
      metadata: metadata,
      covers: _covers,
      order: (a, b) {
        final byGap = (revisitGaps[b] ?? 0).compareTo(revisitGaps[a] ?? 0);
        return byGap != 0
            ? byGap
            : rediscovered[b]!.ms.compareTo(rediscovered[a]!.ms);
      },
      note: (key) => '间隔 ${revisitGaps[key] ?? 0} 天',
    );
    final dayList = days.entries
        .map(
          (entry) => ListeningDay(
            date: entry.key,
            listenedMs: entry.value.ms,
            plays: entry.value.plays,
          ),
        )
        .toList();
    ListeningDay? peakDay;
    for (final day in dayList) {
      if (day.listenedMs > 0 &&
          (peakDay == null || day.listenedMs > peakDay.listenedMs)) {
        peakDay = day;
      }
    }
    final comparison = _comparison(period, today);
    int? previousMs;
    int? previousPlays;
    if (comparison != null &&
        _startedAt != null &&
        !_day(_startedAt!).isAfter(comparison.end)) {
      previousMs = 0;
      previousPlays = 0;
      for (final row in _rows.values) {
        if (!row.date.isBefore(comparison.start) &&
            !row.date.isAfter(comparison.end)) {
          previousMs = previousMs! + row.listenedMs;
          previousPlays = previousPlays! + row.plays;
        }
      }
    }
    final builtReport = ListeningReport(
      startedAt: _startedAt,
      detailedSince: _detailedSince,
      listenedMs: totalMs,
      plays: totalPlays,
      songCount: actualSongs.length,
      artistCount: actualArtists.length,
      activeDays: days.values.where((day) => day.ms > 0).length,
      days: dayList,
      songs: _ranks(
        songs,
        metadata: metadata,
        covers: _covers,
        includeSongKey: true,
      ),
      artists: _ranks(artists),
      sources: _ranks(sources),
      qualities: _ranks(qualities),
      previousListenedMs: previousMs,
      previousPlays: previousPlays,
      peakDay: peakDay,
      hours: _ranks(hours),
      albums: _ranks(
        albums,
        labels: albumLabels,
        details: albumArtists,
        covers: albumCovers,
      ),
      playlists: _ranks(
        playlists,
        labels: {
          for (final key in playlists.keys) key: playlistNames[key] ?? '未命名歌单',
        },
        covers: playlistCovers,
        includeSongKey: true,
      ),
      firstListens: firstListens,
      repeatedSongs: repeatedSongs,
      rediscoveredSongs: rediscoveredRanks,
      qualityChoices: _ranks(
        qualityChoices,
        labels: choiceLabels,
        details: choiceDetails,
      ),
      completedPlays: completedPlays,
      quickSkips: quickSkips,
      singleRepeats: singleRepeats,
      longestSessionMs: sessions.values.fold(
        0,
        (longest, ms) => ms > longest ? ms : longest,
      ),
    );
    _reportCache[period] = (
      today: today,
      version: _dataVersion,
      report: builtReport,
    );
    return builtReport;
  });

  Future<List<int>> availableYears() => _serialize(() async {
    await _load();
    final today = _day(_clock().toLocal());
    final years = <int>{};
    for (final row in _rows.values) {
      if (row.listenedMs > 0 && !row.date.isAfter(today)) {
        years.add(row.date.year);
      }
    }
    if (years.isEmpty) {
      years.add(today.year);
    }
    final sorted = years.toList()..sort((a, b) => b.compareTo(a));
    return sorted;
  });

  Future<AnnualReportData> annualReport(int year) => _serialize(() async {
    await _load();
    final today = _day(_clock().toLocal());
    final metadata = <String, ({String title, String artist})>{};
    final playlistNames = <String, String>{};
    final allSongDates = <String, Set<DateTime>>{};
    for (final row in _rows.values) {
      final old = metadata[row.songKey];
      metadata[row.songKey] = (
        title: _knownTitle(row.title) ? row.title : (old?.title ?? '未知歌曲'),
        artist: _knownArtist(row.artist) ? row.artist : (old?.artist ?? '未知歌手'),
      );
      if (row.listenedMs > 0 && !row.date.isAfter(today)) {
        (allSongDates[row.songKey] ??= {}).add(row.date);
      }
      if (row.playlistId != null && row.playlistName.isNotEmpty) {
        playlistNames[row.playlistId!] = row.playlistName;
      }
    }

    final monthlyMs = List<int>.filled(12, 0);
    final monthlyPlays = List<int>.filled(12, 0);
    final hourlyMs = List<int>.filled(24, 0);
    final hourlyPlays = List<int>.filled(24, 0);

    final dailyTotals = <DateTime, _ListeningTotal>{};
    final songs = <String, _ListeningTotal>{};
    final songRepeats = <String, int>{};
    final artists = <String, _ListeningTotal>{};
    final artistTopSongMs = <String, ({int ms, String cover})>{};
    final albums = <String, _ListeningTotal>{};
    final albumLabels = <String, String>{};
    final albumArtists = <String, String>{};
    final albumCovers = <String, String>{};
    final playlists = <String, _ListeningTotal>{};
    final playlistCovers = <String, String>{};
    final qualities = <String, _ListeningTotal>{};
    final sources = <String, _ListeningTotal>{};
    final lateNightSongs = <String, _ListeningTotal>{};

    // Season buckets: 0=春(3-5), 1=夏(6-8), 2=秋(9-11), 3=冬(12,1,2)
    final seasonMs = List<int>.filled(4, 0);
    final seasonPlays = List<int>.filled(4, 0);
    final seasonSongs = List.generate(4, (_) => <String, _ListeningTotal>{});
    final seasonArtists = List.generate(4, (_) => <String, _ListeningTotal>{});

    var totalMs = 0;
    var totalPlays = 0;
    var completedPlays = 0;
    var quickSkips = 0;
    var singleRepeats = 0;
    var losslessMs = 0;
    var offlineMs = 0;
    var lateNightMs = 0;
    var lateNightPlays = 0;
    DateTime? firstActiveDate;
    DateTime? lastActiveDate;
    ({DateTime date, int hour, String songKey})? firstSongCandidate;

    for (final row in _rows.values) {
      if (row.date.year != year || row.date.isAfter(today)) continue;
      if (row.listenedMs <= 0 && row.plays <= 0) continue;

      if (row.listenedMs > 0) {
        if (firstActiveDate == null || row.date.isBefore(firstActiveDate)) {
          firstActiveDate = row.date;
        }
        if (lastActiveDate == null || row.date.isAfter(lastActiveDate)) {
          lastActiveDate = row.date;
        }
        final candidateHour = row.hour ?? 24;
        if (firstSongCandidate == null ||
            row.date.isBefore(firstSongCandidate.date) ||
            (row.date == firstSongCandidate.date &&
                candidateHour < firstSongCandidate.hour)) {
          firstSongCandidate = (
            date: row.date,
            hour: candidateHour,
            songKey: row.songKey,
          );
        }
      }

      (dailyTotals[row.date] ??= _ListeningTotal()).add(row);
      totalMs += row.listenedMs;
      totalPlays += row.plays;
      completedPlays += row.completedPlays;
      quickSkips += row.quickSkips;
      singleRepeats += row.singleRepeats;

      final mIdx = (row.date.month - 1).clamp(0, 11);
      monthlyMs[mIdx] += row.listenedMs;
      monthlyPlays[mIdx] += row.plays;

      final sIdx = switch (row.date.month) {
        3 || 4 || 5 => 0,
        6 || 7 || 8 => 1,
        9 || 10 || 11 => 2,
        _ => 3,
      };
      seasonMs[sIdx] += row.listenedMs;
      seasonPlays[sIdx] += row.plays;
      (seasonSongs[sIdx][row.songKey] ??= _ListeningTotal()).add(row);

      (songs[row.songKey] ??= _ListeningTotal()).add(row);
      if (row.singleRepeats > 0) {
        songRepeats[row.songKey] =
            (songRepeats[row.songKey] ?? 0) + row.singleRepeats;
      }

      final cover = _covers[row.songKey] ?? '';
      for (final artist in _artists(metadata[row.songKey]!.artist)) {
        (artists[artist] ??= _ListeningTotal()).add(row);
        (seasonArtists[sIdx][artist] ??= _ListeningTotal()).add(row);
        if (cover.isNotEmpty) {
          final cur = artistTopSongMs[artist];
          final songMs = songs[row.songKey]!.ms;
          if (cur == null || songMs > cur.ms) {
            artistTopSongMs[artist] = (ms: songMs, cover: cover);
          }
        }
      }

      (sources[_sourceLabel(row.source)] ??= _ListeningTotal()).add(row);
      (qualities[row.quality] ??= _ListeningTotal()).add(row);

      if (_isLosslessQualityLabel(row.quality)) {
        losslessMs += row.listenedMs;
      }
      if (row.source == ListeningSource.download ||
          row.source == ListeningSource.cache) {
        offlineMs += row.listenedMs;
      }

      if (row.hour != null && row.hour! >= 0 && row.hour! < 24) {
        final h = row.hour!;
        hourlyMs[h] += row.listenedMs;
        hourlyPlays[h] += row.plays;
        if (h < 5) {
          lateNightMs += row.listenedMs;
          lateNightPlays += row.plays;
          (lateNightSongs[row.songKey] ??= _ListeningTotal()).add(row);
        }
      }

      if (row.album.isNotEmpty) {
        final artist = metadata[row.songKey]!.artist;
        final key = jsonEncode([row.album, artist]);
        albumLabels[key] = row.album;
        albumArtists[key] = artist;
        if (cover.isNotEmpty && !albumCovers.containsKey(key)) {
          albumCovers[key] = cover;
        }
        (albums[key] ??= _ListeningTotal()).add(row);
      }

      if (row.playlistId != null) {
        final pid = row.playlistId!;
        if (cover.isNotEmpty && !playlistCovers.containsKey(pid)) {
          playlistCovers[pid] = cover;
        }
        (playlists[pid] ??= _ListeningTotal()).add(row);
      }
    }

    final sessions = <String, int>{};
    for (final slice in _sessions.values) {
      if (slice.date.year != year || slice.date.isAfter(today)) continue;
      sessions.update(
        slice.id,
        (ms) => ms + slice.ms,
        ifAbsent: () => slice.ms,
      );
    }
    final longestSessionMs = sessions.values.fold<int>(
      0,
      (longest, ms) => ms > longest ? ms : longest,
    );

    final activeDates = dailyTotals.entries
        .where((e) => e.value.ms > 0)
        .map((e) => e.key)
        .toList()
      ..sort();
    ListeningDay? peakDay;
    for (final entry in dailyTotals.entries) {
      if (entry.value.ms > 0 &&
          (peakDay == null || entry.value.ms > peakDay.listenedMs)) {
        peakDay = ListeningDay(
          date: entry.key,
          listenedMs: entry.value.ms,
          plays: entry.value.plays,
        );
      }
    }
    var longestStreak = 0;
    var currentStreak = 0;
    DateTime? prevDate;
    for (final d in activeDates) {
      if (prevDate == null) {
        currentStreak = 1;
      } else {
        final diff = DateTime.utc(d.year, d.month, d.day)
            .difference(DateTime.utc(prevDate.year, prevDate.month, prevDate.day))
            .inDays;
        currentStreak = diff == 1 ? currentStreak + 1 : 1;
      }
      if (currentStreak > longestStreak) longestStreak = currentStreak;
      prevDate = d;
    }

    int? peakMonth;
    var bestMonthMs = 0;
    for (var i = 0; i < 12; i++) {
      if (monthlyMs[i] > bestMonthMs) {
        bestMonthMs = monthlyMs[i];
        peakMonth = i + 1;
      }
    }

    int? peakHour;
    var bestHourMs = 0;
    for (var h = 0; h < 24; h++) {
      if (hourlyMs[h] > bestHourMs) {
        bestHourMs = hourlyMs[h];
        peakHour = h;
      }
    }
    int? latestNightHour;
    for (final h in const [4, 3, 2, 1, 0]) {
      if (hourlyMs[h] > 0) {
        latestNightHour = h;
        break;
      }
    }

    final topSongs = _ranks(
      songs,
      metadata: metadata,
      covers: _covers,
      includeSongKey: true,
    ).take(20).toList();
    final topArtists = _ranks(artists).take(10).toList();
    final topAlbums = _ranks(
      albums,
      labels: albumLabels,
      details: albumArtists,
      covers: albumCovers,
    ).take(6).toList();
    final topPlaylists = _ranks(
      playlists,
      labels: {
        for (final key in playlists.keys) key: playlistNames[key] ?? '未命名歌单',
      },
      covers: playlistCovers,
      includeSongKey: true,
    ).take(5).toList();
    final qualityRanks = _ranks(qualities);
    final sourceRanks = _ranks(sources);
    final lateNightTopSong = _ranks(
      lateNightSongs,
      metadata: metadata,
      covers: _covers,
      includeSongKey: true,
    ).firstOrNull;

    ListeningRank? firstSongOfYear;
    if (firstSongCandidate != null) {
      final key = firstSongCandidate.songKey;
      final total = songs[key];
      if (total != null) {
        firstSongOfYear = ListeningRank(
          label: metadata[key]?.title ?? key,
          detail: metadata[key]?.artist ?? '',
          listenedMs: total.ms,
          plays: total.plays,
          note: _dayLabel(firstSongCandidate.date),
          songKey: key,
          coverUrl: _covers[key] ?? '',
          source: _sourceFromSongKey(key),
        );
      }
    }

    ListeningRank? mostRepeatedSong;
    if (songRepeats.isNotEmpty) {
      final bestKey = songRepeats.entries
          .reduce((a, b) => a.value >= b.value ? a : b)
          .key;
      final total = songs[bestKey];
      if (total != null) {
        mostRepeatedSong = ListeningRank(
          label: metadata[bestKey]?.title ?? bestKey,
          detail: metadata[bestKey]?.artist ?? '',
          listenedMs: total.ms,
          plays: total.plays,
          note: '单曲循环 ${songRepeats[bestKey]} 次',
          songKey: bestKey,
          coverUrl: _covers[bestKey] ?? '',
          source: _sourceFromSongKey(bestKey),
        );
      }
    } else if (topSongs.isNotEmpty && topSongs.first.plays >= 2) {
      mostRepeatedSong = topSongs.first;
    }

    ListeningRank? rediscoveredSong;
    var bestGap = 0;
    String? bestGapKey;
    for (final entry in allSongDates.entries) {
      if (!songs.containsKey(entry.key)) continue;
      final dates = entry.value.toList()..sort();
      for (var i = 1; i < dates.length; i++) {
        if (dates[i].year != year) continue;
        final gap = DateTime.utc(dates[i].year, dates[i].month, dates[i].day)
            .difference(
              DateTime.utc(dates[i - 1].year, dates[i - 1].month, dates[i - 1].day),
            )
            .inDays;
        if (gap >= 14 && gap > bestGap) {
          bestGap = gap;
          bestGapKey = entry.key;
        }
      }
    }
    if (bestGapKey != null && songs[bestGapKey] != null) {
      rediscoveredSong = ListeningRank(
        label: metadata[bestGapKey]?.title ?? bestGapKey,
        detail: metadata[bestGapKey]?.artist ?? '',
        listenedMs: songs[bestGapKey]!.ms,
        plays: songs[bestGapKey]!.plays,
        note: '阔别 $bestGap 天重逢',
        songKey: bestGapKey,
        coverUrl: _covers[bestGapKey] ?? '',
        source: _sourceFromSongKey(bestGapKey),
      );
    }

    const seasonMeta = [
      (name: '春', subtitle: '万物萌芽的旋律', months: '3月 – 5月'),
      (name: '夏', subtitle: '蝉鸣与晚风的节拍', months: '6月 – 8月'),
      (name: '秋', subtitle: '微凉晚霞里的故事', months: '9月 – 11月'),
      (name: '冬', subtitle: '围炉夜话的温暖音色', months: '12月 – 2月'),
    ];
    final seasonSummaries = List.generate(4, (idx) {
      final meta = seasonMeta[idx];
      final sTopSong = _ranks(
        seasonSongs[idx],
        metadata: metadata,
        covers: _covers,
        includeSongKey: true,
      ).firstOrNull;
      final sTopArtist = _ranks(seasonArtists[idx]).firstOrNull;
      return AnnualSeasonSummary(
        index: idx,
        name: meta.name,
        subtitle: meta.subtitle,
        monthsLabel: meta.months,
        listenedMs: seasonMs[idx],
        plays: seasonPlays[idx],
        topSong: sTopSong,
        topArtist: sTopArtist,
      );
    });

    final actualSongCount = songs.values.where((v) => v.ms > 0).length;
    final actualArtistCount = artists.values.where((v) => v.ms > 0).length;
    final persona = _computeAnnualPersona(
      listenedMs: totalMs,
      plays: totalPlays,
      songCount: actualSongCount,
      artistCount: actualArtistCount,
      activeDays: activeDates.length,
      longestStreak: longestStreak,
      singleRepeats: singleRepeats,
      losslessRatio: totalMs > 0 ? losslessMs / totalMs : 0,
      lateNightRatio: totalMs > 0 ? lateNightMs / totalMs : 0,
      offlineRatio: totalMs > 0 ? offlineMs / totalMs : 0,
    );

    return AnnualReportData(
      year: year,
      listenedMs: totalMs,
      plays: totalPlays,
      songCount: actualSongCount,
      artistCount: actualArtistCount,
      activeDays: activeDates.length,
      longestStreakDays: longestStreak,
      longestSessionMs: longestSessionMs,
      completedPlays: completedPlays,
      singleRepeats: singleRepeats,
      quickSkips: quickSkips,
      monthlyMs: monthlyMs,
      monthlyPlays: monthlyPlays,
      hourlyMs: hourlyMs,
      hourlyPlays: hourlyPlays,
      seasons: seasonSummaries,
      topSongs: topSongs,
      topArtists: topArtists,
      topAlbums: topAlbums,
      topPlaylists: topPlaylists,
      qualities: qualityRanks,
      sources: sourceRanks,
      losslessMs: losslessMs,
      offlineMs: offlineMs,
      lateNightMs: lateNightMs,
      lateNightPlays: lateNightPlays,
      persona: persona,
      firstActiveDate: firstActiveDate,
      lastActiveDate: lastActiveDate,
      peakMonth: peakMonth,
      peakDay: peakDay,
      peakHour: peakHour,
      latestNightHour: latestNightHour,
      firstSongOfYear: firstSongOfYear,
      mostRepeatedSong: mostRepeatedSong,
      lateNightTopSong: lateNightTopSong,
      rediscoveredSong: rediscoveredSong,
      artistTopCovers: {
        for (final entry in artistTopSongMs.entries) entry.key: entry.value.cover,
      },
    );
  });

  static bool _isLosslessQualityLabel(String quality) {
    final lower = quality.toLowerCase();
    return lower.contains('flac') ||
        lower.contains('wav') ||
        lower.contains('hi-res') ||
        lower.contains('hires') ||
        lower.contains('无损') ||
        lower.contains('alac') ||
        lower.contains('dsd');
  }

  static AnnualPersona _computeAnnualPersona({
    required int listenedMs,
    required int plays,
    required int songCount,
    required int artistCount,
    required int activeDays,
    required int longestStreak,
    required int singleRepeats,
    required double losslessRatio,
    required double lateNightRatio,
    required double offlineRatio,
  }) {
    if (listenedMs <= 0) {
      return const AnnualPersona(
        id: 'newcomer',
        title: '声旅启程者',
        subtitle: '这一年的音乐画卷正等你落笔',
        quote: '按下播放键，每一秒都会成为未来的独家记忆。',
        tags: ['蓄势待发', '静待开篇', '声景初遇'],
      );
    }
    if (lateNightRatio >= 0.28) {
      return const AnnualPersona(
        id: 'night_owl',
        title: '深夜漫游者',
        subtitle: '零点之后，耳机是你最安静的宇宙',
        quote: '当城市沉入夜色，你用旋律和自己温柔对话。',
        tags: ['午夜电台', '情绪捕手', '星光陪伴'],
      );
    }
    if (losslessRatio >= 0.45) {
      return const AnnualPersona(
        id: 'audiophile',
        title: '无损原声鉴赏家',
        subtitle: '对细节与声场有着毫不妥协的执念',
        quote: '不是在听歌，而是在还原录音室里的每一次呼吸。',
        tags: ['Hi-Fi发烧', '细节控', '原声主义'],
      );
    }
    if (singleRepeats >= 10 || (plays >= 20 && songCount > 0 && plays / songCount >= 4.5)) {
      return const AnnualPersona(
        id: 'repeater',
        title: '单曲循环偏执狂',
        subtitle: '遇到对的旋律，就愿意反复停留在那一刻',
        quote: '好歌不怕听腻，它只是把你当时的心情又播了一遍。',
        tags: ['长情专一', '深度共鸣', '循环星人'],
      );
    }
    if (longestStreak >= 14 || activeDays >= 120) {
      return const AnnualPersona(
        id: 'devoted',
        title: '全勤律动旅人',
        subtitle: '音乐早已像呼吸一样融进你的日常',
        quote: '无论晴雨起伏，总有一段旋律稳稳接住你的每一天。',
        tags: ['每日陪伴', '节奏生活', '长跑选手'],
      );
    }
    if (artistCount >= 30 || (songCount >= 40 && artistCount >= songCount * 0.45)) {
      return const AnnualPersona(
        id: 'explorer',
        title: '跨界声景收藏家',
        subtitle: '你的歌单像一张不断扩张的世界地图',
        quote: '从不设限的耳朵，总能听见意想不到的风景。',
        tags: ['多元探索', '好奇耳朵', '宝藏猎人'],
      );
    }
    if (offlineRatio >= 0.7) {
      return const AnnualPersona(
        id: 'collector',
        title: '离线珍藏馆长',
        subtitle: '把心爱的歌装进口袋，随时随地安心聆听',
        quote: '信号会消失，但留在本机里的旋律永远不会走丢。',
        tags: ['离线收藏', '稳妥派', '私人曲库'],
      );
    }
    return const AnnualPersona(
      id: 'wanderer',
      title: '都市声景捕手',
      subtitle: '在忙碌与松弛之间，用旋律调节生活频率',
      quote: '耳机一戴，喧嚣退场，这一刻只属于你和好音乐。',
      tags: ['松弛有度', '随心而听', '生活配乐师'],
    );
  }

  /// Invalidate external batches immediately, even while an earlier write waits.
  Future<void> clear() {
    _generation++;
    return _serialize(() async {
      // An explicit deletion also recovers unreadable or malformed history.
      await _save({}, {}, {}, null, null);
      _changes.add(null);
    });
  }

  static DateTime _day(DateTime at) => DateTime(at.year, at.month, at.day);

  static String _dayLabel(DateTime date) =>
      '${date.year}/${date.month}/${date.day}';

  static String _sourceFromSongKey(String key) {
    final sep = key.indexOf('::');
    if (sep > 0) return key.substring(0, sep);
    final colon = key.indexOf(':');
    return colon > 0 ? key.substring(0, colon) : '';
  }

  static List<ListeningRank> _discoveryRanks(
    Iterable<String> keys, {
    required Map<String, _ListeningTotal> totals,
    required Map<String, ({String title, String artist})> metadata,
    required Map<String, String> covers,
    required int Function(String a, String b) order,
    required String Function(String key) note,
  }) {
    final sorted = keys.where((key) => totals[key]!.ms > 0).toList()
      ..sort(order);
    return [
      for (final key in sorted)
        ListeningRank(
          label: metadata[key]?.title ?? key,
          detail: metadata[key]?.artist ?? '',
          listenedMs: totals[key]!.ms,
          plays: totals[key]!.plays,
          note: note(key),
          songKey: key,
          coverUrl: covers[key] ?? '',
          source: _sourceFromSongKey(key),
        ),
    ];
  }

  static ({DateTime start, DateTime end})? _comparison(
    ListeningPeriod period,
    DateTime today,
  ) => switch (period) {
    ListeningPeriod.today => (
      start: DateTime(today.year, today.month, today.day - 1),
      end: DateTime(today.year, today.month, today.day - 1),
    ),
    ListeningPeriod.week => (
      start: DateTime(today.year, today.month, today.day - today.weekday - 6),
      end: DateTime(today.year, today.month, today.day - 7),
    ),
    ListeningPeriod.month => (
      start: DateTime(today.year, today.month - 1),
      end: DateTime(
        today.year,
        today.month - 1,
        today.day.clamp(1, DateTime(today.year, today.month, 0).day),
      ),
    ),
    ListeningPeriod.allTime => null,
  };

  static String? _nonEmpty(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();

  static bool _knownTitle(String value) => value.isNotEmpty && value != '未知歌曲';
  static bool _knownArtist(String value) => value.isNotEmpty && value != '未知歌手';

  static Set<String> _artists(String value) => value
      .split(RegExp(r'[,;/、&+]+'))
      .map((part) => part.trim())
      .where(_knownArtist)
      .toSet();

  static String _sourceLabel(ListeningSource source) => switch (source) {
    ListeningSource.download => '下载 / 本地',
    ListeningSource.cache => '完整缓存',
    ListeningSource.network => '网络',
    ListeningSource.unknown => '未确认',
  };

  static List<ListeningRank> _ranks(
    Map<String, _ListeningTotal> totals, {
    Map<String, ({String title, String artist})>? metadata,
    Map<String, String>? labels,
    Map<String, String>? details,
    Map<String, String>? covers,
    bool includeSongKey = false,
  }) {
    final entries = totals.entries.where((entry) => entry.value.ms > 0).toList()
      ..sort((a, b) {
        final duration = b.value.ms.compareTo(a.value.ms);
        if (duration != 0) return duration;
        final plays = b.value.plays.compareTo(a.value.plays);
        return plays != 0 ? plays : a.key.compareTo(b.key);
      });
    return entries
        .map(
          (entry) => ListeningRank(
            label:
                labels?[entry.key] ?? metadata?[entry.key]?.title ?? entry.key,
            detail: details?[entry.key] ?? metadata?[entry.key]?.artist ?? '',
            listenedMs: entry.value.ms,
            plays: entry.value.plays,
            songKey: includeSongKey ? entry.key : null,
            coverUrl: covers?[entry.key] ?? '',
            source: includeSongKey ? _sourceFromSongKey(entry.key) : '',
          ),
        )
        .toList();
  }
}

class _SessionSlice {
  const _SessionSlice({
    required this.date,
    required this.id,
    required this.ms,
  });

  final DateTime date;
  final String id;
  final int ms;

  Map<String, Object?> toJson() => {
    'd': date.toIso8601String(),
    'id': id,
    'm': ms,
  };

  factory _SessionSlice.fromJson(dynamic value) {
    if (value is! Map ||
        value['d'] is! String ||
        value['id'] is! String ||
        (value['id'] as String).isEmpty ||
        value['m'] is! int ||
        value['m'] < 0) {
      throw const FormatException('Invalid listening session');
    }
    final date = DateTime.tryParse(value['d'] as String);
    if (date == null || date.isUtc || date != ListeningStatsService._day(date)) {
      throw const FormatException('Invalid listening session date');
    }
    return _SessionSlice(
      date: date,
      id: value['id'] as String,
      ms: value['m'] as int,
    );
  }
}

class _ListeningTotal {
  int ms = 0;
  int plays = 0;
  void add(_ListeningRow row) {
    ms += row.listenedMs;
    plays += row.plays;
  }
}

class _ListeningRow {
  const _ListeningRow({
    required this.date,
    required this.songKey,
    required this.title,
    required this.artist,
    required this.listenedMs,
    required this.plays,
    required this.source,
    required this.quality,
    this.album = '',
    this.playlistId,
    this.playlistName = '',
    this.hour,
    this.requestedQuality = '',
    this.sessionId,
    this.completedPlays = 0,
    this.quickSkips = 0,
    this.singleRepeats = 0,
  });

  final DateTime date;
  final String songKey;
  final String title;
  final String artist;
  final int listenedMs;
  final int plays;
  final ListeningSource source;
  final String quality;
  final String album;
  final String? playlistId;
  final String playlistName;
  final int? hour;
  final String requestedQuality;
  final String? sessionId;
  final int completedPlays;
  final int quickSkips;
  final int singleRepeats;

  String get key => jsonEncode([
    date.toIso8601String(),
    songKey,
    source.name,
    quality,
    hour,
    album,
    playlistId,
    requestedQuality,
  ]);

  _ListeningRow withoutSession() => sessionId == null
      ? this
      : _ListeningRow(
          date: date,
          songKey: songKey,
          title: title,
          artist: artist,
          listenedMs: listenedMs,
          plays: plays,
          source: source,
          quality: quality,
          album: album,
          playlistId: playlistId,
          playlistName: playlistName,
          hour: hour,
          requestedQuality: requestedQuality,
          completedPlays: completedPlays,
          quickSkips: quickSkips,
          singleRepeats: singleRepeats,
        );

  _ListeningRow add(_ListeningRow other) => _ListeningRow(
    date: date,
    songKey: songKey,
    title: ListeningStatsService._knownTitle(other.title) ? other.title : title,
    artist: ListeningStatsService._knownArtist(other.artist)
        ? other.artist
        : artist,
    listenedMs: listenedMs + other.listenedMs,
    plays: plays + other.plays,
    source: source,
    quality: quality,
    album: other.album.isNotEmpty ? other.album : album,
    playlistId: playlistId,
    playlistName: other.playlistName.isNotEmpty
        ? other.playlistName
        : playlistName,
    hour: hour,
    requestedQuality: requestedQuality,
    completedPlays: completedPlays + other.completedPlays,
    quickSkips: quickSkips + other.quickSkips,
    singleRepeats: singleRepeats + other.singleRepeats,
  );

  Map<String, Object?> toJson() => {
    'date': date.toIso8601String(),
    'songKey': songKey,
    'title': title,
    'artist': artist,
    'listenedMs': listenedMs,
    'plays': plays,
    'source': source.name,
    'quality': quality,
    if (album.isNotEmpty) 'album': album,
    if (playlistId != null) 'playlistId': playlistId,
    if (playlistName.isNotEmpty) 'playlistName': playlistName,
    if (hour != null) 'hour': hour,
    if (requestedQuality.isNotEmpty) 'requestedQuality': requestedQuality,
    if (completedPlays > 0) 'completedPlays': completedPlays,
    if (quickSkips > 0) 'quickSkips': quickSkips,
    if (singleRepeats > 0) 'singleRepeats': singleRepeats,
  };

  factory _ListeningRow.fromJson(dynamic value) {
    if (value is! Map ||
        value['date'] is! String ||
        value['songKey'] is! String ||
        (value['songKey'] as String).isEmpty ||
        value['title'] is! String ||
        value['artist'] is! String ||
        value['listenedMs'] is! int ||
        value['plays'] is! int ||
        value['listenedMs'] < 0 ||
        value['plays'] < 0 ||
        value['quality'] is! String ||
        (value['quality'] as String).isEmpty) {
      throw const FormatException('Invalid listening history row');
    }
    for (final key in ['album', 'playlistName', 'requestedQuality']) {
      if (value[key] != null && value[key] is! String) {
        throw const FormatException('Invalid detailed listening metadata');
      }
    }
    for (final key in ['playlistId', 'sessionId']) {
      if (value[key] != null &&
          (value[key] is! String || (value[key] as String).isEmpty)) {
        throw const FormatException('Invalid detailed listening identifier');
      }
    }
    for (final key in ['completedPlays', 'quickSkips', 'singleRepeats']) {
      if (value[key] != null && (value[key] is! int || value[key] < 0)) {
        throw const FormatException('Invalid listening event count');
      }
    }
    if ((value['hour'] != null &&
            (value['hour'] is! int ||
                value['hour'] < 0 ||
                value['hour'] > 23)) ||
        (value['listenedMs'] == 0 &&
            value['plays'] == 0 &&
            (value['completedPlays'] ?? 0) == 0 &&
            (value['quickSkips'] ?? 0) == 0 &&
            (value['singleRepeats'] ?? 0) == 0)) {
      throw const FormatException('Invalid detailed listening row');
    }
    final date = DateTime.tryParse(value['date'] as String);
    final source = ListeningSource.values
        .where((item) => item.name == value['source'])
        .firstOrNull;
    if (date == null ||
        date.isUtc ||
        date != ListeningStatsService._day(date) ||
        source == null) {
      throw const FormatException('Invalid listening history day or source');
    }
    return _ListeningRow(
      date: date,
      songKey: value['songKey'] as String,
      title: value['title'] as String,
      artist: value['artist'] as String,
      listenedMs: value['listenedMs'] as int,
      plays: value['plays'] as int,
      source: source,
      quality: value['quality'] as String,
      album: value['album'] as String? ?? '',
      playlistId: value['playlistId'] as String?,
      playlistName: value['playlistName'] as String? ?? '',
      hour: value['hour'] as int?,
      requestedQuality: value['requestedQuality'] as String? ?? '',
      sessionId: value['sessionId'] as String?,
      completedPlays: value['completedPlays'] as int? ?? 0,
      quickSkips: value['quickSkips'] as int? ?? 0,
      singleRepeats: value['singleRepeats'] as int? ?? 0,
    );
  }
}
