import 'dart:convert';
import 'dart:io';

import 'package:dmusic_app/models/playlist.dart';
import 'package:dmusic_app/models/song.dart';
import 'package:dmusic_app/services/artist_playlist_planner.dart';
import 'package:dmusic_app/services/database_service.dart';
import 'package:dmusic_app/views/artist_playlist_sheet.dart';
import 'package:dmusic_app/views/library_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'audio_fixtures.dart';

class _WidgetPaths extends PathProviderPlatform {
  _WidgetPaths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

class _FakeArtistDb extends Fake implements DatabaseService {
  _FakeArtistDb({
    required this.backingDownloads,
    required this.backingPlaylists,
  });

  List<Song> backingDownloads;
  List<CustomPlaylist> backingPlaylists;
  int _seq = 0;

  @override
  List<Song> get downloads => List.unmodifiable(backingDownloads);

  @override
  List<CustomPlaylist> get playlists => List.unmodifiable(backingPlaylists);

  @override
  Future<ArtistApplySummary> applyArtistPlaylistPlans(
    List<ArtistPlaylistApplyAction> actions,
  ) async {
    var created = 0;
    var updated = 0;
    var added = 0;
    for (final a in actions) {
      if (a.songs.isEmpty) continue;
      if (a.targetPlaylistId != null) {
        final pl = backingPlaylists.firstWhere((p) => p.id == a.targetPlaylistId);
        pl.songs.addAll(a.songs);
        pl.artistKey ??= a.artistKey;
        updated++;
        added += a.songs.length;
      } else {
        backingPlaylists.add(
          CustomPlaylist(
            id: 'fake_pl_${++_seq}',
            name: a.playlistName,
            createTime: DateTime(2026, 12, 10),
            songs: List<Song>.from(a.songs),
            artistKey: a.artistKey,
          ),
        );
        created++;
        added += a.songs.length;
      }
    }
    return ArtistApplySummary(
      createdCount: created,
      updatedCount: updated,
      addedSongsCount: added,
    );
  }
}

Song _song(String id, String name, String artist, {String? path}) => Song(
  id: id,
  name: name,
  artist: artist,
  album: '',
  source: 'QQ音乐',
  quality: 'FLAC 无损',
  isLossless: true,
  localFilePath: path ?? '/music/$id.flac',
);

Future<String> _writeValidWav(Directory dir, String name) async {
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(
    wavFixture(seconds: 1, sampleRate: 44100, channels: 2),
    flush: true,
  );
  return file.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('dmusic-artist-sheet-');
    PathProviderPlatform.instance = _WidgetPaths(dir.path);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.dmusic.app/widget'),
      (_) async => true,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers.global'),
      (_) async => null,
    );
    messenger.setMockStreamHandler(
      const EventChannel('xyz.luan/audioplayers.global/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers'),
      (call) async {
        if (call.method == 'create') {
          final id = (call.arguments as Map)['playerId'];
          messenger.setMockStreamHandler(
            EventChannel('xyz.luan/audioplayers/events/$id'),
            MockStreamHandler.inline(onListen: (_, _) {}),
          );
        }
        return null;
      },
    );

