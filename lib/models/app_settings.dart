class AppSettings {
  static const String defaultConverterOutputDir = '/storage/emulated/0/Music/DMusic';

  // 应用设置：在线试听与流量
  final String streamQuality; // '128k' | '320k' | 'flac'
  final bool wifiOnlyLossless;

  // 应用设置：下载偏好
  final String downloadQuality; // '320k' | 'flac'
  final int downloadConcurrency; // 1 | 2 | 3
  final bool autoSaveLyricsOnDownload;

  // 应用设置：歌词显示
  final String lyricSize; // 'sm' | 'md' | 'lg'
  final bool defaultShowTranslation;

  // 转码设置：默认转码预设
  final String converterFormat; // 'mp3' | 'flac' | 'm4a' | 'wav'
  final String converterBitrate; // '192k' | '256k' | '320k'
  final int converterSampleRate; // 0(原样) | 44100 | 48000

  // 转码设置：输出路径与命名
  final String? converterOutputDir; // null 或空字符串表示使用默认目录
  final String converterNamePattern; // 'orig' | 'title-artist' | 'artist-title'
  final String converterConflictPolicy; // 'rename' | 'skip' | 'overwrite'

  // 转码设置：标签与封面继承
  final bool converterKeepMetadata;
  final bool converterCopyLyrics;

  // 转码设置：转码后行为与性能
  final bool converterAutoAddToLibrary;
  final bool converterExportToPublic;
  final bool converterKeepSourceFile;
  final int converterConcurrency; // 1 | 2

  // 年度报告提醒状态：记录已查看过的年度报告年份
  final int? lastSeenAnnualReportYear;

  const AppSettings({
    this.streamQuality = '320k',
    this.wifiOnlyLossless = true,
    this.downloadQuality = 'flac',
    this.downloadConcurrency = 2,
    this.autoSaveLyricsOnDownload = true,
    this.lyricSize = 'md',
    this.defaultShowTranslation = true,
    this.converterFormat = 'mp3',
    this.converterBitrate = '320k',
    this.converterSampleRate = 0,
    this.converterOutputDir,
    this.converterNamePattern = 'orig',
    this.converterConflictPolicy = 'rename',
    this.converterKeepMetadata = true,
    this.converterCopyLyrics = true,
    this.converterAutoAddToLibrary = true,
    this.converterExportToPublic = true,
    this.converterKeepSourceFile = true,
    this.converterConcurrency = 1,
    this.lastSeenAnnualReportYear,
  });

  /// 每年 12 月 15 日 ~ 次年 1 月 15 日开放年度报告入口：
  /// - 12 月 15 日 ~ 12 月 31 日：展示当年年度报告
  /// - 次年 1 月 1 日 ~ 1 月 15 日：展示刚结束的上一年年度报告
  /// - 其余日期返回 null（隐藏入口）
  static int? annualReportTargetYear([DateTime? now]) {
    final d = now ?? DateTime.now();
    if (d.month == 12 && d.day >= 15) return d.year;
    if (d.month == 1 && d.day <= 15) return d.year - 1;
    return null;
  }

  static bool isAnnualReportWindow([DateTime? now]) =>
      annualReportTargetYear(now) != null;

  bool shouldShowAnnualReportNewBadge([DateTime? now]) {
    final targetYear = annualReportTargetYear(now);
    return targetYear != null && lastSeenAnnualReportYear != targetYear;
  }

  double get lyricActiveFontSize => switch (lyricSize) {
        'sm' => 16.0,
        'lg' => 21.5,
        _ => 18.5,
      };

  double get lyricInactiveFontSize => switch (lyricSize) {
        'sm' => 13.0,
        'lg' => 16.5,
        _ => 14.5,
      };

  double get lyricTranslationActiveFontSize => switch (lyricSize) {
        'sm' => 12.0,
        'lg' => 15.5,
        _ => 13.5,
      };

  double get lyricTranslationInactiveFontSize => switch (lyricSize) {
        'sm' => 11.0,
        'lg' => 13.5,
        _ => 12.0,
      };

  bool get hasCustomConverterOutputDir =>
      converterOutputDir != null && converterOutputDir!.trim().isNotEmpty;

  String get effectiveConverterOutputDirDisplay => hasCustomConverterOutputDir
      ? converterOutputDir!.trim()
      : defaultConverterOutputDir;

  String previewConvertedFileName({
    String origBase = '消愁',
    String title = '消愁',
    String artist = '毛不易',
  }) {
    final ext = converterFormat.toLowerCase();
    final stem = switch (converterNamePattern) {
      'title-artist' => '$title - $artist',
      'artist-title' => '$artist - $title',
      _ => origBase,
    };
    return '$stem.$ext';
  }

  AppSettings copyWith({
    String? streamQuality,
    bool? wifiOnlyLossless,
    String? downloadQuality,
    int? downloadConcurrency,
    bool? autoSaveLyricsOnDownload,
    String? lyricSize,
    bool? defaultShowTranslation,
    String? converterFormat,
    String? converterBitrate,
    int? converterSampleRate,
    String? converterOutputDir,
    bool clearConverterOutputDir = false,
    String? converterNamePattern,
    String? converterConflictPolicy,
    bool? converterKeepMetadata,
    bool? converterCopyLyrics,
    bool? converterAutoAddToLibrary,
    bool? converterExportToPublic,
    bool? converterKeepSourceFile,
    int? converterConcurrency,
    int? lastSeenAnnualReportYear,
  }) {
    return AppSettings(
      streamQuality: streamQuality ?? this.streamQuality,
      wifiOnlyLossless: wifiOnlyLossless ?? this.wifiOnlyLossless,
      downloadQuality: downloadQuality ?? this.downloadQuality,
      downloadConcurrency: downloadConcurrency ?? this.downloadConcurrency,
      autoSaveLyricsOnDownload:
          autoSaveLyricsOnDownload ?? this.autoSaveLyricsOnDownload,
      lyricSize: lyricSize ?? this.lyricSize,
      defaultShowTranslation:
          defaultShowTranslation ?? this.defaultShowTranslation,
      converterFormat: converterFormat ?? this.converterFormat,
      converterBitrate: converterBitrate ?? this.converterBitrate,
      converterSampleRate: converterSampleRate ?? this.converterSampleRate,
      converterOutputDir: clearConverterOutputDir
          ? null
          : (converterOutputDir ?? this.converterOutputDir),
      converterNamePattern: converterNamePattern ?? this.converterNamePattern,
      converterConflictPolicy:
          converterConflictPolicy ?? this.converterConflictPolicy,
      converterKeepMetadata:
          converterKeepMetadata ?? this.converterKeepMetadata,
      converterCopyLyrics: converterCopyLyrics ?? this.converterCopyLyrics,
      converterAutoAddToLibrary:
          converterAutoAddToLibrary ?? this.converterAutoAddToLibrary,
      converterExportToPublic:
          converterExportToPublic ?? this.converterExportToPublic,
      converterKeepSourceFile:
          converterKeepSourceFile ?? this.converterKeepSourceFile,
      converterConcurrency: converterConcurrency ?? this.converterConcurrency,
      lastSeenAnnualReportYear:
          lastSeenAnnualReportYear ?? this.lastSeenAnnualReportYear,
    );
  }

  Map<String, dynamic> toJson() => {
        'streamQuality': streamQuality,
        'wifiOnlyLossless': wifiOnlyLossless,
        'downloadQuality': downloadQuality,
        'downloadConcurrency': downloadConcurrency,
        'autoSaveLyricsOnDownload': autoSaveLyricsOnDownload,
        'lyricSize': lyricSize,
        'defaultShowTranslation': defaultShowTranslation,
        'converterFormat': converterFormat,
        'converterBitrate': converterBitrate,
        'converterSampleRate': converterSampleRate,
        'converterOutputDir': converterOutputDir,
        'converterNamePattern': converterNamePattern,
        'converterConflictPolicy': converterConflictPolicy,
        'converterKeepMetadata': converterKeepMetadata,
        'converterCopyLyrics': converterCopyLyrics,
        'converterAutoAddToLibrary': converterAutoAddToLibrary,
        'converterExportToPublic': converterExportToPublic,
        'converterKeepSourceFile': converterKeepSourceFile,
        'converterConcurrency': converterConcurrency,
        'lastSeenAnnualReportYear': lastSeenAnnualReportYear,
      };

  static String _validString(
    dynamic raw,
    Set<String> allowed,
    String fallback,
  ) {
    final s = raw?.toString().trim() ?? '';
    return allowed.contains(s) ? s : fallback;
  }

  static int _validInt(dynamic raw, Set<int> allowed, int fallback) {
    final v = (raw is num) ? raw.toInt() : int.tryParse(raw?.toString() ?? '');
    return (v != null && allowed.contains(v)) ? v : fallback;
  }

  factory AppSettings.fromJson(dynamic raw) {
    if (raw is! Map) return const AppSettings();
    final map = Map<String, dynamic>.from(raw);
    final rawDir = map['converterOutputDir']?.toString().trim();
    return AppSettings(
      streamQuality: _validString(
        map['streamQuality'],
        const {'128k', '320k', 'flac'},
        '320k',
      ),
      wifiOnlyLossless: map['wifiOnlyLossless'] is bool
          ? map['wifiOnlyLossless'] as bool
          : true,
      downloadQuality: _validString(
        map['downloadQuality'],
        const {'320k', 'flac'},
        'flac',
      ),
      downloadConcurrency: _validInt(
        map['downloadConcurrency'],
        const {1, 2, 3},
        2,
      ),
      autoSaveLyricsOnDownload: map['autoSaveLyricsOnDownload'] is bool
          ? map['autoSaveLyricsOnDownload'] as bool
          : true,
      lyricSize: _validString(
        map['lyricSize'],
        const {'sm', 'md', 'lg'},
        'md',
      ),
      defaultShowTranslation: map['defaultShowTranslation'] is bool
          ? map['defaultShowTranslation'] as bool
          : true,
      converterFormat: _validString(
        map['converterFormat'],
        const {'mp3', 'flac', 'm4a', 'wav'},
        'mp3',
      ),
      converterBitrate: _validString(
        map['converterBitrate'],
        const {'192k', '256k', '320k'},
        '320k',
      ),
      converterSampleRate: _validInt(
        map['converterSampleRate'],
        const {0, 44100, 48000},
        0,
      ),
      converterOutputDir:
          (rawDir != null && rawDir.isNotEmpty) ? rawDir : null,
      converterNamePattern: _validString(
        map['converterNamePattern'],
        const {'orig', 'title-artist', 'artist-title'},
        'orig',
      ),
      converterConflictPolicy: _validString(
        map['converterConflictPolicy'],
        const {'rename', 'skip', 'overwrite'},
        'rename',
      ),
      converterKeepMetadata: map['converterKeepMetadata'] is bool
          ? map['converterKeepMetadata'] as bool
          : true,
      converterCopyLyrics: map['converterCopyLyrics'] is bool
          ? map['converterCopyLyrics'] as bool
          : true,
      converterAutoAddToLibrary: map['converterAutoAddToLibrary'] is bool
          ? map['converterAutoAddToLibrary'] as bool
          : true,
      converterExportToPublic: map['converterExportToPublic'] is bool
          ? map['converterExportToPublic'] as bool
          : true,
      converterKeepSourceFile: map['converterKeepSourceFile'] is bool
          ? map['converterKeepSourceFile'] as bool
          : true,
      converterConcurrency: _validInt(
        map['converterConcurrency'],
        const {1, 2},
        1,
      ),
      lastSeenAnnualReportYear: (map['lastSeenAnnualReportYear'] is num)
          ? (map['lastSeenAnnualReportYear'] as num).toInt()
          : int.tryParse(map['lastSeenAnnualReportYear']?.toString() ?? ''),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppSettings &&
          streamQuality == other.streamQuality &&
          wifiOnlyLossless == other.wifiOnlyLossless &&
          downloadQuality == other.downloadQuality &&
          downloadConcurrency == other.downloadConcurrency &&
          autoSaveLyricsOnDownload == other.autoSaveLyricsOnDownload &&
          lyricSize == other.lyricSize &&
          defaultShowTranslation == other.defaultShowTranslation &&
          converterFormat == other.converterFormat &&
          converterBitrate == other.converterBitrate &&
          converterSampleRate == other.converterSampleRate &&
          converterOutputDir == other.converterOutputDir &&
          converterNamePattern == other.converterNamePattern &&
          converterConflictPolicy == other.converterConflictPolicy &&
          converterKeepMetadata == other.converterKeepMetadata &&
          converterCopyLyrics == other.converterCopyLyrics &&
          converterAutoAddToLibrary == other.converterAutoAddToLibrary &&
          converterExportToPublic == other.converterExportToPublic &&
          converterKeepSourceFile == other.converterKeepSourceFile &&
          converterConcurrency == other.converterConcurrency &&
          lastSeenAnnualReportYear == other.lastSeenAnnualReportYear;

  @override
  int get hashCode => Object.hash(
        streamQuality,
        wifiOnlyLossless,
        downloadQuality,
        downloadConcurrency,
        autoSaveLyricsOnDownload,
        lyricSize,
        defaultShowTranslation,
        converterFormat,
        converterBitrate,
        converterSampleRate,
        converterOutputDir,
        converterNamePattern,
        converterConflictPolicy,
        converterKeepMetadata,
        converterCopyLyrics,
        converterAutoAddToLibrary,
        converterExportToPublic,
        converterKeepSourceFile,
        converterConcurrency,
        lastSeenAnnualReportYear,
      );
}
