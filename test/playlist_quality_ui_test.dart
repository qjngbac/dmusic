import 'dart:convert';
import 'dart:io';

import 'package:dmusic_app/models/song.dart';
import 'package:dmusic_app/services/database_service.dart';
import 'package:dmusic_app/services/download_service.dart';
import 'package:dmusic_app/services/playback_cache_service.dart';
import 'package:dmusic_app/services/player_service.dart';
import 'package:dmusic_app/views/library_tab.dart';
import 'package:dmusic_app/views/player_bottom_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'audio_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory directory;
  late PlayerService player;
  late Song downloaded;
  final online = Song(
    id: 'online',
    name: 'Online song',
    artist: 'Artist',
    album: '',
    source: 'QQ音乐',
    quality: '320k 极高',
    lyric: '[00:00.00]test',
  );

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('dmusic-ui-test-');
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => directory.path,
    );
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
    final localFile = await File(
      '${directory.path}/download.mp3',
    ).writeAsBytes(mp3Fixture(bitrate: 320, frames: 2000));
    downloaded = Song(
      id: 'downloaded',
      name: 'Downloaded song',
      artist: 'Artist',
      album: '',
      source: 'QQ音乐',
      quality: '320k 极高',
      localFilePath: localFile.path,
      lyric: '[00:00.00]test',
    );
    await File('${directory.path}/dmusic_library.json').writeAsString(
      jsonEncode({
        'downloads': [downloaded.toJson()],
        'favorites': [],
        'history': [],
        'searchHistory': [],
        'playlists': [],
        'enabledSources': ['QQ音乐'],
      }),
    );
    final db = DatabaseService();
    await db.init();
    final playlist = await db.createPlaylist('UI playlist');
    await db.addSongToPlaylist(playlist.id, online);
    await db.addSongToPlaylist(
      playlist.id,
      downloaded.copyWith(localFilePath: null, fileSizeBytes: 0, size: ''),
    );
    player = PlayerService();
    // The widget reads a real cache snapshot. Initialize filesystem state
    // outside the fake frame clock so file work survives route teardown.
    await PlaybackCacheService.instance.status();
    await Future<void>.delayed(Duration.zero);
  });

  tearDownAll(() async {
    await player.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await directory.delete(recursive: true);
  });

  Future<void> restore(WidgetTester tester, Song song) async {
    await tester.runAsync(() async {
      await File(
        '${directory.path}/dmusic_playback_state.json',
      ).writeAsString(jsonEncode({'song': song.toJson()}));
      await player.restorePlaybackState();
    });
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: PlayerBottomSheet())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(song.quality));
    await tester.pumpAndSettle();
  }

  bool selectedLibraryTab(WidgetTester tester, String title) {
    final container = find.ancestor(
      of: find.text(title),
      matching: find.byType(AnimatedContainer),
    );
    final decoration = tester.widget<AnimatedContainer>(container.first)
        .decoration! as BoxDecoration;
    return decoration.color == const Color(0xFF6366F1);
  }

  testWidgets('library follows a horizontal drag and snaps across its four tabs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: LibraryTab()));
    await tester.pumpAndSettle();

    final downloadedTitle = find.text(downloaded.name);
    final originalX = tester.getTopLeft(downloadedTitle).dx;
    final gesture = await tester.startGesture(const Offset(345, 570));
    await gesture.moveBy(const Offset(-24, 0));
    await gesture.moveBy(const Offset(-106, 0));
    await tester.pump();
    expect(tester.getTopLeft(downloadedTitle).dx, lessThan(originalX - 50));
    await gesture.moveBy(const Offset(-180, 0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(selectedLibraryTab(tester, '歌单合集'), isTrue);
    expect(find.text('UI playlist'), findsOneWidget);

    Future<void> dragPage(double dx) async {
      await tester.dragFrom(const Offset(215, 570), Offset(dx, 0));
      await tester.pumpAndSettle();
    }

    await dragPage(-295);
    expect(selectedLibraryTab(tester, '我的收藏'), isTrue);
    await dragPage(-295);
    expect(selectedLibraryTab(tester, '播放历史'), isTrue);
    await dragPage(295);
    expect(selectedLibraryTab(tester, '我的收藏'), isTrue);
    await tester.tap(find.text('全部歌曲'));
    await tester.pumpAndSettle();
    expect(selectedLibraryTab(tester, '全部歌曲'), isTrue);
    expect(downloadedTitle, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('library filter gestures scroll their own row without paging', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(361, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: LibraryTab()));
    await tester.pumpAndSettle();

    Finder filterRow(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byType(SingleChildScrollView),
    ).first;

    final sizeFilter = filterRow('大小: ');
    final sizeScroll = tester.state<ScrollableState>(find.descendant(
      of: sizeFilter,
      matching: find.byType(Scrollable),
    ));
    await tester.drag(sizeFilter, const Offset(-270, 0));
    await tester.pumpAndSettle();
    expect(sizeScroll.position.pixels, greaterThan(0));

    await tester.drag(filterRow('平台: '), const Offset(-270, 0));
    await tester.pumpAndSettle();
    expect(selectedLibraryTab(tester, '全部歌曲'), isTrue);

    final filterOffset = sizeScroll.position.pixels;
    await tester.tap(find.text('歌单合集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部歌曲'));
    await tester.pumpAndSettle();
    final restoredSizeFilter = find.descendant(
      of: filterRow('大小: '),
      matching: find.byType(Scrollable),
    );
    expect(
      tester.state<ScrollableState>(restoredSizeFilter).position.pixels,
      filterOffset,
    );

    tester.view.physicalSize = const Size(361, 420);
    await tester.pumpAndSettle();
    final list = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    ).first;
    final verticalScroll = tester.state<ScrollableState>(list);
    await tester.dragFrom(const Offset(150, 335), const Offset(0, -130));
    await tester.pumpAndSettle();
    expect(verticalScroll.position.pixels, greaterThan(0));
    expect(selectedLibraryTab(tester, '全部歌曲'), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('only a settled library page change clears batch selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: LibraryTab()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('批量管理'));
    await tester.pumpAndSettle();

    final drag = await tester.startGesture(const Offset(345, 590));
    await drag.moveBy(const Offset(-24, 0));
    await drag.moveBy(const Offset(-250, 0));
    await tester.pump();
    expect(selectedLibraryTab(tester, '歌单合集'), isTrue);
    await drag.moveBy(const Offset(250, 0));
    await tester.pump(const Duration(milliseconds: 200));
    await drag.up();
    await tester.pumpAndSettle();
    expect(selectedLibraryTab(tester, '全部歌曲'), isTrue);
    expect(find.byTooltip('退出多选'), findsOneWidget);

    await tester.dragFrom(const Offset(345, 590), const Offset(-295, 0));
    await tester.pumpAndSettle();
    expect(selectedLibraryTab(tester, '歌单合集'), isTrue);
    await tester.tap(find.text('全部歌曲'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('退出多选'), findsNothing);
    expect(find.text('批量管理'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('downloaded-song selection increases spacing left of Delete', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(380, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: LibraryTab()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('批量管理'));
    await tester.pumpAndSettle();

    final buttons = [
      for (final label in ['退出多选', '批量加入合集', '导出到公开存储', '批量分享'])
        tester.getCenter(find.byTooltip(label)),
    ];
    for (var index = 1; index < buttons.length; index++) {
      expect(buttons[index].dx - buttons[index - 1].dx, closeTo(39, 0.1));
    }
    final delete = find.widgetWithText(FilledButton, '删除(0)');
    expect(tester.getCenter(delete).dy, buttons.last.dy);
    expect(tester.getRect(delete).left, greaterThan(buttons.last.dx));
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(361, 760);
    await tester.pumpAndSettle();
    expect(tester.getRect(delete).right, lessThan(361));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('favorites selection increases spacing left of Unfavorite', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(361, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = DatabaseService();
    await tester.runAsync(() => db.toggleFavorite(online));
    addTearDown(() => db.toggleFavorite(online));
    await tester.pumpWidget(const MaterialApp(home: LibraryTab()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的收藏'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('批量管理'));
    await tester.pumpAndSettle();

    final buttons = [
      for (final label in ['退出多选', '批量加入合集', '批量分享'])
        tester.getCenter(find.byTooltip(label)),
    ];
    for (var index = 1; index < buttons.length; index++) {
      expect(buttons[index].dx - buttons[index - 1].dx, closeTo(39, 0.1));
    }
    final cancel = find.widgetWithText(FilledButton, '取消(0)');
    expect(tester.getCenter(cancel).dy, buttons.last.dy);
    expect(tester.getRect(cancel).left, greaterThan(buttons.last.dx));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final desired in ['256k', '256', '256k 高品']) {
    final actual = desired == '256' ? 'MP3 320kbps' : 'FLAC 16bit/44.1kHz';
    testWidgets(
      'quality menu selects desired $desired when stream is $actual',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final song = online.copyWith(quality: actual, audioUrlQuality: desired);
        await restore(tester, song);
        final selected = find.ancestor(
          of: find.text('256k 高品'),
          matching: find.byType(ListTile),
        );
        expect(selected, findsOneWidget);
        expect(
          find.descendant(
            of: selected,
            matching: find.byIcon(Icons.check_circle_rounded),
          ),
          findsOneWidget,
        );
        expect(find.text(actual), findsOneWidget);
        await tester.tap(selected);
        await tester.pumpAndSettle();
        expect(find.text('选择音频解码规格'), findsNothing);
        expect(player.currentSong?.quality, actual);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('catalog tier cannot replace the default requested quality', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await restore(
      tester,
      online.copyWith(quality: 'MP3 320kbps', audioUrlQuality: null),
    );
    final selected = find.ancestor(
      of: find.text('256k 高品'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(
        of: selected,
        matching: find.byIcon(Icons.check_circle_rounded),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('请求档位：256k'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('downward drag on a quality row dismisses the sheet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await restore(tester, online);

    expect(find.text('选择音质偏好'), findsOneWidget);
    await tester.drag(find.text('256k 高品'), const Offset(0, 310));
    await tester.pumpAndSettle();

    expect(find.text('选择音质偏好'), findsNothing);
    expect(find.byType(PlayerBottomSheet), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('short quality sheet viewport scrolls before dismissing at the top', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await restore(tester, online);
    tester.view.physicalSize = const Size(412, 405);
    await tester.pumpAndSettle();

    final scroller = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scroller).position;
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.drag(scroller, const Offset(0, -125));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));

    position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.dragFrom(tester.getTopLeft(scroller) + const Offset(70, 60), const Offset(0, 200));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('player download opens all three choices before creating a task', (tester) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() {
      for (final task in DownloadService().tasks) {
        DownloadService().pauseTask(task);
      }
    });
    await restore(tester, online);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    final before = DownloadService().tasks.length;
    await tester.tap(find.text('下载'));
    await tester.pump();
    expect(find.text('FLAC 无损母带音质'), findsOneWidget);
    expect(find.text('320k 极高标准音质'), findsOneWidget);
    expect(find.text('128k 标准流畅音质'), findsOneWidget);
    expect(DownloadService().tasks.length, before);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'playlist matches database download and shows actual size without a local path',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = DatabaseService();
      expect(
        db.playlists.single.songs
            .singleWhere((s) => s.key == downloaded.key)
            .localFilePath,
        isNull,
      );
      final savedBytes = db.downloads.single.fileSizeBytes;
      addTearDown(() => db.downloads.single.fileSizeBytes = savedBytes);
      // Old metadata must not override the physical file's 2,088,000 bytes.
      db.downloads.single.fileSizeBytes = 99 * 1024 * 1024;
      await tester.pumpWidget(const MaterialApp(home: LibraryTab()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('歌单合集'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('UI playlist'));
      await tester.pumpAndSettle();
      final row = find.ancestor(
        of: find.text('Downloaded song'),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(of: row, matching: find.text('2.0MB')),
        findsOneWidget,
      );
      final action = find.descendant(
        of: row,
        matching: find.byTooltip('已下载，点击查看下载选项'),
      );
      expect(action, findsOneWidget);
      final icon = tester.widget<Icon>(
        find.descendant(
          of: action,
          matching: find.byIcon(Icons.check_circle_rounded),
        ),
      );
      expect(icon.color, const Color(0xFF10B981));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'playlist downloaded entry keeps the quality upgrade sheet available',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = DatabaseService();
      final playlistSong = db.playlists.single.songs.singleWhere(
        (s) => s.key == downloaded.key,
      );
      final savedQuality = playlistSong.quality;
      playlistSong.quality = 'FLAC 无损';
      addTearDown(() => playlistSong.quality = savedQuality);
      await tester.pumpWidget(const MaterialApp(home: LibraryTab()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('歌单合集'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('UI playlist'));
      await tester.pumpAndSettle();
      final row = find.ancestor(
        of: find.text('Downloaded song'),
        matching: find.byType(ListTile),
      );
      final action = find.descendant(
        of: row,
        matching: find.byTooltip('已下载，可升级音质'),
      );
      expect(
        find.descendant(of: row, matching: find.text('2.0MB')),
        findsOneWidget,
      );
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text('检测到线上更高品质音质'), findsOneWidget);
      expect(find.text('升级下载此版'), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.text('Downloaded song'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'playlist updates downloaded state from database stream and cache stays online',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = DatabaseService();
      // Cached playback keeps localFilePath empty, even with known bytes.
      final cached = online.copyWith(
        id: 'cached',
        name: 'Cached song',
        audioUrl: 'http://127.0.0.1:12345/cache/cached',
        fileSizeBytes: 3 * 1024 * 1024,
      );
      addTearDown(() async {
        await tester.runAsync(() async {
          await db.deleteDownload(online.key);
          await db.removeSongFromPlaylist(db.playlists.single.id, cached.key);
        });
      });
      await tester.runAsync(
        () => db.addSongToPlaylist(db.playlists.single.id, cached),
      );
      await tester.pumpWidget(const MaterialApp(home: LibraryTab()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('歌单合集'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('UI playlist'));
      await tester.pumpAndSettle();
      final row = find.ancestor(
        of: find.text('Online song'),
        matching: find.byType(ListTile),
      );
      final cachedRow = find.ancestor(
        of: find.text('Cached song'),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(of: row, matching: find.byTooltip('下载')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('预估9.4MB')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cachedRow, matching: find.byTooltip('下载')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: cachedRow,
          matching: find.byIcon(Icons.check_circle_rounded),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: cachedRow, matching: find.text('预估3.0MB')),
        findsOneWidget,
      );
      await tester.runAsync(() async {
        final file = await File(
          '${directory.path}/online.mp3',
        ).writeAsBytes(mp3Fixture(bitrate: 320, frames: 2000));
        await db.addDownload(online, file);
      });
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: row, matching: find.text('2.0MB')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.byTooltip('已下载，点击查看下载选项')),
        findsOneWidget,
      );
      await tester.runAsync(() => db.deleteDownload(online.key));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: row, matching: find.byTooltip('下载')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => db.removeSongFromPlaylist(db.playlists.single.id, cached.key),
      );
    },
  );

  testWidgets(
    'playlist download sheet closes back to playlist with three tiers',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const MaterialApp(home: LibraryTab()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('歌单合集'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('UI playlist'));
      await tester.pumpAndSettle();
      final songRow = find.ancestor(
        of: find.text('Online song'),
        matching: find.byType(ListTile),
      );
      final download = find.descendant(
        of: songRow,
        matching: find.byTooltip('下载'),
      );
      expect(download, findsOneWidget);
      final queueBefore = player.playlist.map((s) => s.key).toList();
      await tester.tap(download);
      await tester.pumpAndSettle();
      expect(find.text('FLAC 无损母带音质'), findsOneWidget);
      expect(find.text('320k 极高标准音质'), findsOneWidget);
      expect(find.text('128k 标准流畅音质'), findsOneWidget);
      expect(find.text('256k 高品'), findsNothing);
      expect(player.playlist.map((s) => s.key), queueBefore);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('Online song'), findsOneWidget);
      expect(find.byTooltip('移出合集 (保留在全部歌曲)'), findsNWidgets(2));
      expect(
        FocusManager.instance.primaryFocus?.context?.widget,
        isNot(isA<EditableText>()),
      );
      final downloadedRow = find.ancestor(
        of: find.text('Downloaded song'),
        matching: find.byType(ListTile),
      );
      await tester.tap(
        find.descendant(
          of: downloadedRow,
          matching: find.byTooltip('已下载，点击查看下载选项'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('本地曲库已存在此歌曲'), findsOneWidget);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('Online song'), findsOneWidget);
      await tester.longPress(find.text('Online song'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('下载'), findsNothing);
      expect(find.byTooltip('移出合集 (保留在全部歌曲)'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
