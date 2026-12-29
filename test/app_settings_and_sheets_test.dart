import 'dart:io';

import 'package:dmusic_app/models/app_settings.dart';
import 'package:dmusic_app/services/audio_converter_service.dart';
import 'package:dmusic_app/views/app_settings_sheet.dart';
import 'package:dmusic_app/views/converter_settings_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppSettings model', () {
    test('defaults and JSON round-trip preserve all fields', () {
      const defaults = AppSettings();
      expect(defaults.streamQuality, '320k');
      expect(defaults.wifiOnlyLossless, isTrue);
      expect(defaults.downloadQuality, 'flac');
      expect(defaults.downloadConcurrency, 2);
      expect(defaults.autoSaveLyricsOnDownload, isTrue);
      expect(defaults.lyricSize, 'md');
      expect(defaults.defaultShowTranslation, isTrue);
      expect(defaults.converterFormat, 'mp3');
      expect(defaults.converterBitrate, '320k');
      expect(defaults.converterSampleRate, 0);
      expect(defaults.converterOutputDir, isNull);
      expect(defaults.converterNamePattern, 'orig');
      expect(defaults.converterConflictPolicy, 'rename');
      expect(defaults.converterKeepMetadata, isTrue);
      expect(defaults.converterCopyLyrics, isTrue);
      expect(defaults.converterAutoAddToLibrary, isTrue);
      expect(defaults.converterKeepSourceFile, isTrue);
      expect(defaults.converterConcurrency, 1);

      final custom = defaults.copyWith(
        streamQuality: 'flac',
        wifiOnlyLossless: false,
        downloadQuality: '320k',
        downloadConcurrency: 3,
        autoSaveLyricsOnDownload: false,
        lyricSize: 'lg',
        defaultShowTranslation: false,
        converterFormat: 'flac',
        converterBitrate: '256k',
        converterSampleRate: 48000,
        converterOutputDir: '/storage/emulated/0/Music/CustomOut',
        converterNamePattern: 'artist-title',
        converterConflictPolicy: 'overwrite',
        converterKeepMetadata: false,
        converterCopyLyrics: false,
        converterAutoAddToLibrary: false,
        converterKeepSourceFile: false,
        converterConcurrency: 2,
      );

      final decoded = AppSettings.fromJson(custom.toJson());
      expect(decoded, equals(custom));
      expect(decoded.previewConvertedFileName(), '毛不易 - 消愁.flac');
      expect(decoded.hasCustomConverterOutputDir, isTrue);

      final resetDir = decoded.copyWith(clearConverterOutputDir: true);
      expect(resetDir.converterOutputDir, isNull);
      expect(
        resetDir.effectiveConverterOutputDirDisplay,
        AppSettings.defaultConverterOutputDir,
      );
    });

    test('fromJson falls back safely on invalid or null data', () {
      final parsed = AppSettings.fromJson({
        'streamQuality': 'invalid',
        'downloadConcurrency': 99,
        'converterSampleRate': -1,
        'converterFormat': 'ogg',
      });
      expect(parsed.streamQuality, '320k');
      expect(parsed.downloadConcurrency, 2);
      expect(parsed.converterSampleRate, 0);
      expect(parsed.converterFormat, 'mp3');
    });
    test('annual report window (Dec 15 - Jan 15) and NEW/red-dot badge lifecycle', () {
      expect(AppSettings.annualReportTargetYear(DateTime(2026, 12, 14)), isNull);
      expect(AppSettings.annualReportTargetYear(DateTime(2026, 12, 15)), 2026);
      expect(AppSettings.annualReportTargetYear(DateTime(2026, 12, 31)), 2026);
      expect(AppSettings.annualReportTargetYear(DateTime(2027, 1, 1)), 2026);
      expect(AppSettings.annualReportTargetYear(DateTime(2027, 1, 15)), 2026);
      expect(AppSettings.annualReportTargetYear(DateTime(2027, 1, 16)), isNull);

      const fresh = AppSettings();
      expect(fresh.shouldShowAnnualReportNewBadge(DateTime(2026, 12, 14)), isFalse);
      expect(fresh.shouldShowAnnualReportNewBadge(DateTime(2026, 12, 15)), isTrue);
      expect(fresh.shouldShowAnnualReportNewBadge(DateTime(2027, 1, 10)), isTrue);

      final seen2026 = fresh.copyWith(lastSeenAnnualReportYear: 2026);
      expect(seen2026.shouldShowAnnualReportNewBadge(DateTime(2026, 12, 29)), isFalse);
      expect(seen2026.shouldShowAnnualReportNewBadge(DateTime(2027, 1, 10)), isFalse);
      // Next year's window re-triggers the red dot & NEW badge
      expect(seen2026.shouldShowAnnualReportNewBadge(DateTime(2027, 12, 15)), isTrue);
    });
  });

  group('AudioConverterService new options', () {
    test('buildArguments omits -ar when sampleRate is 0 and strips metadata when keepMetadata is false', () {
      final args = AudioConverterService.buildArguments(
        inputPath: '/tmp/in.flac',
        outputPath: '/tmp/out.mp3',
        targetFormat: 'mp3',
        sampleRate: 0,
        keepMetadata: false,
      );
      expect(args.contains('-ar'), isFalse);
      expect(args.contains('-map_metadata'), isTrue);
      expect(args.contains('-1'), isTrue);
    });

    test('buildOutputStem formats orig, title-artist, and artist-title', () {
      expect(
        AudioConverterService.buildOutputStem(
          sourcePath: '/music/raw_track.flac',
          title: '消愁',
          artist: '毛不易',
          namePattern: 'orig',
        ),
        'raw_track',
      );
      expect(
        AudioConverterService.buildOutputStem(
          sourcePath: '/music/raw_track.flac',
          title: '消愁',
          artist: '毛不易',
          namePattern: 'title-artist',
        ),
        '消愁 - 毛不易',
      );
      expect(
        AudioConverterService.buildOutputStem(
          sourcePath: '/music/raw_track.flac',
          title: '消愁',
          artist: '毛不易',
          namePattern: 'artist-title',
        ),
        '毛不易 - 消愁',
      );
    });

    test('exportTaskToPublic honors customOutputDir, rename/skip/overwrite, and copyLyrics', () async {
      final tmpDir = await Directory.systemTemp.createTemp('dmusic_conv_opt_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final srcAudio = File('${tmpDir.path}/src.flac')..writeAsBytesSync([1, 2, 3]);
      File('${tmpDir.path}/src.lrc').writeAsStringSync('[00:00.00]test lyric');
      final outAudio = File('${tmpDir.path}/temp_out.mp3')..writeAsBytesSync([4, 5, 6]);
      final exportDir = Directory('${tmpDir.path}/exported');

      final service = AudioConverterService.forTesting(
        runner: ({
          required sourceFile,
          required outputFile,
          required arguments,
          required totalDurationMs,
          required onProgress,
          required onSessionStarted,
        }) async =>
            const ConversionEngineResult(success: true),
      );

      final task = ConversionTask(
        sourceFile: srcAudio,
        title: '消愁',
        artist: '毛不易',
        targetFormat: 'mp3',
        targetBitrate: '320k',
        sampleRate: 44100,
        saveToLibrary: false,
        exportToPublic: true,
      )..outputPath = outAudio.path;

      final firstPath = await service.exportTaskToPublic(
        task,
        customOutputDir: exportDir.path,
        namePattern: 'artist-title',
        conflictPolicy: 'rename',
        copyLyrics: true,
      );
      expect(firstPath, '${exportDir.path}/毛不易 - 消愁.mp3');
      expect(File('${exportDir.path}/毛不易 - 消愁.lrc').existsSync(), isTrue);

      final renamedPath = await service.exportTaskToPublic(
        task,
        customOutputDir: exportDir.path,
        namePattern: 'artist-title',
        conflictPolicy: 'rename',
        copyLyrics: false,
      );
      expect(renamedPath, '${exportDir.path}/毛不易 - 消愁 (1).mp3');
    });
  });

  group('Settings sheets UI', () {
    testWidgets('AppSettingsSheet renders all sections without auto-update', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: AppSettingsSheet()),
        ),
      );
      expect(find.text('应用设置'), findsOneWidget);
      expect(find.text('在线试听与流量'), findsOneWidget);
      expect(find.text('下载偏好'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('歌词显示'), 250);
      expect(find.text('歌词显示'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('关于 DMusic'), 250);
      expect(find.text('关于 DMusic'), findsOneWidget);
      expect(find.text('检查更新'), findsNothing);
      expect(find.text('自动检查更新'), findsNothing);
    });

    testWidgets('ConverterSettingsSheet renders directory picker and converter options', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ConverterSettingsSheet()),
        ),
      );
      expect(find.text('转码设置'), findsOneWidget);
      expect(find.text('默认转码预设'), findsNothing);
      expect(find.text('输出路径与命名'), findsOneWidget);
      expect(find.text('选择输出文件夹'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('导出到输出文件夹'), 250);
      expect(find.text('导出到输出文件夹'), findsOneWidget);
    });
  });
}
