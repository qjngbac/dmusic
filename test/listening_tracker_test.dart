import 'package:dmusic_app/services/listening_stats_service.dart';
import 'package:dmusic_app/services/listening_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime now;
  late Duration elapsed;
  late int generation;
  late List<ListeningSample> saved;
  late ListeningTracker tracker;

  setUp(() {
    now = DateTime(2026, 12, 6, 12);
    elapsed = Duration.zero;
    generation = 0;
    saved = [];
    tracker = ListeningTracker(
      clock: () => now,
      elapsed: () => elapsed,
      generation: () => generation,
      append: (samples, int ticket) async {
        if (ticket == generation) saved.addAll(samples);
      },
    );
    tracker.begin('track::original', '歌曲', '歌手');
  });

  void observe(
    int position, {
    int after = 0,
    double rate = 1,
    int duration = 180000,
  }) {
    final delay = Duration(milliseconds: after);
    now = now.add(delay);
    elapsed += delay;
    tracker.observe(
      position: Duration(milliseconds: position),
      duration: Duration(milliseconds: duration),
      rate: rate,
      source: ListeningSource.cache,
      quality: 'MP3 320k',
    );
  }

  int time() => saved.fold(0, (sum, sample) => sum + sample.listenedMs);
  int plays() => saved.fold(0, (sum, sample) => sum + sample.plays);

  test(
    'counts verified wall time at double speed and never counts a seek',
    () async {
      observe(0, rate: 2);
      observe(1000, after: 500, rate: 2);
      observe(1000, after: 500, rate: 2); // buffered
      observe(92000, after: 500, rate: 2); // progress discontinuity
      observe(93000, after: 500, rate: 2);
      tracker.breakProgress(); // explicit seek or pause
      observe(94500, after: 1800, rate: 2);
      await tracker.flush();

      expect(time(), 1000);
      expect(plays(), 0);
    },
  );

  test(
    'short-track threshold, resume, and explicit replay count separately',
    () async {
      observe(0, duration: 4000);
      observe(2000, after: 2000, duration: 4000);
      tracker.breakProgress();
      tracker.begin('track::original', '歌曲', '歌手', continuing: true);
      observe(2000, after: 1200, duration: 4000);
      observe(3900, after: 1900, duration: 4000);
      await tracker.flush();
      expect(time(), 3900);
      expect(plays(), 1);

      tracker.begin('track::original', '歌曲', '歌手');
      observe(0, duration: 4000);
      observe(2100, after: 2100, duration: 4000);
      await tracker.flush();
      expect(plays(), 2);
    },
  );

  test(
    'splits midnight accurately and drops unflushed pre-clear time',
    () async {
      now = DateTime(2026, 12, 6, 23, 59, 59, 500);
      observe(0);
      observe(1000, after: 1000);
      await tracker.flush();
      expect(saved.map((sample) => sample.at.day), [6, 7]);
      expect(saved.map((sample) => sample.listenedMs), [500, 500]);

      observe(2000, after: 1000);
      saved.clear();
      generation++;
      observe(3000, after: 1000);
      observe(4000, after: 1000);
      await tracker.flush();
      expect(time(), 1000);
    },
  );

  test('attributes listening to each hour and its active playlist', () async {
    now = DateTime(2026, 12, 6, 21, 59, 59, 500);
    tracker.begin(
      'track::original',
      '歌曲',
      '歌手',
      album: '专辑',
      playlistId: 'evening',
      playlistName: '晚间歌单',
    );
    for (final position in [0, 1000]) {
      now = now.add(Duration(milliseconds: position));
      elapsed += Duration(milliseconds: position);
      tracker.observe(
        position: Duration(milliseconds: position),
        duration: const Duration(minutes: 3),
        rate: 1,
        source: ListeningSource.network,
        quality: '320k',
        requestedQuality: '256k',
      );
    }
    await tracker.flush();

    expect(saved.map((sample) => sample.hour), [21, 22]);
    expect(saved.map((sample) => sample.listenedMs), [500, 500]);
    for (final sample in saved) {
      expect(sample.album, '专辑');
      expect(sample.playlistId, 'evening');
      expect(sample.playlistName, '晚间歌单');
      expect(sample.requestedQuality, '256k');
    }
  });

  test('shares a listening session across songs and short gaps only', () async {
    observe(0);
    observe(1000, after: 1000);
    tracker.begin('other', '另一首', '歌手');
    observe(0, after: 599999);
    observe(1000, after: 1000);
    tracker.breakProgress();
    observe(1000, after: 600001);
    observe(2000, after: 1000);
    await tracker.flush();

    expect(saved.map((s) => s.listenedMs), [1000, 1000, 1000]);
    expect(saved[0].sessionId, isNotNull);
    expect(saved[1].sessionId, saved[0].sessionId);
    expect(saved[2].sessionId, isNot(saved[1].sessionId));
  });

  test('only records a natural finish once and a loop once it plays', () async {
    observe(0, duration: 4000);
    observe(4000, after: 4000, duration: 4000);
    expect(tracker.markNaturalCompletion(), isTrue);
    expect(tracker.markNaturalCompletion(), isFalse);
    tracker.begin('track::original', '歌曲', '歌手', singleRepeat: true);
    observe(0, duration: 4000);
    await tracker.flush();
    expect(saved.fold(0, (sum, s) => sum + s.singleRepeats), 0);

    observe(1000, after: 1000, duration: 4000);
    tracker.markUserSeek();
    observe(3000, duration: 4000);
    observe(4000, after: 1000, duration: 4000);
    expect(tracker.markNaturalCompletion(), isFalse);
    tracker.markManualSkip();
    await tracker.flush();
    expect(saved.fold(0, (sum, s) => sum + s.completedPlays), 1);
    expect(saved.fold(0, (sum, s) => sum + s.singleRepeats), 1);
    expect(saved.fold(0, (sum, s) => sum + s.quickSkips), 0);
  });

  test(
    'quick skip requires real listening and less than ten seconds',
    () async {
      tracker.markManualSkip();
      tracker.begin('short', '短', '歌手');
      observe(0);
      observe(1000, after: 1000);
      tracker.markManualSkip();
      tracker.markManualSkip();
      tracker.begin('failed', '失败', '歌手');
      observe(0);
      observe(1000, after: 1000);
      tracker.abandonPlayback();
      tracker.markManualSkip();
      tracker.begin('long', '长', '歌手');
      observe(0);
      observe(5000, after: 5000);
      observe(10000, after: 5000);
      tracker.markManualSkip();
      await tracker.flush();

      expect(saved.where((s) => s.quickSkips > 0).map((s) => s.songKey), [
        'short',
      ]);
      expect(saved.fold(0, (sum, s) => sum + s.quickSkips), 1);
    },
  );

  test('a restored or cleared play has no reliable skip history', () async {
    tracker.begin('restored', '恢复', '歌手', startedMidTrack: true);
    observe(50000);
    observe(51000, after: 1000);
    tracker.markManualSkip();
    await tracker.flush();

    tracker.begin('ongoing', '正在播放', '歌手');
    observe(0);
    observe(1000, after: 1000);
    generation++;
    observe(2000, after: 1000);
    observe(3000, after: 1000);
    tracker.markManualSkip();
    await tracker.flush();

    expect(saved.fold(0, (sum, s) => sum + s.quickSkips), 0);
  });

  test(
    'allows minor seeks when at least 70% of track is listened continuously',
    () async {
      tracker.begin('track::seek_ok', '续航好歌', '歌手');
      var pos = 0;
      observe(pos, duration: 100000);
      for (var i = 0; i < 18; i++) {
        pos += 4000;
        observe(pos, after: 4000, duration: 100000);
      }
      tracker.markUserSeek();
      observe(80000, duration: 100000);
      observe(84000, after: 4000, duration: 100000);
      expect(tracker.markNaturalCompletion(), isTrue);
      await tracker.flush();
      expect(saved.fold(0, (sum, s) => sum + s.completedPlays), 1);

      saved.clear();
      tracker.begin('track::seek_skip', '跳过太多的歌', '歌手');
      pos = 0;
      observe(pos, duration: 100000);
      for (var i = 0; i < 10; i++) {
        pos += 4000;
        observe(pos, after: 4000, duration: 100000);
      }
      tracker.markUserSeek();
      observe(90000, duration: 100000);
      observe(94000, after: 4000, duration: 100000);
      expect(tracker.markNaturalCompletion(), isFalse);
      await tracker.flush();
      expect(saved.fold(0, (sum, s) => sum + s.completedPlays), 0);
    },
  );

  test(
    'gates singleRepeat commit on reaching repeat threshold',
    () async {
      tracker.begin('track::repeat', '单曲循环', '歌手', singleRepeat: true);
      observe(0, duration: 180000);
      observe(3000, after: 3000, duration: 180000);
      await tracker.flush();
      expect(saved.fold(0, (sum, s) => sum + s.singleRepeats), 0);

      observe(7000, after: 4000, duration: 180000);
      observe(11000, after: 4000, duration: 180000);
      await tracker.flush();
      expect(saved.fold(0, (sum, s) => sum + s.singleRepeats), 1);
    },
  );

  test('drops retrying batch when storage append throws FormatException', () async {
    var shouldThrow = true;
    final recorded = <ListeningSample>[];
    final localTracker = ListeningTracker(
      clock: () => now,
      elapsed: () => elapsed,
      generation: () => generation,
      append: (samples, int ticket) async {
        if (shouldThrow) throw const FormatException('corrupt');
        if (ticket == generation) recorded.addAll(samples);
      },
    );
    localTracker.begin('track::corrupt', '坏文件期间', '歌手');
    now = now.add(const Duration(seconds: 2));
    elapsed += const Duration(seconds: 2);
    localTracker.observe(
      position: Duration.zero,
      duration: const Duration(minutes: 3),
      rate: 1,
      source: ListeningSource.network,
      quality: '320k',
    );
    now = now.add(const Duration(seconds: 2));
    elapsed += const Duration(seconds: 2);
    localTracker.observe(
      position: const Duration(seconds: 2),
      duration: const Duration(minutes: 3),
      rate: 1,
      source: ListeningSource.network,
      quality: '320k',
    );
    await localTracker.flush();

    shouldThrow = false;
    await localTracker.flush();
    expect(recorded, isEmpty);
  });
}
