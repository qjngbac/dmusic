import 'dart:async';

import 'package:dmusic_app/models/song.dart';
import 'package:dmusic_app/services/listening_stats_service.dart';
import 'package:dmusic_app/views/listening_report_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Stats extends Fake implements ListeningStatsService {
  final events = StreamController<void>.broadcast();
  Future<ListeningReport> Function(ListeningPeriod) load;
  int cleared = 0;

  _Stats(this.load);

  @override
  Future<ListeningReport> report(ListeningPeriod period) => load(period);

  @override
  Stream<void> get changes => events.stream;

  @override
  Future<void> clear() async {
    cleared++;
    load = (_) async => _report();
    events.add(null);
  }
}

ListeningReport _report({
  int minutes = 0,
  String title = '歌曲 A',
  List<ListeningRank>? songs,
  bool detailed = false,
  DateTime? detailedSince,
  int? previousListenedMs,
  int? previousPlays,
}) => ListeningReport(
  startedAt: minutes == 0 ? null : DateTime(2026, 12, 1),
  listenedMs: minutes * 60000,
  plays: minutes == 0 ? 0 : 2,
  songCount: minutes == 0 ? 0 : 1,
  artistCount: minutes == 0 ? 0 : 1,
  activeDays: minutes == 0 ? 0 : 1,
  days: [
    ListeningDay(
      date: DateTime(2026, 12, 6),
      listenedMs: minutes * 60000,
      plays: 2,
    ),
  ],
  songs:
      songs ??
      (minutes == 0
          ? []
          : [
              ListeningRank(
                label: title,
                detail: '歌手 A',
                listenedMs: minutes * 60000,
                plays: 2,
              ),
            ]),
  artists: minutes == 0
      ? []
      : [
          ListeningRank(
            label: '歌手 A',
            detail: '',
            listenedMs: minutes * 60000,
            plays: 2,
          ),
        ],
  sources: minutes == 0
      ? []
      : [
          ListeningRank(
            label: '本地文件',
            detail: '',
            listenedMs: minutes * 60000,
            plays: 2,
          ),
        ],
  qualities: minutes == 0
      ? []
      : [
          ListeningRank(
            label: 'FLAC · 24bit / 96kHz',
            detail: '',
            listenedMs: minutes * 60000,
            plays: 2,
          ),
        ],
  detailedSince: detailedSince ?? (detailed ? DateTime(2026, 12, 3) : null),
  previousListenedMs: previousListenedMs,
  previousPlays: previousPlays,
  peakDay: detailed
      ? ListeningDay(date: DateTime(2026, 12, 6), listenedMs: 1200000, plays: 2)
      : null,
  hours: detailed
      ? const [
          ListeningRank(label: '22:00–23:00', listenedMs: 1200000, plays: 2),
        ]
      : const [],
  albums: detailed
      ? const [
          ListeningRank(
            label: '夜航专辑',
            detail: '歌手 A',
            listenedMs: 1200000,
            plays: 2,
          ),
        ]
      : const [],
  playlists: detailed
      ? const [ListeningRank(label: '我的晚间歌单', listenedMs: 1200000, plays: 2)]
      : const [],
  firstListens: detailed
      ? const [ListeningRank(label: '第一次听的歌', listenedMs: 180000, plays: 1)]
      : const [],
  repeatedSongs: detailed
      ? const [ListeningRank(label: '反复听的歌', listenedMs: 600000, plays: 3)]
      : const [],
  rediscoveredSongs: detailed
      ? const [ListeningRank(label: '重逢的歌', listenedMs: 240000, plays: 1)]
      : const [],
  qualityChoices: detailed
      ? const [
          ListeningRank(
            label: '无损',
            detail: 'FLAC · 24bit / 96kHz',
            listenedMs: 900000,
            plays: 1,
          ),
          ListeningRank(
            label: '无损',
            detail: '未知规格',
            listenedMs: 300000,
            plays: 1,
          ),
        ]
      : const [],
  completedPlays: detailed ? 3 : 0,
  quickSkips: detailed ? 1 : 0,
  singleRepeats: detailed ? 2 : 0,
  longestSessionMs: detailed ? 1500000 : 0,
);

