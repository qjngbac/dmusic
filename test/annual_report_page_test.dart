import 'dart:async';
import 'dart:io';

import 'package:dmusic_app/models/song.dart';
import 'package:dmusic_app/services/database_service.dart';
import 'package:dmusic_app/services/listening_stats_service.dart';
import 'package:dmusic_app/views/annual_report_page.dart';
import 'package:dmusic_app/views/library_settings_sheet.dart';
import 'package:dmusic_app/views/listening_report_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getTemporaryPath() async => root;
}

class _InMemoryStats extends Fake implements ListeningStatsService {
  _InMemoryStats(this.years, this.reports);

  final List<int> years;
  final Map<int, AnnualReportData> reports;
  final _changes = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<List<int>> availableYears() async => years;

  @override
  Future<AnnualReportData> annualReport(int year) async => reports[year]!;

  @override
  Future<ListeningReport> report(ListeningPeriod period) async =>
      
      ListeningReport(
        listenedMs: 1800000,
        plays: 5,
        songCount: 2,
        artistCount: 2,
        activeDays: 2,
        days: [
          ListeningDay(
            date: DateTime(2026, 12, 20),
            listenedMs: 1800000,
            plays: 5,
          ),
        ],
        songs: const [
          ListeningRank(
            label: '春风十里',
            detail: '鹿先森乐队',
            listenedMs: 1800000,
            plays: 5,
          ),
        ],
        artists: const [
          ListeningRank(label: '鹿先森乐队', listenedMs: 1800000, plays: 5),
        ],
        sources: const [],
        qualities: const [],
      );
}

