import 'dart:io';

import 'package:dmusic_app/services/audio_converter_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'audio_fixtures.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
  @override
  Future<List<String>?> getExternalStoragePaths({
    StorageDirectory? type,
  }) async => [path];
}

void main() {
  test('buildArguments generates proper codec flags for all 5 formats', () {
    final mp3 = AudioConverterService.buildArguments(
      inputPath: '/tmp/周杰伦 - 晴天 (Live).flac',
      outputPath: '/tmp/out.mp3',
      targetFormat: 'mp3',
      targetBitrate: '320k',
      sampleRate: 48000,
    );
    expect(mp3, containsAllInOrder(['-i', '/tmp/周杰伦 - 晴天 (Live).flac']));
    expect(mp3, containsAllInOrder(['-c:a', 'libmp3lame', '-b:a', '320k']));
    expect(mp3, containsAllInOrder(['-ar', '48000']));
    expect(mp3.last, '/tmp/out.mp3');

    final flac = AudioConverterService.buildArguments(
      inputPath: '/tmp/a.wav',
      outputPath: '/tmp/out.flac',
      targetFormat: 'flac',
      sampleRate: 44100,
    );
    expect(flac, containsAllInOrder(['-c:a', 'flac']));
    expect(flac, isNot(contains('-b:a')));

    final wav = AudioConverterService.buildArguments(
      inputPath: '/tmp/a.flac',
      outputPath: '/tmp/out.wav',
      targetFormat: 'wav',
      sampleRate: 44100,
    );
    expect(wav, containsAllInOrder(['-c:a', 'pcm_s16le']));
    expect(wav, isNot(contains('-b:a')));

    final aac = AudioConverterService.buildArguments(
      inputPath: '/tmp/a.wav',
      outputPath: '/tmp/out.aac',
      targetFormat: 'aac',
      targetBitrate: '192k',
    );
    expect(aac, containsAllInOrder(['-c:a', 'aac', '-b:a', '192k', '-f', 'adts']));

    final m4a = AudioConverterService.buildArguments(
      inputPath: '/tmp/a.wav',
      outputPath: '/tmp/out.m4a',
      targetFormat: 'm4a',
      targetBitrate: '256k',
    );
    expect(
      m4a,
      containsAllInOrder(['-c:a', 'aac', '-b:a', '256k', '-movflags', '+faststart']),
    );

    expect(
      () => AudioConverterService.buildArguments(
        inputPath: '/tmp/a.wav',
        outputPath: '/tmp/out.xyz',
        targetFormat: 'xyz',
      ),
      throwsArgumentError,
    );
  });

  test('successful conversion verifies output, reports progress, and completes', () async {
    final directory = await Directory.systemTemp.createTemp('dmusic-conv-ok-');
    PathProviderPlatform.instance = _Paths(directory.path);
    final source = await File('${directory.path}/source.wav').writeAsBytes(wavFixture());
    try {
      final service = AudioConverterService.forTesting(
        runner: ({
          required sourceFile,
          required outputFile,
          required arguments,
          required totalDurationMs,
          required onProgress,
          required onSessionStarted,
        }) async {
          onSessionStarted(42);
          onProgress(0.5);
          await outputFile.writeAsBytes(wavFixture());
          return const ConversionEngineResult(success: true);
        },
      );

      final task = await service.convertAudio(
        sourceFile: source,
        title: '测试歌曲',
        artist: '歌手',
        targetFormat: 'wav',
        sampleRate: 48000,
        saveToLibrary: false,
        exportToPublic: false,
      );

      expect(task.status, '已完成');
      expect(task.progress, 1.0);
      expect(task.sessionId, 42);
      expect(task.outputPath, isNotNull);
      expect(File(task.outputPath!).existsSync(), isTrue);
      expect(task.outputSizeBytes, greaterThan(0));
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('failed conversion deletes temporary file and records error', () async {
    final directory = await Directory.systemTemp.createTemp('dmusic-conv-fail-');
    PathProviderPlatform.instance = _Paths(directory.path);
    final source = await File('${directory.path}/source.wav').writeAsBytes(wavFixture());
    File? writtenTemp;
    try {
      final service = AudioConverterService.forTesting(
        runner: ({
          required sourceFile,
          required outputFile,
          required arguments,
          required totalDurationMs,
          required onProgress,
          required onSessionStarted,
        }) async {
          writtenTemp = outputFile;
          await outputFile.writeAsBytes([1, 2, 3]);
          return const ConversionEngineResult(
            success: false,
            errorMessage: 'simulated codec error',
          );
        },
      );

      await expectLater(
        service.convertAudio(
          sourceFile: source,
          title: 'Bad',
          artist: 'Artist',
          targetFormat: 'mp3',
          saveToLibrary: false,
        ),
        throwsStateError,
      );
      expect(service.tasks.first.status, '转换失败');
      expect(service.tasks.first.errorMessage, contains('simulated codec error'));
      expect(writtenTemp?.existsSync(), isFalse);
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('cancelled conversion removes temp file and marks task cancelled', () async {
    final directory = await Directory.systemTemp.createTemp('dmusic-conv-cancel-');
    PathProviderPlatform.instance = _Paths(directory.path);
    final source = await File('${directory.path}/source.wav').writeAsBytes(wavFixture());
    int? cancelledSessionId;
    try {
      final service = AudioConverterService.forTesting(
        canceller: (id) async {
          cancelledSessionId = id;
        },
        runner: ({
          required sourceFile,
          required outputFile,
          required arguments,
          required totalDurationMs,
          required onProgress,
          required onSessionStarted,
        }) async {
          onSessionStarted(77);
          await outputFile.writeAsBytes([1, 2, 3]);
          return const ConversionEngineResult(success: false, cancelled: true);
        },
      );

      final task = await service.convertAudio(
        sourceFile: source,
        title: 'CancelMe',
        artist: 'Artist',
        targetFormat: 'flac',
        saveToLibrary: false,
      );
      expect(task.status, '已取消');
      expect(task.outputPath, isNull);
      await service.cancelTask(task);
      expect(cancelledSessionId, isNull); // already cancelled, no extra call
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
