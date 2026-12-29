import 'dart:io';

import 'package:dmusic_app/models/song.dart';
import 'package:dmusic_app/services/database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _ExportPaths extends PathProviderPlatform {
  _ExportPaths(this.path);

  final String path;

  @override
  Future<List<String>?> getExternalStoragePaths({
    StorageDirectory? type,
  }) async => [path];
}

void main() {
  test('only successful audio files appear in this batch result', () async {
    final root = await Directory.systemTemp.createTemp('dmusic-export-test-');
    addTearDown(() => root.delete(recursive: true));
    final originalPaths = PathProviderPlatform.instance;
    final target = await Directory('${root.path}/exports').create();
    PathProviderPlatform.instance = _ExportPaths(target.path);
    addTearDown(() => PathProviderPlatform.instance = originalPaths);

    final track = await File('${root.path}/track.mp3').writeAsBytes([1, 2, 3]);
    final lyric = await File(
      '${root.path}/track.lrc',
    ).writeAsString('[00:00]歌词');
    final empty = await File('${root.path}/empty.mp3').create();
    final scan = await File('${target.path}/scan.wav').writeAsBytes([4, 5]);
    await File('${target.path}/previous.mp3').writeAsBytes([6]);

    Song song(String title, String path, {String? lyricPath}) => Song(
      id: title,
      name: title,
      artist: '歌手',
      album: '',
      source: '本地',
      localFilePath: path,
      lrcPath: lyricPath,
    );

    final results = await DatabaseService().batchExportSongs([
      song('导出音频', track.path, lyricPath: lyric.path),
      song('无内容', empty.path),
      song('已在目录', scan.path),
      song('找不到', '${root.path}/missing.mp3'),
    ]);

    expect(results.map((item) => item.song.name), ['导出音频', '已在目录']);
    expect(results.map((item) => item.bytes), [3, 2]);
    expect(results.map((item) => File(item.path).uri.pathSegments.last), [
      'track.mp3',
      'scan.wav',
    ]);
    expect(await File('${target.path}/track.lrc').readAsString(), '[00:00]歌词');
    expect(await File('${target.path}/empty.mp3').exists(), isFalse);
    expect(await scan.readAsBytes(), [4, 5]);
    expect(await File('${target.path}/previous.mp3').readAsBytes(), [6]);
  });
}