void main() {
  late Directory tempDir;
  late PathProviderPlatform originalPathProvider;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dmusic_annual_test_');
    originalPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
  });

  tearDown(() async {
    PathProviderPlatform.instance = originalPathProvider;
    if (await tempDir.exists()) {
      try { await tempDir.delete(recursive: true); } catch (_) {}
    }
  });

  Future<ListeningStatsService> buildSeededStats() async {
    final file = File('${tempDir.path}/annual_stats.json');
    final service = ListeningStatsService(
      file: file,
      clock: () => DateTime(2026, 12, 20, 22, 0),
    );
    await service.append([
      ListeningSample(
        at: DateTime(2025, 11, 10, 21, 0),
        songKey: 'netease::old_2025',
        title: '旧年序曲',
        artist: '陈奕迅',
        listenedMs: 1800000,
        plays: 5,
        source: ListeningSource.download,
        quality: 'FLAC 无损',
        hour: 21,
      ),
      ListeningSample(
        at: DateTime(2026, 3, 5, 8, 30),
        songKey: 'netease::song_1',
        title: '春风十里',
        artist: '鹿先森乐队',
        listenedMs: 2400000,
        plays: 6,
        source: ListeningSource.download,
        quality: 'FLAC 无损',
        hour: 8,
        completedPlays: 6,
        singleRepeats: 3,
      ),
      ListeningSample(
        at: DateTime(2026, 3, 6, 23, 10),
        songKey: 'netease::song_1',
        title: '春风十里',
        artist: '鹿先森乐队',
        listenedMs: 1800000,
        plays: 5,
        source: ListeningSource.download,
        quality: 'FLAC 无损',
        hour: 23,
        completedPlays: 5,
        singleRepeats: 2,
      ),
      ListeningSample(
        at: DateTime(2026, 3, 7, 1, 20),
        songKey: 'qq::song_2',
        title: '深夜一角',
        artist: '毛不易',
        listenedMs: 3600000,
        plays: 8,
        source: ListeningSource.cache,
        quality: '320k',
        hour: 1,
        completedPlays: 7,
      ),
      ListeningSample(
        at: DateTime(2026, 7, 18, 22, 0),
        songKey: 'netease::song_1',
        title: '春风十里',
        artist: '鹿先森乐队',
        listenedMs: 5400000,
        plays: 14,
        source: ListeningSource.download,
        quality: 'Hi-Res',
        hour: 22,
        completedPlays: 12,
        singleRepeats: 6,
      ),
      ListeningSample(
        at: DateTime(2026, 7, 19, 2, 15),
        songKey: 'qq::song_3',
        title: '晴天',
        artist: '周杰伦',
        listenedMs: 2100000,
        plays: 6,
        source: ListeningSource.network,
        quality: '320k',
        hour: 2,
      ),
      ListeningSample(
        at: DateTime(2026, 10, 12, 19, 0),
        songKey: 'kugou::song_4',
        title: '稻香',
        artist: '周杰伦',
        listenedMs: 1500000,
        plays: 4,
        source: ListeningSource.download,
        quality: 'FLAC 无损',
        hour: 19,
      ),
      ListeningSample(
        at: DateTime(2026, 12, 1, 22, 30),
        songKey: 'migu::song_5',
        title: '消愁',
        artist: '毛不易',
        listenedMs: 1200000,
        plays: 3,
        source: ListeningSource.cache,
        quality: '320k',
        hour: 22,
      ),
    ], generation: service.generation);
    return service;
  }

  test(
    'ListeningStatsService computes multi-year & annual analytics accurately',
    () async {
      final service = await buildSeededStats();
      final years = await service.availableYears();
      expect(years, [2026, 2025]);

      final report = await service.annualReport(2026);
      expect(report.year, 2026);
      expect(report.hasActivity, isTrue);
      expect(report.songCount, 5);
      expect(report.artistCount, 3);
      expect(report.activeDays, 7);
      expect(report.longestStreakDays, 3);
      expect(report.peakMonth, 3);
      expect(report.peakHour, 22);
      expect(report.latestNightHour, 2);
      expect(report.topSongs.first.label, '春风十里');
      expect(report.firstSongOfYear?.label, '春风十里');
      expect(report.lateNightTopSong?.label, '深夜一角');
      expect(report.rediscoveredSong?.label, '春风十里');
      expect(report.seasons.length, 4);
      expect(report.seasons[0].topSong?.label, '春风十里');
      expect(report.seasons[1].topSong?.label, '春风十里');
      expect(report.seasons[2].topSong?.label, '稻香');
      expect(report.seasons[3].topSong?.label, '消愁');
      expect(report.losslessRatio, greaterThan(0.5));
      expect(report.offlineRatio, greaterThan(0.8));
      expect(report.persona.title, isNotEmpty);
    },
  );

  testWidgets('AnnualReportPage renders empty state when a year has no data', (
    tester,
  ) async {
    final emptyData = await tester.runAsync(() async {
      final file = File('${tempDir.path}/empty_stats.json');
      final service = ListeningStatsService(
        file: file,
        clock: () => DateTime(2026, 12, 20),
      );
      return service.annualReport(2026);
    });
    final fakeStats = _InMemoryStats([2026], {2026: emptyData!});

    await tester.pumpWidget(
      MaterialApp(
        home: AnnualReportPage(statsService: fakeStats, initialYear: 2026),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2026 年还没有听歌足迹'), findsOneWidget);
  });

  testWidgets(
    'AnnualReportPage navigates all 8 varied chapters and creates annual playlist',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final annualData = await tester.runAsync(() async {
        final stats = await buildSeededStats();
        return stats.annualReport(2026);
      });
      final db = DatabaseService();
      await tester.runAsync(() async {
        await db.init();
        await db.addHistory(
          Song(
            id: 'song_1',
            name: '春风十里',
            artist: '鹿先森乐队',
            album: '所有的酒，都不如你',
            source: 'netease',
            coverUrl: '',
          ),
        );
      });

      final fakeStats = _InMemoryStats([2026, 2025], {2026: annualData!});

      await tester.pumpWidget(
        MaterialApp(
          home: AnnualReportPage(
            statsService: fakeStats,
            databaseService: db,
            initialYear: 2026,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Page 0: Cover
      expect(find.textContaining('声音编年史'), findsOneWidget);
      expect(find.text('春风十里'), findsOneWidget);

      // Tap CTA to go to Page 1: Time & 12 months
      await tester.tap(find.text('上滑开启年度音乐旅程'));
      await tester.pumpAndSettle();
      expect(find.text('12 个月听歌节奏'), findsOneWidget);

      // Tap month 3 bar
      await tester.tap(find.text('3').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('3月 ·'), findsOneWidget);

      // Swipe to Page 2: Top Song
      await tester.drag(find.byType(PageView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('NO.1 年度单曲'), findsOneWidget);

      // Swipe to Page 3: Top Artists Podium
      await tester.drag(find.byType(PageView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.textContaining('位音乐人'), findsOneWidget);

      // Swipe to Page 4: 24h Polar Clock & Night mode toggle
      await tester.drag(find.byType(PageView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('深夜模式 (0-5点)'), findsOneWidget);
      await tester.tap(find.text('深夜模式 (0-5点)'));
      await tester.pumpAndSettle();
      expect(find.text('深夜最常陪你的歌'), findsOneWidget);
      expect(find.text('深夜一角'), findsOneWidget);

      // Swipe to Page 5: 4 Seasons Postcards
      await tester.drag(find.byType(PageView), const Offset(0, -500));
      await tester.pumpAndSettle();
      await tester.tap(find.text('秋'));
      await tester.pumpAndSettle();
      expect(find.text('稻香'), findsOneWidget);

      // Swipe to Page 6: Audiophile Gauge
      await tester.drag(find.byType(PageView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('无损占比'), findsOneWidget);
      expect(find.text('音质构成分布'), findsOneWidget);

      // Swipe to Page 7: Persona Ticket & One-Click Playlist
      await tester.drag(find.byType(PageView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('DMUSIC 2026 ANNUAL PASS'), findsOneWidget);
      final createBtn = find.text('一键生成《2026 年度听歌歌单》');
      expect(createBtn, findsOneWidget);
      await tester.tap(createBtn);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();

      expect(
        db.playlists.any(
          (p) => p.name == '2026 年度听歌歌单' && p.songs.isNotEmpty,
        ),
        isTrue,
      );
      expect(find.text('已生成《2026 年度听歌歌单》'), findsOneWidget);
    },
  );

  testWidgets('ListeningReportPage exposes AnnualReportPage entry banner', (
    tester,
  ) async {
    final annualData = await tester.runAsync(() async {
      final stats = await buildSeededStats();
      return stats.annualReport(2026);
    });
    final fakeStats = _InMemoryStats([2026], {2026: annualData!});

    await tester.pumpWidget(
      MaterialApp(home: ListeningReportPage(service: fakeStats)),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('年度听歌报告'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('年度听歌报告 · 翻页回顾'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('年度听歌报告 · 翻页回顾'), findsOneWidget);
  });

  testWidgets(
    'AnnualReportPage turns pages reliably on compact viewport across Pages 3 and 4',
    (tester) async {
      tester.view.physicalSize = const Size(390, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final annualData = await tester.runAsync(() async {
        final stats = await buildSeededStats();
        return stats.annualReport(2026);
      });
      final fakeStats = _InMemoryStats([2026], {2026: annualData!});

      await tester.pumpWidget(
        MaterialApp(
          home: AnnualReportPage(statsService: fakeStats, initialYear: 2026),
        ),
      );
      await tester.pumpAndSettle();

      // Jump to Page 3 (index 2: 年度之歌) via drag/overscroll from Page 1 -> 2 -> 3
      for (var step = 0; step < 2; step++) {
        await tester.drag(find.byType(PageView), const Offset(0, -400));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(find.textContaining('3/8 · 年度之歌'), findsOneWidget);

      // Scroll to bottom of Page 3 if scrollable, then overscroll up to reach Page 4
      await tester.drag(find.byType(PageView), const Offset(0, -450));
      await tester.pumpAndSettle();
      if (find.textContaining('4/8 · 歌手殿堂').evaluate().isEmpty) {
        await tester.pump(const Duration(milliseconds: 500));
        await tester.drag(find.byType(PageView), const Offset(0, -300));
        await tester.pumpAndSettle();
      }
      expect(find.textContaining('4/8 · 歌手殿堂'), findsOneWidget);

      // From Page 4, drag/overscroll up to reach Page 5 (昼夜声波)
      await tester.pump(const Duration(milliseconds: 500));
      await tester.drag(find.byType(PageView), const Offset(0, -450));
      await tester.pumpAndSettle();
      if (find.textContaining('5/8 · 昼夜声波').evaluate().isEmpty) {
        await tester.pump(const Duration(milliseconds: 500));
        await tester.drag(find.byType(PageView), const Offset(0, -300));
        await tester.pumpAndSettle();
      }
      expect(find.textContaining('5/8 · 昼夜声波'), findsOneWidget);
    },
  );

  testWidgets(
    'Closing AnnualReportPage opened from LibrarySettingsSheet returns to LibrarySettingsSheet',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => const LibrarySettingsSheet(),
                    );
                  },
                  child: const Text('打开设置'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开设置'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('音乐库设置'), findsOneWidget);

      await tester.tap(find.text('年度听歌报告'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(AnnualReportPage), findsOneWidget);

      await tester.tap(find.byTooltip('关闭年度报告'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();

      expect(find.byType(AnnualReportPage), findsNothing);
      expect(find.text('音乐库设置'), findsOneWidget);
    },
  );
}
