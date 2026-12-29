import 'dart:convert';
import 'dart:io';

import 'package:dmusic_app/services/listening_stats_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late File file;
  late ListeningStatsService service;
  final now = DateTime(2026, 12, 6, 12);

  ListeningSample sample({
    DateTime? at,
    String key = 'qq:1',
    String title = 'Song',
    String artist = 'Alice',
    int ms = 1000,
    int plays = 1,
    ListeningSource source = ListeningSource.network,
    String quality = '320k',
    String album = '',
    String? playlistId,
    String playlistName = '',
    int? hour,
    String requestedQuality = '',
    String? sessionId,
    int completedPlays = 0,
    int quickSkips = 0,
    int singleRepeats = 0,
  }) => ListeningSample(
    at: at ?? now,
    songKey: key,
    title: title,
    artist: artist,
    listenedMs: ms,
    plays: plays,
    source: source,
    quality: quality,
    album: album,
    playlistId: playlistId,
    playlistName: playlistName,
    hour: hour,
    requestedQuality: requestedQuality,
    sessionId: sessionId,
    completedPlays: completedPlays,
    quickSkips: quickSkips,
    singleRepeats: singleRepeats,
  );

  Future<void> record(List<ListeningSample> samples) =>
      service.append(samples, generation: service.generation);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('listening_stats_test_');
    file = File('${directory.path}/stats.json');
    service = ListeningStatsService(file: file, clock: () => now);
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('empty reports have zero totals and calendar day slots', () async {
    final today = await service.report(ListeningPeriod.today);
    expect(today.listenedMs, 0);
    expect(today.plays, 0);
    expect(today.songCount, 0);
    expect(today.artistCount, 0);
    expect(today.activeDays, 0);
    expect(today.startedAt, isNull);
    expect(today.days.single.date, DateTime(2026, 12, 6));
    expect(today.days.single.listenedMs, 0);
    final week = await service.report(ListeningPeriod.week);
    expect(week.days.length, 7);
    expect(week.days.first.date, DateTime(2026, 11, 30));
    expect((await service.report(ListeningPeriod.month)).days.length, 6);
    expect((await service.report(ListeningPeriod.allTime)).days, isEmpty);
    expect(await file.exists(), isFalse);
  });

  test(
    'calendar boundaries exclude previous days and fill silent days',
    () async {
      await record([
        sample(at: DateTime(2026, 11, 29, 23, 59), ms: 100),
        sample(at: DateTime(2026, 11, 30), ms: 200),
        sample(at: DateTime(2026, 12, 1), ms: 300),
        sample(ms: 400),
      ]);
      expect((await service.report(ListeningPeriod.today)).listenedMs, 400);
      final week = await service.report(ListeningPeriod.week);
      expect(week.listenedMs, 900);
      expect(week.activeDays, 3);
      expect(week.days.map((day) => day.listenedMs), [
        200,
        300,
        0,
        0,
        0,
        0,
        400,
      ]);
      expect((await service.report(ListeningPeriod.month)).listenedMs, 700);
      final all = await service.report(ListeningPeriod.allTime);
      expect(all.days.length, 8);
      expect(all.startedAt, DateTime(2026, 11, 29, 23, 59));
    },
  );

  test('exact recording keys stay separate and repeated keys merge', () async {
    await record([
      sample(key: 'qq:1', ms: 1000),
      sample(key: 'netease:1', ms: 2000),
      sample(key: 'qq:live', title: 'Song (Live)', ms: 3000),
      sample(key: 'qq:1', ms: 4000, plays: 0),
    ]);
    final report = await service.report(ListeningPeriod.today);
    expect(report.songCount, 3);
    expect(report.plays, 3);
    expect(report.listenedMs, 10000);
    expect(report.songs.map((row) => row.listenedMs), [5000, 3000, 2000]);
    expect(report.songs.first.plays, 1);
  });

  test('rankings use actual durations, routes and qualities', () async {
    await record([
      sample(
        key: 'a',
        artist: 'Alice / Bob',
        ms: 9000,
        plays: 1,
        source: ListeningSource.cache,
        quality: 'FLAC',
      ),
      sample(
        key: 'b',
        artist: 'Alice',
        ms: 2000,
        plays: 5,
        source: ListeningSource.download,
        quality: '128k',
      ),
      sample(
        key: 'c',
        artist: 'Bob & Cara',
        ms: 1000,
        plays: 0,
        source: ListeningSource.network,
        quality: '128k',
      ),
      sample(
        key: 'd',
        artist: '未知歌手',
        ms: 500,
        source: ListeningSource.unknown,
        quality: '',
      ),
    ]);
    final report = await service.report(ListeningPeriod.allTime);
    expect(report.artistCount, 3);
    expect(report.artists.map((row) => row.label), ['Alice', 'Bob', 'Cara']);
    expect(report.artists.map((row) => row.listenedMs), [11000, 10000, 1000]);
    expect(report.sources.map((row) => row.listenedMs), [
      9000,
      2000,
      1000,
      500,
    ]);
    expect(report.sources.first.label, '完整缓存');
    expect(report.qualities.map((row) => row.listenedMs), [9000, 3000, 500]);
    expect(report.qualities.last.label, '未确认');
  });

  test('known metadata survives empty updates and persisted reload', () async {
    await record([sample(artist: 'Alice / Bob', ms: 500)]);
    await record([sample(title: '', artist: '未知歌手', quality: '', ms: 100)]);
    service = ListeningStatsService(file: file, clock: () => now);
    final report = await service.report(ListeningPeriod.today);
    expect(report.songs.single.label, 'Song');
    expect(report.songs.single.detail, 'Alice / Bob');
    expect(report.songCount, 1);
    expect(report.artistCount, 2);
    expect(report.listenedMs, 600);
    expect(report.plays, 2);
    expect(jsonDecode(await file.readAsString()), isA<Map>());
    expect(await File('${file.path}.tmp').exists(), isFalse);
  });

  test(
    'zero and negative measurements do not inflate effective counts',
    () async {
      await record([
        sample(key: 'zero', ms: 0, plays: 0),
        sample(key: 'negative', ms: -200, plays: -1),
        sample(key: 'real', ms: 250, plays: 0),
      ]);
      final report = await service.report(ListeningPeriod.today);
      expect(report.songCount, 1);
      expect(report.listenedMs, 250);
      expect(report.plays, 0);
      expect(report.activeDays, 1);
    },
  );

  test(
    'clear invalidates queued old batches immediately and survives reload',
    () async {
      final oldGeneration = service.generation;
      final beforeClear = service.append([
        sample(ms: 300),
      ], generation: oldGeneration);
      final clearing = service.clear();
      expect(service.generation, oldGeneration + 1);
      final stale = service.append([
        sample(ms: 900),
      ], generation: oldGeneration);
      final fresh = service.append([
        sample(ms: 200),
      ], generation: service.generation);
      await Future.wait([beforeClear, clearing, stale, fresh]);
      final report = await service.report(ListeningPeriod.allTime);
      expect(report.listenedMs, 200);
      service = ListeningStatsService(file: file, clock: () => now);
      expect((await service.report(ListeningPeriod.allTime)).listenedMs, 200);
      await service.clear();
      service = ListeningStatsService(file: file, clock: () => now);
      expect((await service.report(ListeningPeriod.allTime)).startedAt, isNull);
    },
  );

  test(
    'malformed storage is surfaced and never silently overwritten',
    () async {
      const broken = '{not valid json';
      await file.writeAsString(broken);
      await expectLater(
        service.report(ListeningPeriod.today),
        throwsFormatException,
      );
      await expectLater(record([sample()]), throwsFormatException);
      expect(await file.readAsString(), broken);
      await service.clear();
      expect((await service.report(ListeningPeriod.today)).listenedMs, 0);
      await record([sample()]);
      expect((await service.report(ListeningPeriod.today)).listenedMs, 1000);
    },
  );

  test(
    'malformed rows are rejected rather than erasing unrecognized data',
    () async {
      const broken = '{"version":1,"startedAt":null,"rows":[{}]}';
      await file.writeAsString(broken);
      await expectLater(
        service.report(ListeningPeriod.today),
        throwsFormatException,
      );
      expect(await file.readAsString(), broken);
    },
  );

  test('successful mutations notify listeners', () async {
    var events = 0;
    final subscription = service.changes.listen((_) => events++);
    await record([sample()]);
    await service.clear();
    await Future<void>.delayed(Duration.zero);
    expect(events, 2);
    await subscription.cancel();
  });

  test('v1 history survives richer rows and clear resets coverage', () async {
    await file.writeAsString(
      jsonEncode({
        'version': 1,
        'startedAt': DateTime(2026, 11, 29, 12).toIso8601String(),
        'rows': [
          {
            'date': DateTime(2026, 11, 29).toIso8601String(),
            'songKey': 'old',
            'title': 'Old',
            'artist': 'Alice',
            'listenedMs': 3000,
            'plays': 1,
            'source': 'network',
            'quality': '320k',
          },
        ],
      }),
    );
    var report = await service.report(ListeningPeriod.allTime);
    expect(report.listenedMs, 3000);
    expect(report.detailedSince, isNull);
    expect(report.hours, isEmpty);
    await record([sample(ms: 500, album: 'Album', sessionId: 'session')]);
    service = ListeningStatsService(file: file, clock: () => now);
    report = await service.report(ListeningPeriod.allTime);
    expect(report.listenedMs, 3500);
    expect(report.detailedSince, now);
    expect(report.hours.single.listenedMs, 500);
    expect(report.albums.single.label, 'Album');
    expect(report.longestSessionMs, 500);
    await service.clear();
    service = ListeningStatsService(file: file, clock: () => now);
    expect(
      (await service.report(ListeningPeriod.allTime)).detailedSince,
      isNull,
    );
  });

  test(
    'richer dimensions, sessions and event-only rows survive reload',
    () async {
      await record([
        sample(at: DateTime(2026, 12, 5, 22), ms: 500, sessionId: 'same'),
        sample(
          ms: 1000,
          album: 'Album',
          playlistId: 'one',
          playlistName: 'Mix',
          hour: 22,
          requestedQuality: '256k',
          sessionId: 'same',
        ),
        sample(
          ms: 2000,
          album: 'Album',
          playlistId: 'two',
          playlistName: 'Mix',
          hour: 23,
          requestedQuality: '128k',
          sessionId: 'same',
          quality: '',
        ),
        sample(
          ms: 3000,
          playlistId: 'one',
          playlistName: 'Renamed',
          hour: 22,
          requestedQuality: '256k',
          sessionId: 'other',
        ),
        sample(
          key: 'skip',
          ms: 0,
          plays: 0,
          completedPlays: 1,
          quickSkips: 2,
          singleRepeats: 3,
          sessionId: 'other',
        ),
      ]);
      service = ListeningStatsService(file: file, clock: () => now);
      final today = await service.report(ListeningPeriod.today);
      expect(today.listenedMs, 6000);
      expect(today.songCount, 1);
      expect(today.hours.map((row) => row.listenedMs), [4000, 2000]);
      expect(today.hours.first.label, '22:00–23:00');
      expect(today.playlists.map((row) => row.listenedMs), [4000, 2000]);
      expect(today.playlists.first.label, 'Renamed');
      expect(today.albums.single.listenedMs, 3000);
      expect(today.qualityChoices.map((row) => row.label), ['256k', '128k']);
      expect(today.qualityChoices.last.detail, contains('未确认'));
      expect(today.longestSessionMs, 3000);
      expect(
        (await service.report(ListeningPeriod.allTime)).longestSessionMs,
        3500,
      );
      expect(today.completedPlays, 1);
      expect(today.quickSkips, 2);
      expect(today.singleRepeats, 3);
      expect(today.songs.single.plays, 3);
      expect(today.peakDay?.date, DateTime(2026, 12, 6));
    },
  );

  test('events alone do not create listening activity or discovery', () async {
    await record([sample(ms: 0, plays: 0, quickSkips: 1)]);
    service = ListeningStatsService(file: file, clock: () => now);
    final report = await service.report(ListeningPeriod.today);
    expect(report.quickSkips, 1);
    expect(report.activeDays, 0);
    expect(report.songCount, 0);
    expect(report.artistCount, 0);
    expect(report.hours, isEmpty);
    expect(report.firstListens, isEmpty);
    expect(report.peakDay, isNull);
  });

  test(
    'first listens and rediscoveries use actual local listening dates',
    () async {
      await record([
        sample(key: 'back', at: DateTime(2026, 11, 29, 23, 59)),
        sample(key: 'recent', at: DateTime(2026, 11, 30)),
        sample(key: 'back', ms: 2000, plays: 2),
        sample(key: 'recent'),
        sample(key: 'new', plays: 2),
        sample(key: 'skip', ms: 0, plays: 0, quickSkips: 1),
      ]);
      final today = await service.report(ListeningPeriod.today);
      expect(today.firstListens.map((row) => row.label), ['Song']);
      expect(today.firstListens.single.plays, 2);
      expect(today.repeatedSongs.length, 2);
      expect(today.rediscoveredSongs.length, 1);
      expect(today.rediscoveredSongs.single.listenedMs, 2000);
      expect(
        (await service.report(ListeningPeriod.week)).firstListens.length,
        2,
      );
      expect(
        (await service.report(ListeningPeriod.allTime)).firstListens.length,
        3,
      );
    },
  );

  test(
    'comparison uses equal elapsed calendar days and recording coverage',
    () async {
      await record([
        sample(at: DateTime(2026, 11, 1), ms: 100),
        sample(at: DateTime(2026, 11, 6), ms: 200),
        sample(at: DateTime(2026, 11, 7), ms: 400),
        sample(at: DateTime(2026, 11, 29), ms: 800),
        sample(at: DateTime(2026, 12, 5), ms: 1600),
        sample(ms: 3200),
      ]);
      expect(
        (await service.report(ListeningPeriod.today)).previousListenedMs,
        1600,
      );
      expect(
        (await service.report(ListeningPeriod.week)).previousListenedMs,
        800,
      );
      expect(
        (await service.report(ListeningPeriod.month)).previousListenedMs,
        300,
      );
      expect((await service.report(ListeningPeriod.month)).previousPlays, 2);
      expect(
        (await service.report(ListeningPeriod.allTime)).previousPlays,
        isNull,
      );
      await service.clear();
      await record([sample()]);
      expect(
        (await service.report(ListeningPeriod.today)).previousListenedMs,
        isNull,
      );
      await record([sample(at: DateTime(2026, 11, 1))]);
      expect(
        (await service.report(ListeningPeriod.today)).previousListenedMs,
        0,
      );
      expect((await service.report(ListeningPeriod.today)).previousPlays, 0);
    },
  );

  test('month comparison clamps to preceding month length', () async {
    service = ListeningStatsService(
      file: file,
      clock: () => DateTime(2027, 3, 31),
    );
    await record([
      sample(at: DateTime(2027, 2, 28), ms: 100),
      sample(at: DateTime(2027, 3, 1), ms: 200),
    ]);
    final report = await service.report(ListeningPeriod.month);
    expect(report.previousListenedMs, 100);
    expect(report.previousPlays, 1);
  });

  test(
    'same album names and quality requests retain distinct rankings',
    () async {
      await record([
        sample(
          key: 'a',
          artist: 'Alice',
          album: 'Greatest Hits',
          ms: 1000,
          requestedQuality: '256k',
          quality: '320k',
        ),
        sample(
          key: 'b',
          artist: 'Bob',
          album: 'Greatest Hits',
          ms: 2000,
          requestedQuality: '256k',
          quality: '128k',
        ),
        sample(
          key: 'a',
          artist: 'Alice',
          album: 'Greatest Hits',
          ms: 3000,
          requestedQuality: '256k',
          quality: '320k',
        ),
      ]);
      final report = await service.report(ListeningPeriod.today);
      expect(report.albums.length, 2);
      expect(report.albums.map((rank) => rank.label), [
        'Greatest Hits',
        'Greatest Hits',
      ]);
      expect(report.albums.map((rank) => rank.detail), ['Alice', 'Bob']);
      expect(report.albums.map((rank) => rank.listenedMs), [4000, 2000]);
      expect(report.qualityChoices.map((rank) => rank.label), ['256k', '256k']);
      expect(report.qualityChoices.map((rank) => rank.listenedMs), [
        4000,
        2000,
      ]);
    },
  );

  test('discovery lists use fixed ordering and carry notes', () async {
    await record([
      sample(at: DateTime(2026, 11, 20), key: 'a', title: 'A', ms: 1000),
      sample(at: DateTime(2026, 12, 1), key: 'a', title: 'A', ms: 1000),
      sample(
        at: DateTime(2026, 12, 4),
        key: 'b',
        title: 'B',
        ms: 2000,
        plays: 3,
      ),
      sample(at: DateTime(2026, 12, 6), key: 'c', title: 'C', ms: 3000),
    ]);
    final report = await service.report(ListeningPeriod.allTime);

    expect(report.firstListens.map((row) => row.label), ['C', 'B', 'A']);
    expect(report.firstListens.first.note, '2026/12/6');
    expect(report.repeatedSongs.map((row) => row.label), ['B', 'A']);
    expect(report.repeatedSongs.first.note, '3 次');
    expect(report.rediscoveredSongs.map((row) => row.label), ['A']);
    expect(report.rediscoveredSongs.single.note, '间隔 11 天');
  });

  test('rediscovery gaps and ordering only use the selected period', () async {
    await record([
      sample(at: DateTime(2026, 8, 1), key: 'a', title: 'A'),
      sample(at: DateTime(2026, 11, 1), key: 'a', title: 'A'),
      sample(at: DateTime(2026, 11, 29), key: 'a', title: 'A'),
      sample(key: 'a', title: 'A'),
      sample(at: DateTime(2026, 11, 26), key: 'b', title: 'B'),
      sample(key: 'b', title: 'B'),
    ]);

    for (final period in [
      ListeningPeriod.today,
      ListeningPeriod.week,
      ListeningPeriod.month,
    ]) {
      final report = await service.report(period);
      expect(report.rediscoveredSongs.map((row) => row.label), ['B', 'A']);
      expect(report.rediscoveredSongs.map((row) => row.note), [
        '间隔 10 天',
        '间隔 7 天',
      ]);
    }
    final all = await service.report(ListeningPeriod.allTime);
    expect(all.rediscoveredSongs.map((row) => row.label), ['A', 'B']);
    expect(all.rediscoveredSongs.first.note, '间隔 92 天');
  });

  test(
    'multiple rediscoveries use the largest gap within the period',
    () async {
      service = ListeningStatsService(
        file: file,
        clock: () => DateTime(2026, 12, 24),
      );
      await record([
        sample(at: DateTime(2026, 10, 1)),
        sample(at: DateTime(2026, 11, 1)),
        sample(at: DateTime(2026, 12, 1)),
        sample(at: DateTime(2026, 12, 10)),
        sample(at: DateTime(2026, 12, 17)),
        sample(at: DateTime(2026, 12, 24)),
      ]);

      final month = await service.report(ListeningPeriod.month);
      expect(month.rediscoveredSongs.single.note, '间隔 30 天');
      expect(month.rediscoveredSongs.single.listenedMs, 4000);
      final week = await service.report(ListeningPeriod.week);
      expect(week.rediscoveredSongs.single.note, '间隔 7 天');
      expect(week.rediscoveredSongs.single.listenedMs, 1000);
    },
  );

  test(
    'migrates v2 sessionId rows into compacted v3 storage preserving longestSessionMs',
    () async {
      await file.writeAsString(
        jsonEncode({
          'version': 2,
          'startedAt': DateTime(2026, 12, 6).toIso8601String(),
          'detailedSince': DateTime(2026, 12, 6).toIso8601String(),
          'rows': [
            {
              'date': DateTime(2026, 12, 6).toIso8601String(),
              'songKey': 'qq:1',
              'title': 'Song 1',
              'artist': 'Alice',
              'listenedMs': 120000,
              'plays': 1,
              'source': 'network',
              'quality': '320k',
              'sessionId': 'sess-1',
            },
            {
              'date': DateTime(2026, 12, 6).toIso8601String(),
              'songKey': 'qq:2',
              'title': 'Song 2',
              'artist': 'Bob',
              'listenedMs': 180000,
              'plays': 1,
              'source': 'network',
              'quality': '320k',
              'sessionId': 'sess-1',
            },
          ],
        }),
      );

      final before = await service.report(ListeningPeriod.today);
      expect(before.longestSessionMs, 300000);

      await record([
        sample(
          at: DateTime(2026, 12, 6, 12),
          key: 'qq:1',
          title: 'Song 1',
          artist: 'Alice',
          ms: 5000,
          plays: 0,
          sessionId: 'sess-1',
        ),
      ]);

      final after = await service.report(ListeningPeriod.today);
      expect(after.longestSessionMs, 305000);

      final stored = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect(stored['version'], 3);
      expect(stored['sessions'], isList);
      final sessions = stored['sessions'] as List;
      expect(sessions.any((s) => s['id'] == 'sess-1' && s['m'] == 305000), isTrue);
      final rows = stored['rows'] as List;
      for (final row in rows) {
        expect((row as Map).containsKey('sessionId'), isFalse);
      }
    },
  );

  test('propagates coverUrl, songKey, and source onto ranked songs', () async {
    await record([
      ListeningSample(
        at: now,
        songKey: 'download::local_1',
        title: '本地无损',
        artist: '陈奕迅',
        coverUrl: 'https://example.com/eason.jpg',
        listenedMs: 180000,
        plays: 1,
        source: ListeningSource.download,
        quality: 'FLAC 无损',
      ),
    ]);

    final report = await service.report(ListeningPeriod.today);
    final top = report.songs.single;
    expect(top.songKey, 'download::local_1');
    expect(top.coverUrl, 'https://example.com/eason.jpg');
    expect(top.source, 'download');
  });
}
