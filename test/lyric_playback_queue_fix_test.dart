import 'dart:convert';
import 'dart:io';

import 'package:dmusic_app/models/song.dart';
import 'package:dmusic_app/services/database_service.dart';
import 'package:dmusic_app/services/player_service.dart';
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

List<int> _validWavBytes({int durationSeconds = 2}) {
  const sampleRate = 8000;
  const channels = 1;
  const bitsPerSample = 16;
  final dataLen = sampleRate * channels * (bitsPerSample ~/ 8) * durationSeconds;
  final byteRate = sampleRate * channels * (bitsPerSample ~/ 8);
  final blockAlign = channels * (bitsPerSample ~/ 8);
  final totalLen = 36 + dataLen;
  final out = <int>[
    ...ascii.encode('RIFF'),
    totalLen & 0xff, (totalLen >> 8) & 0xff, (totalLen >> 16) & 0xff, (totalLen >> 24) & 0xff,
    ...ascii.encode('WAVE'),
    ...ascii.encode('fmt '),
    16, 0, 0, 0,
    1, 0,
    channels, 0,
    sampleRate & 0xff, (sampleRate >> 8) & 0xff, (sampleRate >> 16) & 0xff, (sampleRate >> 24) & 0xff,
    byteRate & 0xff, (byteRate >> 8) & 0xff, (byteRate >> 16) & 0xff, (byteRate >> 24) & 0xff,
    blockAlign, 0,
    bitsPerSample, 0,
    ...ascii.encode('data'),
    dataLen & 0xff, (dataLen >> 8) & 0xff, (dataLen >> 16) & 0xff, (dataLen >> 24) & 0xff,
    ...List<int>.filled(dataLen, 0),
  ];
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final methodCalls = <MethodCall>[];
  late PlayerService player;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('dmusic-fix-test-');
    PathProviderPlatform.instance = _TestPaths(tempDir.path);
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
        methodCalls.add(call);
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
    await DatabaseService().init();
    player = PlayerService();
  });

  tearDownAll(() async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('resolveExistingLocalLyricPath detects sibling .lrc and updateSongLyricPath persists it', () async {
    final audioFile = await File('${tempDir.path}/song_a.wav')
        .writeAsBytes(_validWavBytes());
    final song = Song(
      id: 'a1',
      name: '深夜一角',
      artist: '毛不易',
      album: '',
      source: '网易云',
      durationSeconds: 2,
    );
    final added = await DatabaseService().addDownload(song, audioFile);
    expect(added.lrcPath, isNull);
    expect(DatabaseService.resolveExistingLocalLyricPath(added), isNull);

    final lrcFile = await File('${tempDir.path}/song_a.lrc')
        .writeAsString('[00:01.00]测试歌词');
    expect(DatabaseService.resolveExistingLocalLyricPath(added), lrcFile.path);

    await DatabaseService().updateSongLyricPath(added.key, lrcFile.path);
    final refreshed = DatabaseService().downloads.firstWhere((s) => s.key == added.key);
    expect(refreshed.lrcPath, lrcFile.path);
  });

  test('playing downloaded song without lrcPath writes fetched online lyrics back to disk and DB', () async {
    final audioFile = await File('${tempDir.path}/shui_xiang.wav')
        .writeAsBytes(_validWavBytes());
    final song = Song(
      id: 'sx1',
      name: '水乡',
      artist: '毛不易',
      album: '',
      source: '网易云',
      durationSeconds: 2,
    );
    final added = await DatabaseService().addDownload(song, audioFile);
    expect(added.lrcPath, isNull);

    await http.runWithClient(() async {
      await player.playSong(added);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }, () => MockClient((request) async {
      if (request.url.path.contains('/api/song/lyric')) {
        return http.Response(
          jsonEncode({
            'lrc': {'lyric': '[00:05.00]余晖洒下一缕缕碎波潺潺'},
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 404);
    }));

    final expectedLrc = File('${tempDir.path}/shui_xiang.lrc');
    expect(await expectedLrc.exists(), isTrue);
    expect(await expectedLrc.readAsString(), contains('余晖洒下一缕缕碎波潺潺'));
    final updated = DatabaseService().downloads.firstWhere((s) => s.key == added.key);
    expect(updated.lrcPath, expectedLrc.path);
  });

  test('newly added download at index 0 syncs into active All-Songs queue so loop plays 1st song', () async {
    final f1 = await File('${tempDir.path}/q_old1.wav').writeAsBytes(_validWavBytes());
    final f2 = await File('${tempDir.path}/q_old2.wav').writeAsBytes(_validWavBytes());
    final fNew = await File('${tempDir.path}/q_new0.wav').writeAsBytes(_validWavBytes());

    final old1 = await DatabaseService().addDownload(
      Song(id: 'q1', name: 'Old1', artist: 'A', album: '', source: '网易云', durationSeconds: 2, lyric: '[00:00.00]a'),
      f1,
    );
    final old2 = await DatabaseService().addDownload(
      Song(id: 'q2', name: 'Old2', artist: 'A', album: '', source: '网易云', durationSeconds: 2, lyric: '[00:00.00]b'),
      f2,
    );

    final initialList = List<Song>.from(DatabaseService().downloads);
    final lastIndex = initialList.length - 1;
    player.setPlayMode(PlayMode.listLoop);
    player.setPlaylist(initialList, startIndex: lastIndex, syncWithDownloads: true);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final lastKeyBefore = player.playlist.last.key;
    expect(player.currentSong?.key, lastKeyBefore);

    // Add a brand-new download (inserted at index 0 of DatabaseService().downloads)
    final newlyAdded = await DatabaseService().addDownload(
      Song(id: 'q_new', name: 'NewFirst', artist: 'A', album: '', source: '网易云', durationSeconds: 2, lyric: '[00:00.00]c'),
      fNew,
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(player.playlist.first.key, newlyAdded.key);
    expect(player.currentSong?.key, lastKeyBefore);
    expect(player.currentIndex, player.playlist.length - 1);

    // Finishing the last song should wrap to index 0 (newlyAdded), not old1/old2!
    player.playNext();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(player.currentSong?.key, newlyAdded.key);
    expect(old1.key, isNot(newlyAdded.key));
    expect(old2.key, isNot(newlyAdded.key));
  });

  test('newly added song to active custom playlist syncs to index 0 and loops to it', () async {
    final f1 = await File('${tempDir.path}/pl_1.wav').writeAsBytes(_validWavBytes());
    final f2 = await File('${tempDir.path}/pl_2.wav').writeAsBytes(_validWavBytes());
    final fNew = await File('${tempDir.path}/pl_new.wav').writeAsBytes(_validWavBytes());

    final s1 = Song(id: 'p1', name: 'P1', artist: 'A', album: '', source: '网易云', localFilePath: f1.path, durationSeconds: 2, lyric: '[00:00.00]a');
    final s2 = Song(id: 'p2', name: 'P2', artist: 'A', album: '', source: '网易云', localFilePath: f2.path, durationSeconds: 2, lyric: '[00:00.00]b');
    final sNew = Song(id: 'p_new', name: 'PNew', artist: 'A', album: '', source: '网易云', localFilePath: fNew.path, durationSeconds: 2, lyric: '[00:00.00]c');

    final pl = await DatabaseService().createPlaylist('测试歌单');
    await DatabaseService().addSongToPlaylist(pl.id, s2);
    await DatabaseService().addSongToPlaylist(pl.id, s1);

    final curPl = DatabaseService().playlists.firstWhere((p) => p.id == pl.id);
    player.setPlayMode(PlayMode.listLoop);
    player.setPlaylist(curPl.songs, startIndex: curPl.songs.length - 1, playlistId: pl.id);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(player.currentSong?.key, s2.key);

    await DatabaseService().addSongToPlaylist(pl.id, sNew);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(player.playlist.first.key, sNew.key);
    expect(player.currentIndex, player.playlist.length - 1);

    player.playNext();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(player.currentSong?.key, sNew.key);
  });
}