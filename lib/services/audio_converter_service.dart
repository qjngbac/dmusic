import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/return_code.dart';
import 'package:path_provider/path_provider.dart';

import '../models/song.dart';
import 'audio_inspector.dart';
import 'database_service.dart';

class ConversionEngineResult {
  final bool success;
  final bool cancelled;
  final String? errorMessage;

  const ConversionEngineResult({
    required this.success,
    this.cancelled = false,
    this.errorMessage,
  });
}

typedef ConversionProgressCallback = void Function(double progress);
typedef ConversionSessionCallback = void Function(int? sessionId);

typedef ConversionRunner = Future<ConversionEngineResult> Function({
  required File sourceFile,
  required File outputFile,
  required List<String> arguments,
  required int? totalDurationMs,
  required ConversionProgressCallback onProgress,
  required ConversionSessionCallback onSessionStarted,
});

typedef ConversionCanceller = Future<void> Function(int sessionId);

class ConversionTask {
  final File sourceFile;
  final String title;
  final String artist;
  final String targetFormat; // mp3, wav, flac, aac, m4a
  final String targetBitrate; // 320k, 256k, 192k, 128k, 64k
  final int sampleRate; // 44100, 48000
  final bool saveToLibrary;
  final bool exportToPublic;
  double progress = 0.0;
  String status = '等待中'; // 等待中, 转换中, 已完成, 已取消, 转换失败
  String? outputPath;
  String? exportedPublicPath;
  int outputSizeBytes = 0;
  bool isSavedToLibrary = false;
  String? errorMessage;
  int? sessionId;

  ConversionTask({
    required this.sourceFile,
    required this.title,
    required this.artist,
    required this.targetFormat,
    this.targetBitrate = '320k',
    this.sampleRate = 44100,
    this.saveToLibrary = true,
    this.exportToPublic = false,
  });

  bool get isInProgress => status == '等待中' || status == '转换中';
}

class AudioConverterService {
  static final AudioConverterService _instance =
      AudioConverterService._internal();
  factory AudioConverterService() => _instance;
  AudioConverterService._internal()
    : _runner = _defaultRunner,
      _canceller = _defaultCanceller;

  /// Creates an isolated instance for testing without touching the singleton.
  AudioConverterService.forTesting({
    required this._runner,
    ConversionCanceller? canceller,
  }) : _canceller = canceller ?? _defaultCanceller;

  static const Set<String> supportedFormats = {
    'mp3',
    'wav',
    'flac',
    'aac',
    'm4a',
  };

  static const Set<String> losslessFormats = {'wav', 'flac'};

  final ConversionRunner _runner;
  final ConversionCanceller _canceller;

  final List<ConversionTask> _tasks = [];
  final _tasksController = StreamController<List<ConversionTask>>.broadcast();

  List<ConversionTask> get tasks => List.unmodifiable(_tasks);
  Stream<List<ConversionTask>> get tasksStream => _tasksController.stream;

  /// Builds argument-safe FFmpeg flags (no shell quoting needed).
  static List<String> buildArguments({
    required String inputPath,
    required String outputPath,
    required String targetFormat,
    String targetBitrate = '320k',
    int sampleRate = 44100,
    bool keepMetadata = true,
  }) {
    final fmt = targetFormat.toLowerCase().trim();
    if (!supportedFormats.contains(fmt)) {
      throw ArgumentError.value(targetFormat, 'targetFormat', '不支持的目标音频格式');
    }
    final args = <String>[
      '-y',
      '-hide_banner',
      '-i',
      inputPath,
      '-vn',
      if (sampleRate > 0) ...['-ar', '$sampleRate'],
      if (!keepMetadata) ...['-map_metadata', '-1'],
    ];
    switch (fmt) {
      case 'mp3':
        args.addAll([
          '-c:a',
          'libmp3lame',
          '-b:a',
          targetBitrate,
          '-id3v2_version',
          '3',
        ]);
        break;
      case 'flac':
        args.addAll(['-c:a', 'flac', '-compression_level', '5']);
        break;
      case 'wav':
        args.addAll(['-c:a', 'pcm_s16le']);
        break;
      case 'aac':
        args.addAll(['-c:a', 'aac', '-b:a', targetBitrate, '-f', 'adts']);
        break;
      case 'm4a':
        args.addAll([
          '-c:a',
          'aac',
          '-b:a',
          targetBitrate,
          '-movflags',
          '+faststart',
        ]);
        break;
    }
    args.add(outputPath);
    return args;
  }