Future<void> _open(WidgetTester tester, _Stats stats) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: ListeningReportPage(service: stats),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _reveal(WidgetTester tester, String label) async {
  await tester.scrollUntilVisible(
    find.text(label),
    160,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

Future<void> _openDetail(WidgetTester tester, String label) async {
  await _reveal(tester, label);
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _back(WidgetTester tester) async {
  await tester.pageBack();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('opens Today without trends and shows trends in longer periods', (
    tester,
  ) async {
    final loads = <ListeningPeriod>[];
    final stats = _Stats((period) async {
      loads.add(period);
      return _report(minutes: 30);
    });
    addTearDown(stats.events.close);
    await _open(tester, stats);

    expect(loads, [ListeningPeriod.today]);
    expect(find.text('每日趋势'), findsNothing);
    expect(find.text('统计口径与数据范围'), findsNothing);

    for (final period in ['本周', '本月', '累计']) {
      await tester.tap(find.text(period));
      await tester.pumpAndSettle();
      expect(find.text('每日趋势'), findsOneWidget);
    }
    await tester.tap(find.text('今天'));
    await tester.pumpAndSettle();
    expect(find.text('每日趋势'), findsNothing);
  });

  testWidgets('old reports retain listening time without the scope card', (
    tester,
  ) async {
    final stats = _Stats((_) async => _report(minutes: 30));
    addTearDown(stats.events.close);
    await _open(tester, stats);
    expect(find.text('统计口径与数据范围'), findsNothing);
    expect(find.text('暂无可比的上期数据'), findsOneWidget);
    expect(find.text('30 分钟'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail links use the full clipped surface and Back returns', (
    tester,
  ) async {
    final stats = _Stats((_) async => _report(minutes: 30, detailed: true));
    addTearDown(stats.events.close);
    await _open(tester, stats);
    await _reveal(tester, '发现与重听');

    final link = find.ancestor(
      of: find.text('发现与重听'),
      matching: find.byType(InkWell),
    );
    final group = find.ancestor(
      of: link,
      matching: find.byWidgetPredicate(
        (widget) => widget is Material && widget.clipBehavior == Clip.antiAlias,
      ),
    );
    expect(tester.getSize(link).width, tester.getSize(group).width);
    final box = tester.getRect(link);
    await tester.tapAt(Offset(box.left + 5, box.center.dy));
    await tester.pumpAndSettle();
    expect(find.text('第一次听的歌'), findsOneWidget);
    expect(find.text('今天'), findsNothing);
    await _back(tester);
    expect(find.text('今天'), findsOneWidget);
    expect(find.text('第一次听的歌'), findsNothing);
  });

  testWidgets(
    'comparison handles zero baseline and all time has no comparison',
    (tester) async {
      final stats = _Stats(
        (_) async =>
            _report(minutes: 30, previousListenedMs: 0, previousPlays: 0),
      );
      addTearDown(stats.events.close);
      await _open(tester, stats);
      expect(find.text('较昨天全天'), findsOneWidget);
      expect(find.text('上期无听歌记录'), findsOneWidget);
      expect(find.textContaining('Infinity'), findsNothing);
      await tester.tap(find.text('本周'));
      await tester.pumpAndSettle();
      expect(find.text('较上周同期'), findsOneWidget);
      await tester.tap(find.text('本月'));
      await tester.pumpAndSettle();
      expect(find.text('较上月同期'), findsOneWidget);
      await tester.tap(find.text('累计'));
      await tester.pumpAndSettle();
      expect(find.text('较上月同期'), findsNothing);
      expect(find.text('上期无听歌记录'), findsNothing);
    },
  );

  testWidgets(
    'periods before detailed recording do not present unknown habits as zero',
    (tester) async {
      final stats = _Stats(
        (_) async =>
            _report(minutes: 30, detailedSince: DateTime(2026, 12, 10)),
      );
      addTearDown(stats.events.close);
      await _open(tester, stats);
      await _openDetail(tester, '时段与播放习惯');
      await _reveal(tester, '暂无播放习惯明细');
      expect(find.text('暂无播放习惯明细'), findsOneWidget);
      expect(find.text('0 次'), findsNothing);
    },
  );

  testWidgets('comparison shows independent duration and play changes', (
    tester,
  ) async {
    final stats = _Stats(
      (_) async =>
          _report(minutes: 30, previousListenedMs: 1200000, previousPlays: 4),
    );
    addTearDown(stats.events.close);
    await _open(tester, stats);
    expect(find.text('时长 +50.0%'), findsOneWidget);
    expect(find.text('有效播放 -50.0%'), findsOneWidget);
  });

  testWidgets('event-only periods keep playback habits reachable', (
    tester,
  ) async {
    final stats = _Stats(
      (_) async => ListeningReport(
        startedAt: DateTime(2026, 12, 5, 23, 58),
        detailedSince: DateTime(2026, 12, 5, 23, 58),
        listenedMs: 0,
        plays: 0,
        songCount: 0,
        artistCount: 0,
        activeDays: 0,
        days: [
          ListeningDay(date: DateTime(2026, 12, 6), listenedMs: 0, plays: 0),
        ],
        songs: const [],
        artists: const [],
        sources: const [],
        qualities: const [],
        completedPlays: 3,
      ),
    );
    addTearDown(stats.events.close);
    await _open(tester, stats);
    expect(find.text('还没有听歌记录'), findsNothing);
    await _openDetail(tester, '时段与播放习惯');
    await _reveal(tester, '自然播完');
    expect(find.text('自然播完'), findsOneWidget);
    expect(find.text('3 次'), findsOneWidget);
  });

  testWidgets(
    'detailed report exposes rhythm ranks discovery habits and quality',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final stats = _Stats((_) async => _report(minutes: 30, detailed: true));
      addTearDown(stats.events.close);
      await _open(tester, stats);
      expect(find.text('最常听的歌  歌曲 A'), findsOneWidget);
      expect(find.text('最常听的歌手  歌手 A'), findsOneWidget);
      expect(find.text('播放路径'), findsNothing);
      await tester.tap(find.text('本周'));
      await tester.pumpAndSettle();
      await _openDetail(tester, '时段与播放习惯');
      expect(find.text('2026/12/6 · 20 分钟'), findsOneWidget);
      expect(find.text('22:00–23:00'), findsOneWidget);
      await _reveal(tester, '自然播完');
      expect(find.text('3 次'), findsOneWidget);
      await _reveal(tester, '最长连续听歌');
      expect(find.text('25 分钟'), findsOneWidget);
      await _back(tester);

      await _openDetail(tester, '听歌排行');
      await tester.tap(find.widgetWithText(ChoiceChip, '专辑'));
      await tester.pumpAndSettle();
      expect(find.text('夜航专辑'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, '自建歌单'));
      await tester.pumpAndSettle();
      expect(find.text('我的晚间歌单'), findsOneWidget);
      await _back(tester);

      await _openDetail(tester, '发现与重听');
      await _reveal(tester, '第一次听的歌');
      await _reveal(tester, '反复听的歌');
      await _reveal(tester, '重逢的歌');
      await _back(tester);

      await _openDetail(tester, '音质与播放路径');
      await _reveal(tester, '实测音质');
      await _reveal(tester, '未知规格');
      expect(find.textContaining('25.0%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('empty listening data stays distinct from a read failure', (
    tester,
  ) async {
    final stats = _Stats((_) async => _report());
    addTearDown(stats.events.close);
    await _open(tester, stats);
    expect(find.text('还没有听歌记录'), findsOneWidget);
    stats.load = (_) async => throw StateError('disk failure');
    stats.events.add(null);
    await tester.pumpAndSettle();
    expect(find.text('听歌报告暂时无法读取'), findsOneWidget);
    expect(find.text('还没有听歌记录'), findsNothing);
  });

  testWidgets('late period responses cannot replace the selected report', (
    tester,
  ) async {
    final today = Completer<ListeningReport>();
    final month = Completer<ListeningReport>();
    var todayRequests = 0;
    final stats = _Stats(
      (period) => switch (period) {
        ListeningPeriod.today =>
          todayRequests++ == 0
              ? Future.value(_report(minutes: 10))
              : today.future,
        ListeningPeriod.month => month.future,
        _ => Future.value(_report(minutes: 10)),
      },
    );
    addTearDown(stats.events.close);
    await _open(tester, stats);
    expect(find.text('10 分钟'), findsOneWidget);
    await tester.tap(find.text('本周'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('今天'));
    await tester.pump();
    await tester.tap(find.text('本月'));
    month.complete(_report(minutes: 45));
    await tester.pumpAndSettle();
    today.complete(_report(minutes: 90));
    await tester.pumpAndSettle();
    expect(find.text('45 分钟'), findsOneWidget);
    expect(find.text('1 小时 30 分钟'), findsNothing);
    final monthChip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, '本月'),
    );
    expect(monthChip.selected, isTrue);
  });

  testWidgets('rank order changes between listened time and effective plays', (
    tester,
  ) async {
    final stats = _Stats(
      (_) async => _report(
        minutes: 30,
        songs: const [
          ListeningRank(label: '长时间歌曲', listenedMs: 1200000, plays: 1),
          ListeningRank(label: '多次歌曲', listenedMs: 600000, plays: 5),
        ],
      ),
    );
    addTearDown(stats.events.close);
    await _open(tester, stats);
    await _openDetail(tester, '听歌排行');
    expect(
      tester.getTopLeft(find.text('长时间歌曲')).dy,
      lessThan(tester.getTopLeft(find.text('多次歌曲')).dy),
    );
    expect(find.text('1 次'), findsOneWidget);
    await tester.tap(find.text('按次数'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('多次歌曲')).dy,
      lessThan(tester.getTopLeft(find.text('长时间歌曲')).dy),
    );
    expect(find.text('5 次'), findsOneWidget);
    expect(find.text('10分钟'), findsOneWidget);
    expect(find.text('5 次有效播放'), findsNothing);
  });

  testWidgets('clearing requires confirmation and refreshes the visible data', (
    tester,
  ) async {
    final stats = _Stats((_) async => _report(minutes: 30));
    addTearDown(stats.events.close);
    await _open(tester, stats);
    await tester.tap(find.byTooltip('报告选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除听歌统计'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(stats.cleared, 0);
    expect(find.text('30 分钟'), findsOneWidget);
    await tester.tap(find.byTooltip('报告选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除听歌统计'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清除'));
    await tester.pumpAndSettle();
    expect(stats.cleared, 1);
    expect(find.text('还没有听歌记录'), findsOneWidget);
  });

  testWidgets(
    'narrow screens and enlarged text keep all report sections reachable',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final stats = _Stats(
        (_) async => _report(minutes: 90, title: '很长的歌曲名称' * 20),
      );
      addTearDown(stats.events.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: ListeningReportPage(service: stats),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _openDetail(tester, '音质与播放路径');
      await _reveal(tester, '实测音质');
      expect(find.text('实测音质'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('background refresh updates content without a progress bar', (
    tester,
  ) async {
    var calls = 0;
    final stats = _Stats((_) async {
      calls++;
      return _report(minutes: calls == 1 ? 30 : 45);
    });
    addTearDown(stats.events.close);
    await _open(tester, stats);
    expect(find.text('30 分钟'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    stats.events.add(null);
    await tester.pumpAndSettle();

    expect(find.text('45 分钟'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('read failure offers clearing as the recovery path', (
    tester,
  ) async {
    final stats = _Stats((_) async => throw StateError('broken history'));
    addTearDown(stats.events.close);
    await _open(tester, stats);

    expect(find.text('听歌报告暂时无法读取'), findsOneWidget);
    expect(find.text('清除并重新开始'), findsOneWidget);
    await tester.tap(find.text('清除并重新开始'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清除'));
    await tester.pumpAndSettle();

    expect(stats.cleared, 1);
    expect(find.text('还没有听歌记录'), findsOneWidget);
  });

  testWidgets('empty state hides the zero overview card', (tester) async {
    final stats = _Stats((_) async => _report());
    addTearDown(stats.events.close);
    await _open(tester, stats);

    expect(find.text('还没有听歌记录'), findsOneWidget);
    expect(find.text('实际听歌时长'), findsNothing);
  });

  testWidgets(
    'discovery lists keep their order when the ranking toggle changes',
    (tester) async {
      final base = _report(minutes: 30, detailed: true);
      final stats = _Stats(
        (_) async => ListeningReport(
          startedAt: base.startedAt,
          listenedMs: base.listenedMs,
          plays: base.plays,
          songCount: base.songCount,
          artistCount: base.artistCount,
          activeDays: base.activeDays,
          days: base.days,
          songs: base.songs,
          artists: base.artists,
          sources: base.sources,
          qualities: base.qualities,
          detailedSince: base.detailedSince,
          firstListens: const [
            ListeningRank(
              label: '新歌甲',
              detail: '歌手 A',
              listenedMs: 60000,
              plays: 1,
              note: '2026/12/5',
            ),
            ListeningRank(
              label: '新歌乙',
              detail: '歌手 B',
              listenedMs: 120000,
              plays: 2,
              note: '2026/12/6',
            ),
          ],
          repeatedSongs: const [
            ListeningRank(
              label: '反复甲',
              detail: '歌手 A',
              listenedMs: 600000,
              plays: 9,
              note: '9 次',
            ),
          ],
          rediscoveredSongs: const [
            ListeningRank(
              label: '重逢甲',
              detail: '歌手 C',
              listenedMs: 240000,
              plays: 1,
              note: '间隔 21 天',
            ),
          ],
        ),
      );
      addTearDown(stats.events.close);
      await _open(tester, stats);

      await _openDetail(tester, '发现与重听');
      expect(find.text('2026/12/5'), findsOneWidget);
      expect(find.text('9 次'), findsOneWidget);
      expect(find.text('间隔 21 天'), findsOneWidget);
      final beforeOrder =
          tester.getTopLeft(find.text('新歌甲')).dy <
          tester.getTopLeft(find.text('新歌乙')).dy;

      await _back(tester);
      await _openDetail(tester, '听歌排行');
      await tester.tap(find.text('按次数'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '按次数'))
            .selected,
        isTrue,
      );
      expect(find.text('2 次'), findsAtLeastNWidgets(1));

      await _back(tester);
      await _openDetail(tester, '发现与重听');
      await _reveal(tester, '新歌甲');
      final afterOrder =
          tester.getTopLeft(find.text('新歌甲')).dy <
          tester.getTopLeft(find.text('新歌乙')).dy;

      expect(afterOrder, beforeOrder);
      expect(find.text('2026/12/5'), findsOneWidget);
    },
  );

  testWidgets('all time trend aggregates long histories', (tester) async {
    final days = [
      for (var index = 0; index < 70; index++)
        ListeningDay(
          date: DateTime(2026, 9, 28).add(Duration(days: index)),
          listenedMs: 60000,
          plays: 1,
        ),
    ];
    final base = _report(minutes: 30);
    final stats = _Stats(
      (period) async => period == ListeningPeriod.allTime
          ? ListeningReport(
              startedAt: base.startedAt,
              listenedMs: base.listenedMs,
              plays: base.plays,
              songCount: base.songCount,
              artistCount: base.artistCount,
              activeDays: base.activeDays,
              days: days,
              songs: base.songs,
              artists: base.artists,
              sources: base.sources,
              qualities: base.qualities,
            )
          : base,
    );
    addTearDown(stats.events.close);
    await _open(tester, stats);

    await tester.tap(find.text('累计'));
    await tester.pumpAndSettle();

    expect(find.text('累计按周聚合'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('discovery notes fit narrow screens with enlarged text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final base = _report(minutes: 30, detailed: true);
    final stats = _Stats(
      (_) async => ListeningReport(
        startedAt: base.startedAt,
        listenedMs: base.listenedMs,
        plays: base.plays,
        songCount: base.songCount,
        artistCount: base.artistCount,
        activeDays: base.activeDays,
        days: base.days,
        songs: base.songs,
        artists: base.artists,
        sources: base.sources,
        qualities: base.qualities,
        detailedSince: base.detailedSince,
        firstListens: const [
          ListeningRank(
            label: '新歌',
            detail: '歌手 A',
            listenedMs: 60000,
            plays: 1,
            note: '2026/12/5',
          ),
        ],
      ),
    );
    addTearDown(stats.events.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(3)),
          child: child!,
        ),
        home: ListeningReportPage(service: stats),
      ),
    );
    await tester.pumpAndSettle();
    await _openDetail(tester, '发现与重听');
    await _reveal(tester, '2026/12/5');
    expect(find.text('新歌'), findsOneWidget);
    expect(find.text('2026/12/5'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping playable spotlight song invokes onPlaySong', (
    tester,
  ) async {
    Song? played;
    final stats = _Stats((_) async => _report(minutes: 15, detailed: true));
    addTearDown(stats.events.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: ListeningReportPage(
          service: stats,
          songLookup: (rank) => Song(
            id: '101',
            name: rank.label,
            artist: rank.detail,
            album: '测试专辑',
            source: 'qq',
          ),
          onPlaySong: (song) async => played = song,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _reveal(tester, '歌曲 A');
    await tester.tap(find.text('歌曲 A'));
    await tester.pumpAndSettle();

    expect(played, isNull);
    expect(find.text('听歌排行'), findsOneWidget);

    await _reveal(tester, '歌曲 A');
    await tester.tap(find.text('歌曲 A').first);
    await tester.pumpAndSettle();

    expect(played?.name, '歌曲 A');
    expect(played?.id, '101');
  });

  testWidgets('sub-view AppBar range switcher switches periods cleanly', (
    tester,
  ) async {
    final requested = <ListeningPeriod>[];
    final stats = _Stats((period) async {
      requested.add(period);
      return _report(
        minutes: period == ListeningPeriod.week ? 25 : 10,
        detailed: true,
      );
    });
    addTearDown(stats.events.close);

    await _open(tester, stats);
    await _openDetail(tester, '听歌排行');
    expect(find.text('今日'), findsOneWidget);

    await tester.tap(find.text('今日'));
    await tester.pumpAndSettle();
    expect(find.text('今日范围'), findsNothing);
    expect(find.text('本周范围'), findsNothing);
    await tester.tap(find.text('本周').last);
    await tester.pumpAndSettle();

    expect(requested.contains(ListeningPeriod.week), isTrue);
    expect(find.text('本周'), findsOneWidget);
  });

  testWidgets(
    'methodology dialog, share sheet, spike badge, trend & 24h bars work',
    (tester) async {
      final stats = _Stats(
        (period) async => ListeningReport(
          startedAt: DateTime(2026, 12, 1),
          listenedMs: 53 * 60000,
          plays: 15,
          songCount: 4,
          artistCount: 2,
          activeDays: period == ListeningPeriod.today ? 1 : 2,
          previousListenedMs: 60000,
          previousPlays: 1,
          days: [
            ListeningDay(
              date: DateTime(2026, 12, 5),
              listenedMs: 120000,
              plays: 2,
            ),
            ListeningDay(
              date: DateTime(2026, 12, 6),
              listenedMs: 300000,
              plays: 5,
            ),
          ],
          songs: const [
            ListeningRank(
              label: '消愁',
              detail: '毛不易',
              listenedMs: 600000,
              plays: 3,
            ),
          ],
          artists: const [
            ListeningRank(
              label: '毛不易',
              detail: '',
              listenedMs: 900000,
              plays: 4,
            ),
          ],
          sources: const [
            ListeningRank(label: '本地文件', listenedMs: 600000, plays: 3),
          ],
          qualities: const [
            ListeningRank(label: 'FLAC 无损', listenedMs: 600000, plays: 3),
          ],
          detailedSince: DateTime(2026, 12, 3),
          hours: const [
            ListeningRank(
              label: '13:00–14:00',
              listenedMs: 600000,
              plays: 2,
            ),
            ListeningRank(
              label: '14:00–15:00',
              listenedMs: 1200000,
              plays: 3,
            ),
          ],
          completedPlays: 4,
          quickSkips: 0,
          singleRepeats: 1,
          longestSessionMs: 1200000,
        ),
      );
      addTearDown(stats.events.close);

      await _open(tester, stats);
      expect(find.textContaining('大幅提升'), findsWidgets);

      await tester.tap(find.byTooltip('统计口径'));
      await tester.pumpAndSettle();
      expect(find.text('统计口径与数据范围'), findsOneWidget);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('分享战报'));
      await tester.pumpAndSettle();
      expect(find.text('分享听歌战报'), findsOneWidget);
      expect(find.text('分享战报卡片'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(find.text('本周'));
      await tester.pumpAndSettle();
      await _reveal(tester, '每日趋势');
      await tester.tap(find.text('12/5'));
      await tester.pumpAndSettle();
      expect(find.text('2026/12/5'), findsOneWidget);

      await _openDetail(tester, '时段与播放习惯');
      final hourBars = find.descendant(
        of: find.byWidgetPredicate((w) => w is Row && w.children.length == 24),
        matching: find.byType(GestureDetector),
      );
      expect(hourBars, findsNWidgets(24));
      await tester.tap(hourBars.at(13));
      await tester.pumpAndSettle();
      expect(find.textContaining('13:00–14:00 · 10分钟'), findsOneWidget);
    },
  );

  testWidgets(
    'ranking rows align dual-line stats with color contrast and marquee long artist names',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const longArtist = '一个名字特别特别长长到一定超出单行可用宽度的跨平台联合演唱歌手组合名称测试';
      final stats = _Stats(
        (_) async => ListeningReport(
          startedAt: DateTime(2026, 12, 1),
          listenedMs: 75 * 60000,
          plays: 120,
          songCount: 2,
          artistCount: 2,
          activeDays: 3,
          days: [ListeningDay(date: DateTime(2026, 12, 13), listenedMs: 75 * 60000, plays: 120)],
          songs: const [
            ListeningRank(
              label: '消愁',
              detail: '毛不易',
              listenedMs: 21 * 60000 + 56 * 1000,
              plays: 5,
            ),
          ],
          artists: const [
            ListeningRank(
              label: longArtist,
              listenedMs: 120 * 60000,
              plays: 128,
            ),
          ],
          sources: const [],
          qualities: const [],
        ),
      );
      addTearDown(stats.events.close);

      await _open(tester, stats);
      await _openDetail(tester, '听歌排行');

      // 按时长：第一行时长带高亮色，第二行次数与歌手同色（Colors.white54）
      final durText = tester.widget<Text>(find.text('21分56秒'));
      final artistText = tester.widget<Text>(find.text('毛不易'));
      final playsText = tester.widget<Text>(find.text('5 次'));
      expect(durText.style?.color, isNot(Colors.white54));
      expect(playsText.style?.color, artistText.style?.color);
      expect(
        tester.getTopLeft(find.text('21分56秒')).dy,
        lessThan(tester.getTopLeft(find.text('5 次')).dy),
      );

      // 按次数：第一行显示 “5 次” 并高亮，第二行显示 “21分钟” 且为 white54
      await tester.tap(find.text('按次数'));
      await tester.pumpAndSettle();
      final primaryPlays = tester.widget<Text>(find.text('5 次'));
      final secondaryDur = tester.widget<Text>(find.text('21分钟'));
      expect(primaryPlays.style?.color, isNot(Colors.white54));
      expect(secondaryDur.style?.color, Colors.white54);

      // 切换歌手榜：超长歌手名在右侧大数字下不变成省略号，而是自动横向滚动
      await tester.tap(find.widgetWithText(ChoiceChip, '歌手'));
      await tester.pumpAndSettle();
      expect(find.text('128 次'), findsOneWidget);
      expect(find.text('2h0m'), findsOneWidget);

      final artistScrollFinder = find
          .descendant(
            of: find.ancestor(
              of: find.text(longArtist),
              matching: find.byType(SingleChildScrollView),
            ),
            matching: find.byType(Scrollable),
          )
          .first;
      final scrollable = tester.state<ScrollableState>(artistScrollFinder);
      expect(scrollable.position.maxScrollExtent, greaterThan(0));

      // 经过初始 1.4s 停顿并平滑前进 1s 后，滚动位移明显 > 0
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump(const Duration(milliseconds: 900));
      expect(scrollable.position.pixels, greaterThan(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'expanded ranking and discovery sections provide bottom and header collapse and reset on back',
    (tester) async {
      final manySongs = [
        for (var i = 1; i <= 14; i++)
          ListeningRank(
            label: '排行曲目 $i',
            detail: '歌手 $i',
            listenedMs: (20 - i) * 60000,
            plays: 15 - i,
            note: i <= 12 ? '2026/12/13' : '5 次',
          ),
      ];
      final manyRepeated = [
        for (var i = 1; i <= 12; i++)
          ListeningRank(
            label: '重听曲目 $i',
            detail: '歌手 $i',
            listenedMs: (20 - i) * 60000,
            plays: 14 - i,
            note: '${14 - i} 次',
          ),
      ];
      final stats = _Stats(
        (_) async => ListeningReport(
          startedAt: DateTime(2026, 12, 1),
          listenedMs: 120 * 60000,
          plays: 90,
          songCount: 14,
          artistCount: 14,
          activeDays: 3,
          days: [ListeningDay(date: DateTime(2026, 12, 13), listenedMs: 120 * 60000, plays: 90)],
          songs: manySongs,
          artists: const [ListeningRank(label: '歌手 1', listenedMs: 600000, plays: 10)],
          sources: const [],
          qualities: const [],
          firstListens: manySongs,
          repeatedSongs: manyRepeated,
        ),
      );
      addTearDown(stats.events.close);

      await _open(tester, stats);

      // 1. 听歌排行：展开后底部与顶部均有收起按钮，点击可收回至前 10 项
      await _openDetail(tester, '听歌排行');
      expect(find.text('排行曲目 11'), findsNothing);
      await _reveal(tester, '展开全部 (14 项)');
      await tester.tap(find.text('展开全部 (14 项)'));
      await tester.pumpAndSettle();
      await _reveal(tester, '排行曲目 14');
      expect(find.text('排行曲目 14'), findsOneWidget);
      await _reveal(tester, '收起（仅显示前 10 项）');
      await tester.tap(find.text('收起（仅显示前 10 项）'));
      await tester.pumpAndSettle();
      expect(find.text('排行曲目 14'), findsNothing);
      expect(find.text('展开全部 (14 项)'), findsOneWidget);

      // 再次展开并从总览返回后应自动复位收起
      await _reveal(tester, '展开全部 (14 项)');
      await tester.tap(find.text('展开全部 (14 项)'));
      await tester.pumpAndSettle();
      expect(find.text('收起'), findsOneWidget);
      await _back(tester);
      await _openDetail(tester, '听歌排行');
      expect(find.text('排行曲目 11'), findsNothing);
      expect(find.text('展开全部 (14 项)'), findsOneWidget);

      // 2. 发现与重听：首次听到与反复聆听均有底部及顶部收起按钮
      await _back(tester);
      await _openDetail(tester, '发现与重听');
      expect(find.text('排行曲目 11'), findsNothing);
      await _reveal(tester, '展开全部 (14 首)');
      await tester.tap(find.text('展开全部 (14 首)'));
      await tester.pumpAndSettle();
      await _reveal(tester, '排行曲目 14');
      expect(find.text('排行曲目 14'), findsOneWidget);
      await _reveal(tester, '收起（仅显示前 10 首）');
      await tester.tap(find.text('收起（仅显示前 10 首）'));
      await tester.pumpAndSettle();
      expect(find.text('排行曲目 14'), findsNothing);

      // 反复聆听展开再从顶部收起
      await _reveal(tester, '展开全部 (12 首)');
      await tester.tap(find.text('展开全部 (12 首)'));
      await tester.pumpAndSettle();
      expect(find.text('重听曲目 12'), findsOneWidget);
      await _reveal(tester, '收起');
      await tester.tap(find.text('收起'));
      await tester.pumpAndSettle();
      expect(find.text('重听曲目 12'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