    final sixJay = <Song>[
      for (var i = 1; i <= 6; i++)
        _song('j$i', '杰伦歌 $i', '周杰伦', path: await _writeValidWav(dir, 'j$i.wav')),
    ];
    final maoSong = _song(
      'm1',
      '消愁',
      '毛不易',
      path: await _writeValidWav(dir, 'm1.wav'),
    );
    await File('${dir.path}/dmusic_library.json').writeAsString(
      jsonEncode({
        'downloads': [...sixJay.map((s) => s.toJson()), maoSong.toJson()],
        'favorites': [],
        'history': [],
        'playlists': [
          CustomPlaylist(
            id: 'mao_1',
            name: '毛不易精选',
            createTime: DateTime(2026, 12, 1),
            songs: [maoSong],
          ).toJson(),
          CustomPlaylist(
            id: 'artist_1',
            name: '林俊杰',
            createTime: DateTime(2026, 12, 2),
            songs: [_song('jj1', '江南', '林俊杰', path: sixJay.first.localFilePath)],
            artistKey: '林俊杰',
          ).toJson(),
        ],
      }),
    );
    await DatabaseService().init();
  });

  tearDownAll(() async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  });

  testWidgets(
    'sheet enforces >5 prerequisite and switches thresholds smoothly on 320px',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. 5 songs -> locked state
      final lockedDb = _FakeArtistDb(
        backingDownloads: [
          for (var i = 1; i <= 5; i++) _song('a$i', '歌 $i', '周杰伦'),
        ],
        backingPlaylists: [],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Scaffold(
            body: ArtistPlaylistSheet(
              database: lockedDb,
              isFileAvailable: (_) => true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('需已下载超过 5 首歌曲才能使用'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. 6 Jay Chou + 3 Eason + 1 manual Mao Buyi playlist -> unlocked
      final maoSong = _song('m1', '消愁', '毛不易');
      final db = _FakeArtistDb(
        backingDownloads: [
          for (var i = 1; i <= 6; i++) _song('j$i', '杰伦歌 $i', '周杰伦'),
          for (var i = 1; i <= 3; i++) _song('e$i', '奕迅歌 $i', '陈奕迅'),
          maoSong,
        ],
        backingPlaylists: [
          CustomPlaylist(
            id: 'mao_1',
            name: '毛不易精选',
            createTime: DateTime(2026, 12, 1),
            songs: [maoSong],
          ),
        ],
      );

      ArtistApplySummary? returned;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    returned = await ArtistPlaylistSheet.show(
                      context,
                      database: db,
                      isFileAvailable: (_) => true,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('单歌手成单条件'), findsOneWidget);
      expect(find.textContaining('达到 5 首才生成歌单', findRichText: true), findsOneWidget);
      final sheetScroll = find
          .descendant(
            of: find.byType(ArtistPlaylistSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('周杰伦'),
        80,
        scrollable: sheetScroll,
      );
      expect(find.text('周杰伦'), findsOneWidget);
      expect(find.text('陈奕迅'), findsNothing);
      expect(find.text('毛不易'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('artist_threshold_input')),
        -80,
        scrollable: sheetScroll,
      );
      await tester.enterText(
        find.byKey(const ValueKey('artist_threshold_input')),
        '3',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('达到 3 首才生成歌单', findRichText: true), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('陈奕迅'),
        80,
        scrollable: sheetScroll,
      );
      expect(find.text('陈奕迅'), findsOneWidget);

      await tester.drag(sheetScroll, const Offset(0, 320));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('增加首数'));
      await tester.pumpAndSettle();
      expect(find.text('陈奕迅'), findsNothing);
      await tester.tap(find.byTooltip('减少首数'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('陈奕迅'),
        80,
        scrollable: sheetScroll,
      );
      expect(find.text('陈奕迅'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.drag(sheetScroll, const Offset(0, 320));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('查看歌曲明细').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('查看歌曲明细').first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('杰伦歌 1'),
        80,
        scrollable: sheetScroll,
      );
      expect(find.text('杰伦歌 1'), findsOneWidget);

      await tester.tap(find.textContaining('确认归类'));
      await tester.pumpAndSettle();

      expect(returned?.createdCount, 2);
      expect(returned?.addedSongsCount, 9);
      expect(
        db.playlists.any((p) => p.name == '周杰伦' && p.isArtistPlaylist && p.songs.length == 6),
        isTrue,
      );
      expect(
        db.playlists.any((p) => p.name == '陈奕迅' && p.isArtistPlaylist && p.songs.length == 3),
        isTrue,
      );
    },
  );

  testWidgets(
    'LibraryTab playlists view renders artist classify pill, filter chips, and badge cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(400, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: LibraryTab())));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('歌单合集'));
      await tester.pumpAndSettle();

      expect(find.text('导入'), findsOneWidget);
      expect(find.text('歌手归类'), findsOneWidget);
      expect(find.text('新建'), findsOneWidget);
      expect(find.text('全部 (2)'), findsOneWidget);
      expect(find.text('手建精选 (1)'), findsOneWidget);
      expect(find.text('歌手专题 (1)'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.textContaining('歌手专题 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('毛不易精选'), findsNothing);
      expect(find.text('林俊杰'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'sheet supports ambiguous target dropdown, advanced toggles, and LibraryTab undo',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final maoExisting1 = _song('m1', '消愁', '毛不易');
      final maoExisting2 = _song('m2', '借', '毛不易');
      final maoUnlisted = <Song>[
        for (var i = 3; i <= 8; i++) _song('m$i', '牧马城市 $i', '毛不易'),
      ];
      final db = _FakeArtistDb(
        backingDownloads: [maoExisting1, maoExisting2, ...maoUnlisted],
        backingPlaylists: [
          CustomPlaylist(
            id: 'mao_slow',
            name: '毛不易慢歌',
            createTime: DateTime(2026, 12, 1),
            songs: [maoExisting1],
          ),
          CustomPlaylist(
            id: 'mao_hot',
            name: '毛不易热歌',
            createTime: DateTime(2026, 12, 2),
            songs: [maoExisting2],
          ),
        ],
      );

      ArtistApplySummary? returned;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    returned = await ArtistPlaylistSheet.show(
                      context,
                      database: db,
                      isFileAvailable: (_) => true,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Symmetric 2x2 + 1 rule grid with no checkmarks or trailing status labels
      expect(find.text('跳过已入歌单'), findsOneWidget);
      expect(find.text('排除B站UP主'), findsOneWidget);
      expect(find.text('排除纯伴奏'), findsOneWidget);
      expect(find.text('跨平台同曲只留最高音质'), findsOneWidget);
      expect(find.text('已开启'), findsNothing);
      expect(find.text('未开启'), findsNothing);
      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.byType(FilterChip), findsNothing);

      // Collapsing and expanding filter grid works smoothly
      await tester.tap(find.text('收起'));
      await tester.pumpAndSettle();
      expect(find.text('排除B站UP主'), findsNothing);
      await tester.tap(find.text('展开规则'));
      await tester.pumpAndSettle();
      expect(find.text('排除B站UP主'), findsOneWidget);

      final sheetScroll = find
          .descendant(
            of: find.byType(ArtistPlaylistSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('已有 2 个相关歌单'),
        80,
        scrollable: sheetScroll,
      );
      expect(find.text('已有 2 个相关歌单'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Explicit target selection when two manual Mao Buyi playlists exist
      await tester.scrollUntilVisible(
        find.byType(DropdownButton<String>),
        80,
        scrollable: sheetScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('合并入「毛不易慢歌」(已有 1 首)').last);
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('确认归类'));
      await tester.pumpAndSettle();

      expect(returned?.createdCount, 0);
      expect(returned?.updatedCount, 1);
      expect(returned?.addedSongsCount, 6);
      expect(db.backingPlaylists.length, 2);
      expect(
        db.backingPlaylists.firstWhere((p) => p.id == 'mao_slow').songs.length,
        7,
      );

      // Real DatabaseService LibraryTab end-to-end classify + Undo flow
      tester.view.physicalSize = const Size(400, 844);
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: LibraryTab())));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('歌单合集'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('歌手归类'));
      await tester.pumpAndSettle();
      expect(find.text('周杰伦'), findsWidgets);

      await tester.tap(find.textContaining('确认归类'));
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('撤销').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();

      expect(
        DatabaseService().playlists.any((p) => p.name == '周杰伦'),
        isTrue,
      );
      expect(find.text('撤销'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (!DatabaseService().playlists.any((p) => p.name == '周杰伦')) break;
      }
      await tester.pumpAndSettle();

      expect(
        DatabaseService().playlists.any((p) => p.name == '周杰伦'),
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