  static String sanitizeFileName(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return 'dmusic_audio';
    return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
  }

  static Future<int?> _probeDurationMs(File sourceFile) async {
    try {
      final session = await FFprobeKit.getMediaInformation(sourceFile.path);
      final info = session.getMediaInformation();
      final durationStr = info?.getDuration();
      if (durationStr != null) {
        final seconds = double.tryParse(durationStr);
        if (seconds != null && seconds > 0) {
          return (seconds * 1000).round();
        }
      }
    } catch (_) {}
    try {
      final info = await AudioInspector.inspect(sourceFile);
      if (info.durationSeconds > 0) {
        return info.durationSeconds * 1000;
      }
    } catch (_) {}
    return null;
  }

  static Future<ConversionEngineResult> _defaultRunner({
    required File sourceFile,
    required File outputFile,
    required List<String> arguments,
    required int? totalDurationMs,
    required ConversionProgressCallback onProgress,
    required ConversionSessionCallback onSessionStarted,
  }) async {
    final completer = Completer<ConversionEngineResult>();
    final session = await FFmpegKit.executeWithArgumentsAsync(
      arguments,
      (completedSession) async {
        final returnCode = await completedSession.getReturnCode();
        if (ReturnCode.isSuccess(returnCode)) {
          if (!completer.isCompleted) {
            completer.complete(const ConversionEngineResult(success: true));
          }
          return;
        }
        if (ReturnCode.isCancel(returnCode)) {
          if (!completer.isCompleted) {
            completer.complete(
              const ConversionEngineResult(success: false, cancelled: true),
            );
          }
          return;
        }
        String? message;
        try {
          final logs = await completedSession.getAllLogsAsString();
          if (logs != null && logs.trim().isNotEmpty) {
            final lines = logs
                .split('\n')
                .map((l) => l.trim())
                .where((l) => l.isNotEmpty)
                .toList();
            if (lines.isNotEmpty) {
              message = lines.last;
            }
          }
        } catch (_) {}
        if (!completer.isCompleted) {
          completer.complete(
            ConversionEngineResult(
              success: false,
              errorMessage: message ?? 'FFmpeg 退出码：${returnCode?.getValue()}',
            ),
          );
        }
      },
      null,
      (statistics) {
        if (totalDurationMs != null && totalDurationMs > 0) {
          final timeMs = statistics.getTime();
          if (timeMs > 0) {
            onProgress((timeMs / totalDurationMs).clamp(0.0, 0.99));
          }
        }
      },
    );
    onSessionStarted(session.getSessionId());
    return completer.future;
  }

  static Future<void> _defaultCanceller(int sessionId) =>
      FFmpegKit.cancel(sessionId);

  Future<void> cancelTask(ConversionTask task) async {
    final id = task.sessionId;
    if (id != null && task.isInProgress) {
      await _canceller(id);
    }
  }

  static String buildOutputStem({
    required String sourcePath,
    required String title,
    required String artist,
    String namePattern = 'orig',
  }) {
    final fileName = sourcePath.split(RegExp(r'[/\\]')).last;
    final dotIdx = fileName.lastIndexOf('.');
    final origBase = dotIdx > 0 ? fileName.substring(0, dotIdx) : fileName;
    final cleanTitle = title.trim().isEmpty ? origBase : title.trim();
    final cleanArtist = artist.trim();
    final raw = switch (namePattern) {
      'title-artist' =>
        cleanArtist.isEmpty ? cleanTitle : '$cleanTitle - $cleanArtist',
      'artist-title' =>
        cleanArtist.isEmpty ? cleanTitle : '$cleanArtist - $cleanTitle',
      _ => origBase.trim().isEmpty ? cleanTitle : origBase.trim(),
    };
    return sanitizeFileName(raw);
  }

