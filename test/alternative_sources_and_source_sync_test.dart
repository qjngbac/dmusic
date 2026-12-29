import 'dart:convert';
import 'dart:io';

import 'package:dmusic_app/main.dart';
import 'package:dmusic_app/models/song.dart';
import 'package:dmusic_app/services/database_service.dart';
import 'package:dmusic_app/services/download_service.dart';
import 'package:dmusic_app/services/music_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.path);
  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

Song _makeSong({
  required String id,
  required String name,
  required String artist,
  required String source,
  String quality = 'Hi-Res 24bit',
  bool isLossless = true,
  int durationSeconds = 186,
}) {
  return Song(
    id: id,
    name: name,
    artist: artist,
    album: '',
    source: source,
    quality: quality,
    isLossless: isLossless,
    durationSeconds: durationSeconds,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MusicApi.filterAlternativeCandidates', () {
    test('strictly keeps same title & same artist and excludes unrelated songs or other artists', () {
      final target = _makeSong(
        id: 'qq-1',
        name: '童话镇',
        artist: '小野来了',
        source: 'QQ音乐',
        quality: 'FLAC无损',
        durationSeconds: 186,
      );

      final raw = <Song>[
        // Same song on same source -> must exclude
        target,
        // Unrelated songs by same artist -> must exclude
        _makeSong(id: 'kw-a', name: '把回忆拼好给你 (1.2X)', artist: '小野来了', source: '酷我音乐', durationSeconds: 315),
        _makeSong(id: 'kw-b', name: '最后一页 (DJ版)', artist: 'ProdbyMend&小野来了', source: '酷我音乐', durationSeconds: 210),
        _makeSong(id: 'kw-c', name: '寂寞烟火 (1.2X)', artist: '小野来了', source: '酷我音乐', durationSeconds: 209),
        // Same title but OTHER artist -> must exclude
        _makeSong(id: 'kw-d', name: '童话镇', artist: '陈一发儿', source: '酷我音乐', durationSeconds: 258),
        _makeSong(id: 'ne-e', name: '童话镇', artist: '暗杠', source: '网易云', durationSeconds: 260),
        // Valid same-title & same-artist candidates
        _makeSong(id: 'kw-dj', name: '童话镇 (DJ 慢摇版)', artist: '小野来了', source: '酷我音乐', quality: 'Hi-Res 24bit', durationSeconds: 186),
        _makeSong(id: 'kw-exact', name: '童话镇', artist: '小野来了', source: '酷我音乐', quality: 'FLAC无损', durationSeconds: 186),
        // Duplicate of kw-exact -> must deduplicate
        _makeSong(id: 'kw-exact', name: '童话镇', artist: '小野来了', source: '酷我音乐', quality: 'FLAC无损', durationSeconds: 186),
        // Valid collab with same title and includes target artist
        _makeSong(id: 'kg-collab', name: '童话镇 (DJ版)', artist: 'ProdbyMend&小野来了', source: '酷狗音乐', quality: '320k 极高', isLossless: false, durationSeconds: 190),
      ];

      final filtered = MusicApi.filterAlternativeCandidates(target, raw);
      expect(filtered.map((s) => s.id).toList(), [
        'kw-exact',
        'kw-dj',
        'kg-collab',
      ]);
    });
  });

  group('AlternativeSourcesSheet visual layout', () {
    for (final viewport in [const Size(360, 800), const Size(412, 915)]) {
      testWidgets(
        'artist and duration never overlap play or download button at ${viewport.width.toInt()}x${viewport.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final failedSong = _makeSong(
            id: 'qq-1',
            name: '童话镇',
            artist: '小野来了',
            source: 'QQ音乐',
          );
          final task = DownloadTask(song: failedSong, status: '失败/受限');

          final candidates = [
            _makeSong(
              id: 'kw-1',
              name: '童话镇 (DJ 慢摇版)',
              artist: '小野来了',
              source: '酷我音乐',
              quality: 'Hi-Res 24bit',
              durationSeconds: 186,
            ),
            _makeSong(
              id: 'kw-2',
              name: '童话镇 (DJ IónaLee 超长混音珍藏版)',
              artist: 'ProdbyMend&小野来了超级合作企划',
              source: '酷我音乐',
              quality: 'Hi-Res 24bit',
              durationSeconds: 236,
            ),
          ];

          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                backgroundColor: const Color(0xFF131A29),
                body: AlternativeSourcesSheet(
                  task: task,
                  searchLoader: (_) async => candidates,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);

          final playButtons = find.byIcon(Icons.play_circle_outline_rounded);
          final downloadButtons = find.text('换源下载');
          expect(playButtons, findsNWidgets(2));
          expect(downloadButtons, findsNWidgets(2));

          for (var i = 0; i < candidates.length; i++) {
            final cand = candidates[i];
            final artistRect = tester.getRect(find.text(cand.artist));
            final durationRect = tester.getRect(find.text(cand.durationString));
            final playRect = tester.getRect(playButtons.at(i));
            final downloadRect = tester.getRect(downloadButtons.at(i));

            expect(
              artistRect.right,
              lessThanOrEqualTo(playRect.left),
              reason: 'Artist text must not overlap the play button',
            );
            expect(
              durationRect.right,
              lessThanOrEqualTo(playRect.left),
              reason: 'Duration must not overlap the play button',
            );
            expect(
              durationRect.bottom,
              lessThanOrEqualTo(artistRect.top + 1.0),
              reason: 'Duration row and artist row must not vertically overlap',
            );
            expect(
              playRect.right,
              lessThanOrEqualTo(downloadRect.left),
              reason: 'Play button must not overlap the download button',
            );
            expect(
              downloadRect.right,
              lessThanOrEqualTo(viewport.width),
              reason: 'Download button must stay inside viewport',
            );
          }
        },
      );
    }
  });

  group('SearchTab top-right source switch sync', () {
    late Directory directory;

    setUpAll(() async {
      directory = await Directory.systemTemp.createTemp('dmusic-src-sync-');
      PathProviderPlatform.instance = _TestPaths(directory.path);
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
      await File('${directory.path}/dmusic_library.json').writeAsString(
        jsonEncode({
          'downloads': [],
          'favorites': [],
          'history': [],
          'playlists': [],
          'enabledSources': ['网易云', 'QQ音乐', '咪咕音乐', '酷狗音乐'],
          'searchPreferences': {
            'platforms': ['QQ音乐', '咪咕音乐', '酷狗音乐'],
            'qualities': ['全部'],
            'sizeRanges': ['全部'],
            'durations': ['全部'],
            'versions': ['全部'],
            'downloadStatuses': ['全部'],
            'sortOrder': '默认',
          },
        }),
      );
      await DatabaseService().init();
    });

    tearDownAll(() async {
      await Future<void>.delayed(const Duration(milliseconds: 750));
      try { await directory.delete(recursive: true); } catch (_) {}
    });

    testWidgets('switching top-right sources resets stale platform filters and refreshes results', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            const MaterialApp(home: Scaffold(body: SearchTab())),
          );
          await tester.enterText(find.byType(TextField), '毒药');
          await tester.testTextInput.receiveAction(TextInputAction.search);
          await tester.pumpAndSettle();

          // Before switching sources: stale platform filter hides 网易云 results.
          expect(find.widgetWithText(ChoiceChip, 'QQ音乐'), findsOneWidget);
          expect(find.text('毒药(网易云版)'), findsNothing);

          // Open top-right source selector pill.
          await tester.tap(find.textContaining('已选 4/6 源'));
          await tester.pumpAndSettle();

          // Uncheck QQ音乐, 咪咕音乐, 酷狗音乐, leaving only 网易云.
          for (final label in ['QQ音乐', '酷狗音乐', '咪咕音乐']) {
            final target = find.text(label).last;
            await tester.ensureVisible(target);
            await tester.pumpAndSettle();
            await tester.tap(target);
            await tester.pumpAndSettle();
          }

          await tester.tap(find.textContaining('确定保存'));
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(DatabaseService().enabledSources, ['网易云']);
          expect(find.text('已选 1/6 源'), findsOneWidget);
          // Stale disabled platform chips are gone, 全部 is selected, and 网易云 result appears.
          expect(find.widgetWithText(ChoiceChip, 'QQ音乐'), findsNothing);
          expect(find.widgetWithText(ChoiceChip, '咪咕音乐'), findsNothing);
          expect(find.widgetWithText(ChoiceChip, '酷狗音乐'), findsNothing);
          expect(
            tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '全部').first).selected,
            isTrue,
          );
          expect(find.text('毒药(网易云版)'), findsOneWidget);
        },
        () => MockClient((request) async {
          if (request.url.path.contains('cloudsearch')) {
            return http.Response(
              jsonEncode({
                'result': {
                  'songs': [
                    {
                      'id': 101,
                      'name': '毒药(网易云版)',
                      'ar': [
                        {'name': 'DJ不二'},
                      ],
                      'al': {},
                      'dt': 210000,
                      'h': {'br': 320000, 'size': 8400000},
                    },
                  ],
                },
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('{}', 200);
        }),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}