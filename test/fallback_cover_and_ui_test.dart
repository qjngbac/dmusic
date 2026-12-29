import 'dart:io';

import 'package:dmusic_app/main.dart';
import 'package:dmusic_app/models/playlist.dart';
import 'package:dmusic_app/models/song.dart';
import 'package:dmusic_app/services/download_service.dart';
import 'package:dmusic_app/services/fallback_cover_service.dart';
import 'package:dmusic_app/views/converter_tab.dart';
import 'package:dmusic_app/views/library_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FallbackCoverService deterministic mapping', () {
    test('maps same normalized song consistently across restarts and sources', () {
      final a = Song(
        id: '101',
        name: '消愁',
        artist: '毛不易',
        album: '',
        source: '网易云',
      );
      final b = Song(
        id: '999',
        name: '消愁',
        artist: '毛不易',
        album: '平凡的一天',
        source: 'QQ音乐',
      );
      final pathA = FallbackCoverService.assetPathForSong(a);
      final pathB = FallbackCoverService.assetPathForSong(b);
      expect(pathA, equals(pathB));
      expect(pathA, matches(RegExp(r'^assets/fallback_covers/cover_(0[1-9]|1[0-2])\.jpg$')));
    });

    test('all 12 fallback cover assets exist and stay compact (< 250 KB total)', () {
      var totalBytes = 0;
      for (var i = 1; i <= FallbackCoverService.coverCount; i++) {
        final padded = i.toString().padLeft(2, '0');
        final file = File('assets/fallback_covers/cover_$padded.jpg');
        expect(file.existsSync(), isTrue, reason: 'Missing cover_$padded.jpg');
        final len = file.lengthSync();
        expect(len, greaterThan(1024));
        totalBytes += len;
      }
      expect(totalBytes, lessThan(250 * 1024));
    });
  });

  group('Library compact quality label formatting', () {
    test('shortens 320k 极高 and FLAC 无损 while keeping other labels intact', () {
      expect(formatLibraryQualityLabel('320k 极高'), '320k');
      expect(formatLibraryQualityLabel('320k极高'), '320k');
      expect(formatLibraryQualityLabel('FLAC 无损'), 'FLAC');
      expect(formatLibraryQualityLabel('FLAC无损'), 'FLAC');
      expect(formatLibraryQualityLabel('无损FLAC'), 'FLAC');
      expect(formatLibraryQualityLabel('Hi-Res 24bit'), 'Hi-Res 24bit');
      expect(formatLibraryQualityLabel('128k 标准'), '128k 标准');
    });
  });

  group('AlternativeSourcesSheet banner and best-match badge', () {
    testWidgets('shows strict-filter banner and best-match badge without overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final failedSong = Song(
        id: 'orig-1',
        name: '童话镇',
        artist: '小野来了',
        album: '',
        source: 'QQ音乐',
      );
      final task = DownloadTask(song: failedSong, preferLossless: true);
      final exactCandidate = Song(
        id: 'alt-1',
        name: '童话镇',
        artist: '小野来了',
        album: '',
        source: '酷我音乐',
        quality: 'Hi-Res 24bit',
        isLossless: true,
        durationSeconds: 256,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AlternativeSourcesSheet(
              task: task,
              searchLoader: (_) async => [exactCandidate],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已精准过滤：仅保留同名且同歌手的可用源'), findsOneWidget);
      expect(find.text('最佳匹配'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('ConverterTab presets and collapsible advanced parameters', () {
    testWidgets('renders 3 presets and expands advanced panel cleanly at 360px width', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: ConverterTab(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('通用 MP3'), findsOneWidget);
      expect(find.text('无损 FLAC'), findsOneWidget);
      expect(find.text('高清 M4A'), findsOneWidget);
      expect(find.text('立即开始转换'), findsOneWidget);
      // Advanced options are collapsed by default
      expect(find.text('目标输出格式'), findsNothing);

      // Tap FLAC preset and verify summary updates
      await tester.tap(find.text('无损 FLAC'));
      await tester.pumpAndSettle();
      expect(find.textContaining('FLAC · 无损 · 48.0 kHz'), findsOneWidget);

      // Expand custom parameters
      await tester.tap(find.text('自定义编码与导出参数'));
      await tester.pumpAndSettle();
      expect(find.text('目标输出格式'), findsOneWidget);
      expect(find.text('编码比特率'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
  group('resolvePlaylistCoverUrl 3-level fallback helper', () {
    Song makeSong(String id, String coverUrl) => Song(
          id: id,
          name: 'Song $id',
          artist: 'Artist $id',
          album: '',
          source: '网易云',
          coverUrl: coverUrl,
        );

    test('skips leading coverless songs and picks first valid song coverUrl', () {
      final pl = CustomPlaylist(
        id: 'pl1',
        name: '我的歌单',
        createTime: DateTime(2026, 1, 1),
        songs: [
          makeSong('1', ''),
          makeSong('2', '   '),
          makeSong('3', ' https://example.com/cover3.jpg '),
          makeSong('4', 'https://example.com/cover4.jpg'),
        ],
      );
      expect(resolvePlaylistCoverUrl(pl), 'https://example.com/cover3.jpg');
    });

    test('returns empty string when all songs have no cover or playlist is empty', () {
      final allCoverless = CustomPlaylist(
        id: 'pl2',
        name: '无封面歌单',
        createTime: DateTime(2026, 1, 1),
        songs: [makeSong('1', ''), makeSong('2', '  ')],
      );
      final emptyPl = CustomPlaylist(
        id: 'pl3',
        name: '空歌单',
        createTime: DateTime(2026, 1, 1),
        songs: const [],
      );
      expect(resolvePlaylistCoverUrl(allCoverless), '');
      expect(resolvePlaylistCoverUrl(emptyPl), '');
    });
  });
}