  Future<ConversionTask> convertAudio({
    required File sourceFile,
    required String title,
    required String artist,
    required String targetFormat,
    String targetBitrate = '320k',
    int sampleRate = 44100,
    bool saveToLibrary = true,
    bool exportToPublic = false,
    String? customOutputDir,
    String namePattern = 'orig',
    String conflictPolicy = 'rename',
    bool keepMetadata = true,
    bool copyLyrics = false,
    bool deleteSourceAfterSuccess = false,
  }) async {
    final normalizedFormat = targetFormat.toLowerCase().trim();
    final task = ConversionTask(
      sourceFile: sourceFile,
      title: title,
      artist: artist,
      targetFormat: normalizedFormat,
      targetBitrate: targetBitrate,
      sampleRate: sampleRate,
      saveToLibrary: saveToLibrary,
      exportToPublic: exportToPublic,
    );

    _tasks.insert(0, task);
    _notify();

    File? tempOutput;
    try {
      if (!await sourceFile.exists()) {
        throw FileSystemException('源音频文件不存在', sourceFile.path);
      }
      if (!supportedFormats.contains(normalizedFormat)) {
        throw ArgumentError.value(
          targetFormat,
          'targetFormat',
          '不支持的目标音频格式：$targetFormat',
        );
      }

      task.status = '转换中';
      task.progress = 0.02;
      _notify();

      final tempDir = await getTemporaryDirectory();
      final outDir = Directory('${tempDir.path}/dmusic_converted');
      if (!await outDir.exists()) {
        await outDir.create(recursive: true);
      }
      final safeName = sanitizeFileName(title);
      final ts = DateTime.now().millisecondsSinceEpoch;
      tempOutput = File('${outDir.path}/${safeName}_$ts.$normalizedFormat');

      final totalDurationMs =
          identical(_runner, _defaultRunner) ? await _probeDurationMs(sourceFile) : null;

      final args = buildArguments(
        inputPath: sourceFile.path,
        outputPath: tempOutput.path,
        targetFormat: normalizedFormat,
        targetBitrate: targetBitrate,
        sampleRate: sampleRate,
        keepMetadata: keepMetadata,
      );

      final result = await _runner(
        sourceFile: sourceFile,
        outputFile: tempOutput,
        arguments: args,
        totalDurationMs: totalDurationMs,
        onProgress: (p) {
          if (task.status == '转换中') {
            task.progress = p;
            _notify();
          }
        },
        onSessionStarted: (sessionId) {
          task.sessionId = sessionId;
        },
      );

      if (result.cancelled) {
        if (await tempOutput.exists()) {
          await tempOutput.delete();
        }
        task.status = '已取消';
        task.errorMessage = '用户已取消转换';
        _notify();
        return task;
      }

      if (!result.success) {
        if (await tempOutput.exists()) {
          await tempOutput.delete();
        }
        throw StateError(result.errorMessage ?? '音频转码失败');
      }

      if (!await tempOutput.exists() || await tempOutput.length() == 0) {
        throw StateError('转换完成但未生成有效输出文件');
      }

      final info = await AudioInspector.inspect(tempOutput);
      if (!info.isValid || info.hasVideo) {
        await tempOutput.delete();
        throw const FormatException('转换结果未通过音频完整性校验');
      }

      task.outputPath = tempOutput.path;
      task.outputSizeBytes = info.fileSizeBytes;
      task.progress = 1.0;
      task.status = '已完成';
      _notify();

      if (saveToLibrary) {
        try {
          await saveTaskToAppLibrary(task);
        } catch (e) {
          task.errorMessage = '转换成功，但存入曲库失败：$e';
          _notify();
        }
      }

      if (exportToPublic) {
        try {
          await exportTaskToPublic(
            task,
            customOutputDir: customOutputDir,
            namePattern: namePattern,
            conflictPolicy: conflictPolicy,
            copyLyrics: copyLyrics,
          );
        } catch (e) {
          final existing = task.errorMessage;
          task.errorMessage = existing == null
              ? '转换成功，但导出到公共目录失败：$e'
              : '$existing；导出失败：$e';
          _notify();
        }
      }

      if (deleteSourceAfterSuccess &&
          task.errorMessage == null &&
          (saveToLibrary || task.exportedPublicPath != null)) {
        try {
          final srcPath = sourceFile.path;
          if (srcPath != task.outputPath &&
              srcPath != task.exportedPublicPath &&
              await sourceFile.exists()) {
            await sourceFile.delete();
          }
        } catch (_) {}
      }

      return task;
    } catch (error) {
      if (tempOutput != null &&
          task.outputPath == null &&
          await tempOutput.exists()) {
        try {
          await tempOutput.delete();
        } catch (_) {}
      }
      task.status = '转换失败';
      task.errorMessage = error.toString();
      _notify();
      rethrow;
    }
  }

  /// 手动或自动将转换任务文件导出到外部公共存储
  Future<String?> exportTaskToPublic(
    ConversionTask task, {
    String? customOutputDir,
    String namePattern = 'orig',
    String conflictPolicy = 'rename',
    bool copyLyrics = false,
  }) async {
    final path = task.outputPath;
    if (path == null || !File(path).existsSync()) {
      throw FileSystemException('转换结果不存在', path);
    }
    final src = File(path);

    final targetDirs = <Directory>[
      if (customOutputDir != null && customOutputDir.trim().isNotEmpty)
        Directory(customOutputDir.trim()),
      Directory('/storage/emulated/0/Music/DMusic'),
      Directory('/storage/emulated/0/Music'),
      Directory('/storage/emulated/0/Download/DMusic'),
      Directory('/storage/emulated/0/Download'),
    ];

    final ext = task.targetFormat.toLowerCase().trim();
    final stem = buildOutputStem(
      sourcePath: task.sourceFile.path,
      title: task.title,
      artist: task.artist,
      namePattern: namePattern,
    );

    for (final dir in targetDirs) {
      try {
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        var destStem = stem;
        var dest = File('${dir.path}/$destStem.$ext');
        if (await dest.exists()) {
          if (conflictPolicy == 'skip') {
            task.exportedPublicPath = dest.path;
            _notify();
            return dest.path;
          } else if (conflictPolicy != 'overwrite') {
            var counter = 1;
            while (await dest.exists()) {
              destStem = '$stem ($counter)';
              dest = File('${dir.path}/$destStem.$ext');
              counter++;
            }
          }
        }
        await src.copy(dest.path);
        if (copyLyrics) {
          try {
            final srcPath = task.sourceFile.path;
            final dotIdx = srcPath.lastIndexOf('.');
            final lrcSrc = File(
              '${dotIdx > 0 ? srcPath.substring(0, dotIdx) : srcPath}.lrc',
            );
            if (await lrcSrc.exists()) {
              await lrcSrc.copy('${dir.path}/$destStem.lrc');
            }
          } catch (_) {}
        }
        task.exportedPublicPath = dest.path;
        _notify();
        return dest.path;
      } catch (_) {}
    }
    return null;
  }

  /// 手动将尚未存入软件曲库的任务补存入曲库
  Future<Song?> saveTaskToAppLibrary(ConversionTask task) async {
    final path = task.outputPath;
    if (path == null || !File(path).existsSync()) {
      throw FileSystemException('转换结果不存在', path);
    }
    final file = File(path);
    final info = await AudioInspector.inspect(file);
    if (!info.isValid || info.hasVideo) {
      throw const FormatException('转换结果不是有效音频');
    }

    final newSong = Song(
      id: 'conv_${DateTime.now().millisecondsSinceEpoch}',
      name: '${task.title} [${task.targetFormat.toUpperCase()}]',
      artist: task.artist.isEmpty ? '本地转换' : task.artist,
      album: '格式转换工作台',
      source: '本地转换',
      quality: info.qualityLabel,
      isLossless: info.isLossless,
      durationSeconds: info.durationSeconds,
      localFilePath: file.path,
      fileSizeBytes: info.fileSizeBytes,
    );
    final registered = await DatabaseService().addDownload(newSong, file);
    task.outputPath = registered.localFilePath ?? file.path;
    task.outputSizeBytes = registered.fileSizeBytes;
    task.isSavedToLibrary = true;
    _notify();
    return registered;
  }

  void _notify() {
    _tasksController.add(List.from(_tasks));
  }
}
