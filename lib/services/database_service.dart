import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../models/library_backup.dart';
import '../models/song.dart';
import '../models/playlist.dart';
import '../models/app_settings.dart';
import '../models/search_preferences.dart';
import 'artist_playlist_planner.dart';
import 'audio_inspector.dart';
import 'download_service.dart';
import 'player_service.dart';

typedef ExportedMusicFile = ({Song song, String path, int bytes});

enum DownloadMatchStatus {
  notDownloaded, // 未下载
  exactMatch,    // 完全匹配（同一版本已在曲库）
  baseTitleMatch // 同名异版（去括号后主歌名一致，如原版 vs Live版）
}

class DownloadMatchResult {
  final DownloadMatchStatus status;
  final Song? matchedSong;
  final bool canUpgrade; // 是否本地音质低于当前线上版本（可升级无损）

  const DownloadMatchResult({
    required this.status,
    this.matchedSong,
    this.canUpgrade = false,
  });

  bool get isDownloaded => status != DownloadMatchStatus.notDownloaded;
  bool get isExact => status == DownloadMatchStatus.exactMatch;
  bool get isVariant => status == DownloadMatchStatus.baseTitleMatch;
}

class DatabaseService {
  static final DatabaseService _instance = DatabaseService._internal();
  factory DatabaseService() => _instance;
  DatabaseService._internal();

  bool _initialized = false;
  Future<void>? _initFuture;
  File? _dbFile;
  int _playlistIdSeq = 0;
  List<CustomPlaylist>? _artistClassificationSnapshot;

  static const List<String> defaultSources = ['网易云', 'QQ音乐', '酷狗音乐', '酷我音乐', '咪咕音乐', '哔哩哔哩', '汽水音乐'];
  static const Map<String, String> unavailableSources = {
    '汽水音乐': '官方签名风控升级，接口暂无法匿名获取',
  };
  static List<String> get availableSources =>
      defaultSources.where((s) => !unavailableSources.containsKey(s)).toList(growable: false);

  final List<Song> _downloads = [];
  // Unreadable/uncertain old files keep their recovery metadata on disk.
  final List<Song> _unverifiedDownloads = [];
  static const int _inspectorVersion = 3;
  final Map<String, String> _verifiedFileFingerprints = {};
  final Map<String, String> _unverifiedFileFingerprints = {};
  final List<Song> _favorites = [];
  final List<Song> _history = [];
  final List<String> _searchHistory = [];
  final List<CustomPlaylist> _playlists = [];
  List<String> _enabledSources = List.from(availableSources);
  SearchPreferences _searchPreferences = SearchPreferences();
  AppSettings _appSettings = const AppSettings();

  final _downloadsController = StreamController<List<Song>>.broadcast();
  final _favoritesController = StreamController<List<Song>>.broadcast();
  final _historyController = StreamController<List<Song>>.broadcast();
  final _searchHistoryController = StreamController<List<String>>.broadcast();
  final _playlistsController = StreamController<List<CustomPlaylist>>.broadcast();
  final _appSettingsController = StreamController<AppSettings>.broadcast();

  List<Song> get downloads => List.unmodifiable(_downloads);
  List<Song> get favorites => List.unmodifiable(_favorites);
  List<Song> get history => List.unmodifiable(_history);
  List<String> get searchHistory => List.unmodifiable(_searchHistory);
  List<CustomPlaylist> get playlists => List.unmodifiable(_playlists);
  List<String> get enabledSources => List.unmodifiable(_enabledSources);
  SearchPreferences get searchPreferences => _searchPreferences;
  AppSettings get appSettings => _appSettings;
  Stream<AppSettings> get appSettingsStream => _appSettingsController.stream;
  bool get canUndoArtistClassification => _artistClassificationSnapshot != null;

  Future<void> saveSearchPreferences(SearchPreferences preferences) async {
    await init();
    _searchPreferences = preferences;
    await _persist(immediate: true);
  }

  Future<void> saveAppSettings(AppSettings settings) async {
    await init();
    _appSettings = settings;
    _appSettingsController.add(settings);
    await _persist(immediate: true);
  }

  Future<void> saveEnabledSources(List<String> sources) async {
    final valid = sources.where((s) => defaultSources.contains(s)).toList();
    if (valid.isEmpty) {
      _enabledSources = List.from(availableSources);
    } else {
      _enabledSources = valid;
    }
    await _persist();
  }

  Stream<List<Song>> get downloadsStream => _downloadsController.stream;
  Stream<List<Song>> get favoritesStream => _favoritesController.stream;
  Stream<List<Song>> get historyStream => _historyController.stream;
  Stream<List<String>> get searchHistoryStream => _searchHistoryController.stream;
  Stream<List<CustomPlaylist>> get playlistsStream => _playlistsController.stream;

  Future<String> exportLibraryBackup() async {
    await init();
    return LibraryBackup(
      favorites: _favorites,
      playlists: _playlists,
    ).encode();
  }

  LibraryBackupPreview previewLibraryBackup(LibraryBackup backup) {
    final favoriteKeys = _favorites.map((s) => s.key).toSet();
    final existingById = {for (final p in _playlists) p.id: p};
    var addedPlaylists = 0;
    var mergedPlaylists = 0;
    var addedSongs = 0;
    for (final incoming in backup.playlists) {
      final existing = existingById[incoming.id];
      if (existing == null) {
        addedPlaylists++;
        addedSongs += incoming.songs.length;
      } else {
        final existingKeys = existing.songs.map((s) => s.key).toSet();
        addedSongs += incoming.songs.where((s) => existingKeys.add(s.key)).length;
        mergedPlaylists++;
      }
    }
    return LibraryBackupPreview(
      newFavorites: backup.favorites.where((s) => favoriteKeys.add(s.key)).length,
      newPlaylists: addedPlaylists,
      mergedPlaylists: mergedPlaylists,
      newPlaylistSongs: addedSongs,
    );
  }

  Future<void> _backupImportQueue = Future<void>.value();

  Future<void> importLibraryBackup(LibraryBackup backup) {
    // Re-parse a portable snapshot: callers cannot import paths or transient URLs.
    final portable = LibraryBackup.decode(backup.encode());
    final result = _backupImportQueue.catchError((Object _) {}).then((_) async {
      await init();
      if (_hasLoadFailure) throw StateError('音乐库读取失败，原文件已保留，不能恢复');
      final addedFavorites = <Song>[];
      final addedPlaylists = <CustomPlaylist>[];
      final additions = <CustomPlaylist, List<Song>>{};
      final addedExcludedKeys = <CustomPlaylist, Set<String>>{};
      final previousArtistKeys = <CustomPlaylist, String?>{};
      final keys = _favorites.map((s) => s.key).toSet();
      for (final song in portable.favorites) {
        if (keys.add(song.key)) addedFavorites.add(song);
      }
      _favorites.addAll(addedFavorites);
      for (final incoming in portable.playlists) {
        final index = _playlists.indexWhere((p) => p.id == incoming.id);
        if (index < 0) {
          _playlists.add(incoming);
          addedPlaylists.add(incoming);
        } else {
          final existing = _playlists[index];
          final songKeys = existing.songs.map((s) => s.key).toSet();
          final songs = incoming.songs.where((s) => songKeys.add(s.key)).toList();
          additions[existing] = songs;
          existing.songs.addAll(songs);
          if ((existing.artistKey == null || existing.artistKey!.trim().isEmpty) &&
              incoming.artistKey != null &&
              incoming.artistKey!.trim().isNotEmpty) {
            previousArtistKeys[existing] = existing.artistKey;
            existing.artistKey = incoming.artistKey!.trim();
          }
          final newExcluded = incoming.excludedSongKeys
              .where((k) => !existing.excludedSongKeys.contains(k))
              .toSet();
          if (newExcluded.isNotEmpty) {
            addedExcludedKeys[existing] = newExcluded;
            existing.excludedSongKeys.addAll(newExcluded);
          }
        }
      }
      try {
        await _persist(immediate: true);
      } catch (_) {
        _favorites.removeWhere((s) => addedFavorites.any((added) => identical(s, added)));
        _playlists.removeWhere((p) => addedPlaylists.any((added) => identical(p, added)));
        for (final entry in additions.entries) {
          entry.key.songs.removeWhere((s) => entry.value.any((added) => identical(s, added)));
        }
        for (final entry in previousArtistKeys.entries) {
          entry.key.artistKey = entry.value;
        }
        for (final entry in addedExcludedKeys.entries) {
          entry.key.excludedSongKeys.removeAll(entry.value);
        }
        rethrow;
      }
      _favoritesController.add(List.from(_favorites));
      _playlistsController.add(List.from(_playlists));
    });
    _backupImportQueue = result;
    return result;
  }

  /// 检查歌曲在已下载曲库中的匹配状态（智能区分完全匹配、同名异版与音质升级状态）
  DownloadMatchResult checkDownloadStatus(Song song, [List<Song>? list]) {
    final pool = list ?? _downloads;
    if (pool.isEmpty) {
      return const DownloadMatchResult(status: DownloadMatchStatus.notDownloaded);
    }

    final cleanCandidateName = Song.cleanTitle(song.name);
    final candidateRank = song.qualityRank;

    // 辅助函数：校验本地文件是否存在，若已被外部删除则异步清理并返回 false
    bool isSongFileAlive(Song s) {
      if (s.localFilePath == null) return false;
      final file = File(s.localFilePath!);
      if (!AudioInspector.isQuickValidAudioFile(file)) {
        // 发现被外部删除或损坏的孤儿文件，排队异步从曲库清理
        scheduleMicrotask(() => cleanMissingLocalDownloads());
        return false;
      }
      return true;
    }

    // 1. 优先完全精准匹配 (ID及源相同，或完全同名同歌手)
    for (final d in pool) {
      final isIdMatch = d.id == song.id && d.source == song.source;
      final isExactNameMatch = d.name.trim().toLowerCase() == song.name.trim().toLowerCase() &&
          d.artist.trim().toLowerCase() == song.artist.trim().toLowerCase() &&
          Song.isArtistMatch(d.artist, song.artist);
      if (isIdMatch || isExactNameMatch) {
        if (!isSongFileAlive(d)) continue;
        final downloadedRank = d.qualityRank;
        final canUpgrade = (song.isLossless && downloadedRank < 4) || (candidateRank > downloadedRank);
        return DownloadMatchResult(
          status: DownloadMatchStatus.exactMatch,
          matchedSong: d,
          canUpgrade: canUpgrade,
        );
      }
    }

    // 2. 去除中英文各类括号修饰后的主歌名匹配 (如本地已有《晴天》，搜索为《晴天 (Live)》)
    for (final d in pool) {
      final cleanDownloadedName = Song.cleanTitle(d.name);
      if (cleanDownloadedName == cleanCandidateName &&
          Song.isArtistMatch(d.artist, song.artist)) {
        if (!isSongFileAlive(d)) continue;
        final downloadedRank = d.qualityRank;
        final canUpgrade = (song.isLossless && downloadedRank < 4) || (candidateRank > downloadedRank);
        return DownloadMatchResult(
          status: DownloadMatchStatus.baseTitleMatch,
          matchedSong: d,
          canUpgrade: canUpgrade,
        );
      }
    }

    return const DownloadMatchResult(status: DownloadMatchStatus.notDownloaded);
  }

  bool _hasLoadFailure = false;
  bool _loadedFromBackup = false;
  Timer? _debounceTimer;
  Future<void>? _persistQueue;

  Future<String?> _readValidLibrary(File file) async {
    try {
      final raw = await file.readAsString();
      final data = jsonDecode(raw);
      if (data is! Map) return null;
      for (final key in ['downloads', 'favorites', 'history', 'playlists']) {
        if (data[key] is! List) return null;
        for (final item in data[key]) {
          if (item is! Map) return null;
          if (key == 'playlists') {
            CustomPlaylist.fromJson(Map<String, dynamic>.from(item));
          } else {
            Song.fromJson(Map<String, dynamic>.from(item));
          }
        }
      }
      for (final key in ['searchHistory', 'enabledSources']) {
        if (data.containsKey(key) && data[key] is! List) return null;
      }
      return raw;
    } catch (_) {
      return null;
    }
  }

  static String _fileFingerprint(FileStat stat) =>
      '${stat.size}:${stat.modified.millisecondsSinceEpoch}';

  Future<void> _verifyPendingDownloadsInBackground(
    List<(Song, String)> pending,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 800));
    var changedDownloads = false;
    var changedFingerprints = false;
    for (final entry in pending) {
      await Future<void>.delayed(Duration.zero);
      final song = entry.$1;
      final expectedFingerprint = entry.$2;
      final path = song.localFilePath;
      if (path == null || path.isEmpty) continue;
      final idx = _downloads.indexWhere(
        (current) => current.key == song.key && current.localFilePath == path,
      );
      if (idx == -1) continue;
      final current = _downloads[idx];
      try {
        final file = File(path);
        final stat = await file.stat();
        if (stat.type == FileSystemEntityType.notFound) continue;
        final fingerprint = _fileFingerprint(stat);
        if (fingerprint != expectedFingerprint) continue;
        final info = await AudioInspector.inspect(
          file,
          durationSeconds: current.durationSeconds,
        );
        final currentIdx = _downloads.indexWhere(
          (item) => item.key == current.key && item.localFilePath == path,
        );
        if (currentIdx == -1) continue;
        if (info.isValid &&
            (info.matchesDuration(current.durationSeconds) ||
                info.isCompleteLocalTrack)) {
          _verifiedFileFingerprints[path] = fingerprint;
          _unverifiedFileFingerprints.remove(path);
          changedFingerprints = true;
          final updated = current.copyWith(
            quality: Song.cleanQuality(
              info.qualityLabel.isNotEmpty ? info.qualityLabel : current.quality,
            ),
            isLossless: info.isLossless,
            durationSeconds: info.durationSeconds > 0
                ? info.durationSeconds
                : current.durationSeconds,
            fileSizeBytes: info.fileSizeBytes > 0
                ? info.fileSizeBytes
                : current.fileSizeBytes,
            size: info.fileSizeBytes > 0 ? info.sizeMb : current.size,
          );
          if (updated.quality != current.quality ||
              updated.isLossless != current.isLossless ||
              updated.durationSeconds != current.durationSeconds ||
              updated.fileSizeBytes != current.fileSizeBytes ||
              updated.size != current.size) {
            _downloads[currentIdx] = updated;
            changedDownloads = true;
          }
        } else {
          _verifiedFileFingerprints.remove(path);
          _unverifiedFileFingerprints[path] = fingerprint;
          _downloads.removeAt(currentIdx);
          if (!_unverifiedDownloads.any((s) => s.key == current.key)) {
            _unverifiedDownloads.add(current);
          }
          changedDownloads = true;
          changedFingerprints = true;
        }
      } catch (_) {}
    }
    if (changedDownloads) {
      _downloadsController.add(List.from(_downloads));
    }
    if (changedDownloads || changedFingerprints) {
      unawaited(_persist());
    }
  }

  Future<void> _recheckUnverifiedInBackground(
    List<(Song, String)> items,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    var promotedAny = false;
    var changedFingerprints = false;
    for (final (song, fingerprint) in items) {
      final path = song.localFilePath;
      if (path == null || path.isEmpty) continue;
      if (_downloads.any((d) => d.key == song.key)) continue;
      try {
        final file = File(path);
        final stat = await file.stat();
        if (stat.type == FileSystemEntityType.notFound) continue;
        final info = await AudioInspector.inspect(
          file,
          durationSeconds: song.durationSeconds,
        );
        if (info.isValid &&
            (info.matchesDuration(song.durationSeconds) ||
                info.isCompleteLocalTrack)) {
          _verifiedFileFingerprints[path] = fingerprint;
          _unverifiedFileFingerprints.remove(path);
          _unverifiedDownloads.removeWhere((s) => s.key == song.key);
          _downloads.add(song.copyWith(
            quality: Song.cleanQuality(
              info.qualityLabel.isNotEmpty ? info.qualityLabel : song.quality,
            ),
            isLossless: info.isLossless,
            durationSeconds: info.durationSeconds > 0
                ? info.durationSeconds
                : song.durationSeconds,
            fileSizeBytes: info.fileSizeBytes > 0
                ? info.fileSizeBytes
                : song.fileSizeBytes,
            size: info.fileSizeBytes > 0 ? info.sizeMb : song.size,
          ));
          promotedAny = true;
          changedFingerprints = true;
        }
      } catch (_) {}
    }
    if (promotedAny) {
      _downloadsController.add(List.from(_downloads));
    }
    if (promotedAny || changedFingerprints) {
      unawaited(_persist());
    }
  }

  Future<void> init() {
    if (_initialized) return Future<void>.value();
    return _initFuture ??= _initInternal().whenComplete(() {
      _initFuture = null;
    });
  }

  Future<void> _initInternal() async {
    if (_initialized) return;
    final pendingBackgroundVerify = <(Song, String)>[];
    final pendingUnverifiedRecheck = <(Song, String)>[];
    var verifiedNewFingerprints = false;
    var removedDuplicates = false;
    try {
      final appDir = await getApplicationDocumentsDirectory();
      _dbFile = File('${appDir.path}/dmusic_library.json');
      final bakFile = File('${appDir.path}/dmusic_library.json.bak');

      final mainExists = await _dbFile!.exists();
      final backupExists = await bakFile.exists();
      String? content = mainExists ? await _readValidLibrary(_dbFile!) : null;
      if (content == null && backupExists) {
        content = await _readValidLibrary(bakFile);
        _loadedFromBackup = content != null;
      }
      _hasLoadFailure = content == null && (mainExists || backupExists);

      if (content != null && content.isNotEmpty) {
        dynamic decoded;
        try {
          decoded = jsonDecode(content);
        } catch (_) {}
        if (decoded is Map) {
          final data = Map<String, dynamic>.from(decoded);
          _searchPreferences = SearchPreferences.fromJson(data['searchPreferences']);
          _appSettings = AppSettings.fromJson(data['appSettings']);
          _verifiedFileFingerprints.clear();
          if (data['verifiedFileFingerprints'] is Map) {
            final rawMap = data['verifiedFileFingerprints'] as Map;
            for (final entry in rawMap.entries) {
              if (entry.key != null && entry.value != null) {
                _verifiedFileFingerprints[entry.key.toString()] =
                    entry.value.toString();
              }
            }
          }
          final savedInspectorVersion =
              (data['inspectorVersion'] as num?)?.toInt() ?? 0;
          final inspectorUpgraded = savedInspectorVersion < _inspectorVersion;
          if (inspectorUpgraded) {
            verifiedNewFingerprints = true;
          }
          _unverifiedFileFingerprints.clear();
          if (data['unverifiedFileFingerprints'] is Map) {
            final rawMap = data['unverifiedFileFingerprints'] as Map;
            for (final entry in rawMap.entries) {
              if (entry.key != null && entry.value != null) {
                _unverifiedFileFingerprints[entry.key.toString()] =
                    entry.value.toString();
              }
            }
          }
          if (data['downloads'] is List) {
            _downloads.clear();
            _unverifiedDownloads.clear();
            final seenDownloadKeys = <String>{};
            for (final item in data['downloads']) {
              if (item is Map) {
                try {
                  final song = Song.fromJson(Map<String, dynamic>.from(item));
                  if (!seenDownloadKeys.add(song.key)) {
                    removedDuplicates = true;
                    continue;
                  }
                  final path = song.localFilePath;
                  if (path == null || path.isEmpty) {
                    _downloads.add(song);
                    continue;
                  }
                  final file = File(path);
                  final stat = await file.stat();
                  if (stat.type == FileSystemEntityType.notFound) {
                    _downloads.add(song);
                    continue;
                  }
                  final fingerprint = _fileFingerprint(stat);
                  if (_verifiedFileFingerprints[path] == fingerprint &&
                      song.fileSizeBytes > 0 &&
                      song.fileSizeBytes == stat.size) {
                    _downloads.add(song);
                    if (song.quality == 'MP4 视频容器') {
                      pendingBackgroundVerify.add((song, fingerprint));
                    }
                    continue;
                  }
                  if (_unverifiedFileFingerprints[path] == fingerprint) {
                    // 已知未通过校验的文件绝不在启动首帧前同步全量扫描，避免阻塞开屏；
                    // 仅当校验器升级后才在后台静默复检。
                    _unverifiedDownloads.add(song);
                    if (inspectorUpgraded) {
                      pendingUnverifiedRecheck.add((song, fingerprint));
                    }
                    continue;
                  }
                  final hasMeasuredMeta =
                      song.fileSizeBytes > 0 &&
                      song.fileSizeBytes == stat.size &&
                      song.durationSeconds > 0 &&
                      song.quality.isNotEmpty;
                  if ((hasMeasuredMeta || stat.size > 2 * 1024 * 1024) &&
                      AudioInspector.isQuickValidAudioFile(file)) {
                    _downloads.add(song);
                    pendingBackgroundVerify.add((song, fingerprint));
                    continue;
                  }
                  final info = await AudioInspector.inspect(
                    file,
                    durationSeconds: song.durationSeconds,
                  );
                  if (info.isValid &&
                      (info.matchesDuration(song.durationSeconds) ||
                          info.isCompleteLocalTrack)) {
                    _verifiedFileFingerprints[path] = fingerprint;
                    _unverifiedFileFingerprints.remove(path);
                    verifiedNewFingerprints = true;
                    _downloads.add(song.copyWith(
                      quality: Song.cleanQuality(
                        info.qualityLabel.isNotEmpty ? info.qualityLabel : song.quality,
                      ),
                      isLossless: info.isLossless,
                      durationSeconds: info.durationSeconds > 0
                          ? info.durationSeconds
                          : song.durationSeconds,
                      fileSizeBytes: info.fileSizeBytes > 0
                          ? info.fileSizeBytes
                          : song.fileSizeBytes,
                      size: info.fileSizeBytes > 0 ? info.sizeMb : song.size,
                    ));
                  } else {
                    _verifiedFileFingerprints.remove(path);
                    if (_unverifiedFileFingerprints[path] != fingerprint) {
                      _unverifiedFileFingerprints[path] = fingerprint;
                      verifiedNewFingerprints = true;
                    }
                    _unverifiedDownloads.add(song);
                  }
                } catch (_) {}
              }
            }
          }
          if (data['favorites'] is List) {
            _favorites.clear();
            final seenFavoriteKeys = <String>{};
            for (final item in data['favorites']) {
              if (item is Map) {
                try {
                  final song = Song.fromJson(Map<String, dynamic>.from(item));
                  if (seenFavoriteKeys.add(song.key)) {
                    _favorites.add(song);
                  } else {
                    removedDuplicates = true;
                  }
                } catch (_) {}
              }
            }
          }
          if (data['history'] is List) {
            _history.clear();
            final seenHistoryKeys = <String>{};
            for (final item in data['history']) {
              if (item is Map) {
                try {
                  final song = Song.fromJson(Map<String, dynamic>.from(item));
                  if (seenHistoryKeys.add(song.key)) {
                    _history.add(song);
                  } else {
                    removedDuplicates = true;
                  }
                } catch (_) {}
              }
            }
          }
          if (data['searchHistory'] is List) {
            _searchHistory.clear();
            final seenSearch = <String>{};
            for (final item in data['searchHistory']) {
              if (item != null) {
                final kw = item.toString();
                if (seenSearch.add(kw)) {
                  _searchHistory.add(kw);
                } else {
                  removedDuplicates = true;
                }
              }
            }
          }
          if (data['playlists'] is List) {
            _playlists.clear();
            final seenPlaylistIds = <String>{};
            for (final item in data['playlists']) {
              if (item is Map) {
                try {
                  final pl = CustomPlaylist.fromJson(Map<String, dynamic>.from(item));
                  if (seenPlaylistIds.add(pl.id)) {
                    _playlists.add(pl);
                  } else {
                    removedDuplicates = true;
                  }
                } catch (_) {}
              }
            }
          }
          if (data['enabledSources'] is List) {
            try {
              final loaded = (data['enabledSources'] as List)
                  .map((e) => e.toString())
                  .where((s) => defaultSources.contains(s))
                  .toList();
              if (loaded.isNotEmpty) {
                _enabledSources = loaded;
              } else {
                _enabledSources = List.from(availableSources);
              }
            } catch (_) {}
          }
        }
      }
      var recoveredFromBak = false;
      if (!_hasLoadFailure &&
          !_loadedFromBackup &&
          (removedDuplicates || _playlists.isEmpty) &&
          backupExists) {
        final bakRaw = await _readValidLibrary(bakFile);
        if (bakRaw != null && bakRaw.isNotEmpty) {
          try {
            final bakDecoded = jsonDecode(bakRaw);
            if (bakDecoded is Map) {
              if (_playlists.isEmpty && bakDecoded['playlists'] is List) {
                final seenIds = <String>{};
                for (final item in bakDecoded['playlists'] as List) {
                  if (item is Map) {
                    try {
                      final pl = CustomPlaylist.fromJson(
                        Map<String, dynamic>.from(item),
                      );
                      if (seenIds.add(pl.id)) {
                        _playlists.add(pl);
                        recoveredFromBak = true;
                      }
                    } catch (_) {}
                  }
                }
              }
              if (_favorites.isEmpty && bakDecoded['favorites'] is List) {
                final seenKeys = <String>{};
                for (final item in bakDecoded['favorites'] as List) {
                  if (item is Map) {
                    try {
                      final s = Song.fromJson(Map<String, dynamic>.from(item));
                      if (seenKeys.add(s.key)) {
                        _favorites.add(s);
                        recoveredFromBak = true;
                      }
                    } catch (_) {}
                  }
                }
              }
              if (_history.isEmpty && bakDecoded['history'] is List) {
                final seenKeys = <String>{};
                for (final item in bakDecoded['history'] as List) {
                  if (item is Map) {
                    try {
                      final s = Song.fromJson(Map<String, dynamic>.from(item));
                      if (seenKeys.add(s.key)) {
                        _history.add(s);
                        recoveredFromBak = true;
                      }
                    } catch (_) {}
                  }
                }
              }
            }
          } catch (_) {}
        }
      }
      _initialized = true;
      _notifyAll();
      if ((removedDuplicates || recoveredFromBak) &&
          !_hasLoadFailure &&
          !_loadedFromBackup) {
        unawaited(_persist(immediate: true));
      }
      if (pendingBackgroundVerify.isNotEmpty) {
        unawaited(_verifyPendingDownloadsInBackground(pendingBackgroundVerify));
      }
      if (pendingUnverifiedRecheck.isNotEmpty) {
        unawaited(_recheckUnverifiedInBackground(pendingUnverifiedRecheck));
      }
      if (verifiedNewFingerprints && !_hasLoadFailure && !_loadedFromBackup) {
        unawaited(_persist());
      }
    } catch (_) {
      // 读取失败时保留原文件，禁止以不完整的内存状态覆盖它。
      _hasLoadFailure = true;
      _initialized = true;
      _notifyAll();
    }
  }

  Future<void> _persist({bool immediate = false}) async {
    if (_dbFile == null) {
      if (immediate) throw StateError('数据库目录不可用，不能保存');
      return;
    }
    if (_hasLoadFailure) {
      if (immediate) throw StateError('数据库读取失败，原文件已保留，不能覆盖');
      return;
    }

    if (!immediate) {
      _debounceTimer?.cancel();
      _debounceTimer = Timer(const Duration(milliseconds: 500), () {
        _doPersist().catchError((Object _) {});
      });
      return;
    }

    _debounceTimer?.cancel();
    await _doPersist();
  }

  Future<void> _doPersist() {
    final prev = _persistQueue;
    final next = (prev == null
            ? Future<void>.value()
            : prev.catchError((Object _) {}))
        .then((_) => _writeLibrary());
    _persistQueue = next;
    next.then<void>(
      (_) {
        if (identical(_persistQueue, next)) _persistQueue = null;
      },
      onError: (_) {
        if (identical(_persistQueue, next)) _persistQueue = null;
      },
    );
    return next;
  }

  Future<void> _writeLibrary() async {
    if (_dbFile == null) throw StateError('数据库目录不可用，不能保存');
    if (_hasLoadFailure) throw StateError('数据库读取失败，原文件已保留，不能覆盖');
    final map = {
      'downloads': [
        ..._downloads.map((s) => s.toJson()),
        ..._unverifiedDownloads
            .where((s) => !_downloads.any((current) => current.key == s.key))
            .map((s) => s.toJson()),
      ],
      'favorites': _favorites.map((s) => s.toJson()).toList(),
      'history': _history.map((s) => s.toJson()).toList(),
      'searchHistory': _searchHistory,
      'playlists': _playlists.map((p) => p.toJson()).toList(),
      'enabledSources': _enabledSources,
      'searchPreferences': _searchPreferences.toJson(),
      'appSettings': _appSettings.toJson(),
      'verifiedFileFingerprints': {
        for (final s in _downloads)
          if (s.localFilePath != null &&
              _verifiedFileFingerprints.containsKey(s.localFilePath))
            s.localFilePath!: _verifiedFileFingerprints[s.localFilePath!]!,
      },
      'inspectorVersion': _inspectorVersion,
      'unverifiedFileFingerprints': {
        for (final s in _unverifiedDownloads)
          if (s.localFilePath != null &&
              _unverifiedFileFingerprints.containsKey(s.localFilePath))
            s.localFilePath!: _unverifiedFileFingerprints[s.localFilePath!]!,
      },
    };
    final jsonStr = jsonEncode(map);
    final tmpFile = File('${_dbFile!.path}.tmp');
    await tmpFile.writeAsString(jsonStr, flush: true);

    // 从备份恢复后的首次写入，不以损坏主库覆盖有效备份。
    if (!_loadedFromBackup && await _dbFile!.exists()) {
      try {
        final bakFile = File('${_dbFile!.path}.bak');
        await _dbFile!.copy(bakFile.path);
      } catch (_) {}
    }

    // 原子重命名替换
    await tmpFile.rename(_dbFile!.path);
    _loadedFromBackup = false;
  }

  void _notifyAll() {
    _downloadsController.add(List.from(_downloads));
    _favoritesController.add(List.from(_favorites));
    _historyController.add(List.from(_history));
    _searchHistoryController.add(List.from(_searchHistory));
    _playlistsController.add(List.from(_playlists));
  }

  /// 清理手机文件管理器等外部手段删除后的无效下载记录（双向自动感知）
  Future<int> cleanMissingLocalDownloads() async {
    await init();
    final missing = <Song>[];
    for (final s in _downloads) {
      if (s.localFilePath != null) {
        final f = File(s.localFilePath!);
        if (!AudioInspector.isQuickValidAudioFile(f)) {
          missing.add(s);
        }
      } else {
        missing.add(s);
      }
    }
    if (missing.isNotEmpty) {
      _downloads.removeWhere((s) => missing.any((m) => m.id == s.id && m.source == s.source));
      await _persist(immediate: true);
      _notifyAll();
    }
    return missing.length;
  }

  /// Restore existing files referenced by saved tasks; never fetch, rename or
  /// overwrite them, and never replace a newer registered download.
  Future<void> restoreExistingDownloads(Iterable<Song> songs) async {
    await init();
    final inserted = <Song>[];
    for (final song in songs) {
      if (_downloads.any((current) => current.key == song.key)) continue;
      final path = song.localFilePath;
      if (path != null && path.isNotEmpty) {
        try {
          final stat = await File(path).stat();
          if (stat.type != FileSystemEntityType.notFound) {
            _verifiedFileFingerprints[path] = _fileFingerprint(stat);
            _unverifiedFileFingerprints.remove(path);
          }
        } catch (_) {}
      }
      _downloads.add(song);
      inserted.add(song);
    }
    if (inserted.isEmpty) return;
    try {
      await _persist(immediate: true);
    } catch (_) {
      _downloads.removeWhere((song) => inserted.any((added) => identical(added, song)));
      rethrow;
    }
    _unverifiedDownloads.removeWhere((song) => inserted.any((added) => added.key == song.key));
    _downloadsController.add(List.from(_downloads));
  }

  /// 记录已下载歌曲到数据库 (经真实魔数检测修正格式、标签与大小)
  Future<Song> addDownload(Song song, File file, {String? lrcPath, bool Function()? isCurrent}) async {
    void checkCurrent() {
      if (isCurrent != null && !isCurrent()) throw StateError('下载任务已取消');
    }
    await init();
    checkCurrent();
    var info = await AudioInspector.inspect(file, durationSeconds: song.durationSeconds, strict: true);
    checkCurrent();
    if (!info.isValid || info.hasVideo) {
      throw const FormatException('文件不是有效的纯音频或结构校验未通过，未加入曲库');
    }
    File finalFile = file;
    if (!file.path.toLowerCase().endsWith('.${info.realExtension}')) {
      final basePath = file.path.replaceFirst(RegExp(r'\.[a-zA-Z0-9]+$'), '');
      var newPath = '$basePath.${info.realExtension}';
      var suffix = 1;
      while (true) {
        try {
          // 独占占位，避免并发下载选中同一路径后覆盖已有录音。
          await File(newPath).create(exclusive: true);
          break;
        } on FileSystemException {
          if (!await File(newPath).exists()) rethrow;
          newPath = '${basePath}_${suffix++}.${info.realExtension}';
        }
      }
      try {
        finalFile = await file.rename(newPath);
      } catch (_) {
        // 仅清理本次创建的空占位文件；原音频仍保留。
        try {
          await File(newPath).delete();
        } catch (_) {}
      }
    }
    checkCurrent();

    final downloadedSong = song.copyWith(
      quality: Song.cleanQuality(info.qualityLabel),
      size: info.sizeMb,
      durationSeconds: info.durationSeconds > 0 ? info.durationSeconds : song.durationSeconds,
      isLossless: info.isLossless,
      localFilePath: finalFile.path,
      lrcPath: lrcPath ?? song.lrcPath,
      fileSizeBytes: info.fileSizeBytes,
      downloadTime: DateTime.now(),
    );

    // 替换同一来源的歌曲记录；其他版本和旧音频文件保留，删除须由用户明确操作。
    checkCurrent();
    final previous = _downloads.where((s) => s.key == song.key).toList();
    try {
      final finalStat = await finalFile.stat();
      if (finalStat.type != FileSystemEntityType.notFound) {
        _verifiedFileFingerprints[finalFile.path] = _fileFingerprint(finalStat);
      }
    } catch (_) {}
    _downloads.removeWhere((s) => s.key == song.key);
    _downloads.insert(0, downloadedSong);
    try {
      await _persist(immediate: true);
      checkCurrent();
    } catch (_) {
      // 仅回滚本次插入；同一歌曲若已被新任务更新，不干扰新记录。
      final insertedIndex = _downloads.indexWhere((s) => identical(s, downloadedSong));
      if (insertedIndex != -1) {
        _downloads.removeAt(insertedIndex);
        _downloads.insertAll(insertedIndex, previous);
        try {
          await _persist(immediate: true);
        } catch (_) {}
        _downloadsController.add(List.from(_downloads));
      }
      rethrow;
    }
    _downloadsController.add(List.from(_downloads));
    _unverifiedDownloads.removeWhere((existing) => existing.key == song.key);
    return downloadedSong;
  }

  /// 检查歌曲是否已有可用的本地歌词路径（优先记录的 lrcPath，其次检查同目录同名 .lrc 文件）
  static String? resolveExistingLocalLyricPath(Song song) {
    final recorded = song.lrcPath?.trim();
    if (recorded != null && recorded.isNotEmpty) {
      return recorded;
    }
    final audioPath = song.localFilePath?.trim();
    if (audioPath != null && audioPath.isNotEmpty) {
      final dotIdx = audioPath.lastIndexOf('.');
      final sepIdx = audioPath.lastIndexOf(RegExp(r'[/\\]'));
      if (dotIdx > sepIdx) {
        final siblingPath = '${audioPath.substring(0, dotIdx)}.lrc';
        if (File(siblingPath).existsSync()) {
          return siblingPath;
        }
      }
    }
    return null;
  }

  /// 将在线补全或本地发现的 .lrc 路径回写到曲库与歌单记录中
  Future<void> updateSongLyricPath(String songKey, String lrcPath) async {
    final normalizedPath = lrcPath.trim();
    if (normalizedPath.isEmpty) return;
    await init();
    bool downloadsChanged = false;
    bool favoritesChanged = false;
    bool historyChanged = false;
    bool playlistsChanged = false;

    for (int i = 0; i < _downloads.length; i++) {
      if (_downloads[i].key == songKey && _downloads[i].lrcPath != normalizedPath) {
        _downloads[i] = _downloads[i].copyWith(lrcPath: normalizedPath);
        downloadsChanged = true;
      }
    }
    for (int i = 0; i < _favorites.length; i++) {
      if (_favorites[i].key == songKey && _favorites[i].lrcPath != normalizedPath) {
        _favorites[i] = _favorites[i].copyWith(lrcPath: normalizedPath);
        favoritesChanged = true;
      }
    }
    for (int i = 0; i < _history.length; i++) {
      if (_history[i].key == songKey && _history[i].lrcPath != normalizedPath) {
        _history[i] = _history[i].copyWith(lrcPath: normalizedPath);
        historyChanged = true;
      }
    }
    for (final pl in _playlists) {
      for (int i = 0; i < pl.songs.length; i++) {
        if (pl.songs[i].key == songKey && pl.songs[i].lrcPath != normalizedPath) {
          pl.songs[i] = pl.songs[i].copyWith(lrcPath: normalizedPath);
          playlistsChanged = true;
        }
      }
    }

    if (!downloadsChanged && !favoritesChanged && !historyChanged && !playlistsChanged) {
      return;
    }
    await _persist();
    if (downloadsChanged) _downloadsController.add(List.from(_downloads));
    if (favoritesChanged) _favoritesController.add(List.from(_favorites));
    if (historyChanged) _historyController.add(List.from(_history));
    if (playlistsChanged) _playlistsController.add(List.from(_playlists));
  }

  /// 批量删除已下载曲目 (物理删除音频文件与歌词文件，并更新数据库)
  Future<int> batchDeleteDownloads(List<String> idsOrKeys) async {
    await init();
    // 释放正在播放的歌曲文件占用，同步播放队列防报错
    await PlayerService().handleSongsDeleted(idsOrKeys);
    final keySet = idsOrKeys.toSet();
    final toRemove = _downloads.where((s) => keySet.contains(s.key) || keySet.contains(s.id)).toList();
    for (final song in toRemove) {
      if (song.localFilePath != null) {
        try {
          final f = File(song.localFilePath!);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
      if (song.lrcPath != null) {
        try {
          final lrc = File(song.lrcPath!);
          if (await lrc.exists()) await lrc.delete();
        } catch (_) {}
      }
      // 从下载队列中清理该曲目，确保用户可随时重新下载
      DownloadService().removeTask(song.id, source: song.source);
    }

    _downloads.removeWhere((s) => keySet.contains(s.key) || keySet.contains(s.id));
    _unverifiedDownloads.removeWhere((s) => keySet.contains(s.key) || keySet.contains(s.id));
    await _persist();
    _downloadsController.add(List.from(_downloads));
    return toRemove.length;
  }

  /// 从数据库与手机磁盘物理删除单首下载
  Future<bool> deleteDownload(String songIdOrKey) async {
    await init();
    // 释放正在播放的歌曲文件占用，同步播放队列防报错
    await PlayerService().handleSongsDeleted([songIdOrKey]);
    final index = _downloads.indexWhere((s) => s.key == songIdOrKey || s.id == songIdOrKey);
    if (index == -1) return false;

    final song = _downloads[index];
    try {
      if (song.localFilePath != null) {
        final f = File(song.localFilePath!);
        if (await f.exists()) {
          await f.delete();
        }
      }
      if (song.lrcPath != null) {
        final lrc = File(song.lrcPath!);
        if (await lrc.exists()) {
          await lrc.delete();
        }
      }
    } catch (_) {}

    // 从下载队列中清理该曲目，确保用户可随时重新下载
    DownloadService().removeTask(song.id, source: song.source);

    _downloads.removeAt(index);
    _unverifiedDownloads.removeWhere((s) => s.key == song.key);
    await _persist();
    _downloadsController.add(List.from(_downloads));
    return true;
  }

  /// 切换收藏状态
  Future<bool> toggleFavorite(Song song) async {
    await init();
    final exists = isFavorite(song);
    if (exists) {
      _favorites.removeWhere((s) => s.id == song.id && s.source == song.source);
    } else {
      _favorites.insert(0, song);
    }
    await _persist();
    _favoritesController.add(List.from(_favorites));
    return !exists;
  }

  bool isFavorite(Song song) {
    return _favorites.any((s) => s.id == song.id && s.source == song.source);
  }

  /// 批量从收藏中移除歌曲
  Future<int> batchRemoveFavorites(List<Song> songs) async {
    await init();
    final songKeys = songs.map((s) => s.key).toSet();
    final initialCount = _favorites.length;
    _favorites.removeWhere((s) => songKeys.contains(s.key));
    final removed = initialCount - _favorites.length;
    if (removed > 0) {
      await _persist();
      _favoritesController.add(List.from(_favorites));
    }
    return removed;
  }

  /// 记录播放历史
  Future<void> addHistory(Song song) async {
    await init();
    _history.removeWhere((s) => s.id == song.id && s.source == song.source);
    _history.insert(0, song);
    if (_history.length > 60) {
      _history.removeLast();
    }
    await _persist();
    _historyController.add(List.from(_history));
  }

  /// 单条删除历史记录
  Future<void> deleteHistory(String songIdOrKey) async {
    await init();
    _history.removeWhere((s) => s.key == songIdOrKey || s.id == songIdOrKey);
    await _persist();
    _historyController.add(List.from(_history));
  }

  /// 批量删除历史记录
  Future<void> batchDeleteHistory(List<String> songIdsOrKeys) async {
    await init();
    final idSet = songIdsOrKeys.toSet();
    _history.removeWhere((s) => idSet.contains(s.key) || idSet.contains(s.id));
    await _persist();
    _historyController.add(List.from(_history));
  }

  /// 清空历史记录
  Future<void> clearHistory() async {
    await init();
    _history.clear();
    await _persist();
    _historyController.add([]);
  }

  /// 获取下载存储目录及容量统计
  Future<Map<String, dynamic>> getStorageInfo() async {
    await init();
    int totalBytes = 0;
    String folderPath = '';
    for (final song in _downloads) {
      totalBytes += song.fileSizeBytes;
      if (folderPath.isEmpty && song.localFilePath != null) {
        folderPath = File(song.localFilePath!).parent.path;
      }
    }

    if (folderPath.isEmpty) {
      try {
        final extDirs = await getExternalStorageDirectories(type: StorageDirectory.music);
        if (extDirs != null && extDirs.isNotEmpty) {
          folderPath = extDirs.first.path;
        } else {
          folderPath = (await getApplicationDocumentsDirectory()).path;
        }
      } catch (_) {
        folderPath = '/storage/emulated/0/Music';
      }
    }

    final totalMb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
    return {
      'count': _downloads.length,
      'totalBytes': totalBytes,
      'totalMb': totalMb,
      'folderPath': folderPath,
    };
  }

  // ==================== 搜索历史管理 ====================

  Future<void> addSearchHistory(String keyword) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return;
    await init();
    _searchHistory.remove(trimmed);
    _searchHistory.insert(0, trimmed);
    if (_searchHistory.length > 20) {
      _searchHistory.removeLast();
    }
    await _persist();
    _searchHistoryController.add(List.from(_searchHistory));
  }

  Future<void> removeSearchHistory(String keyword) async {
    await init();
    _searchHistory.remove(keyword);
    await _persist();
    _searchHistoryController.add(List.from(_searchHistory));
  }

  Future<void> clearSearchHistory() async {
    await init();
    _searchHistory.clear();
    await _persist();
    _searchHistoryController.add([]);
  }

  // ==================== 自定义歌单管理 ====================

  String _nextPlaylistId() {
    final ts = DateTime.now().millisecondsSinceEpoch;
    var candidate = 'pl_${ts}_${++_playlistIdSeq}';
    while (_playlists.any((p) => p.id == candidate)) {
      candidate = 'pl_${ts}_${++_playlistIdSeq}';
    }
    return candidate;
  }

  Future<CustomPlaylist> createPlaylist(String name) async {
    await init();
    final pl = CustomPlaylist(
      id: _nextPlaylistId(),
      name: name.trim().isEmpty ? '新建歌单' : name.trim(),
      createTime: DateTime.now(),
      songs: [],
    );
    _playlists.insert(0, pl);
    await _persist();
    _playlistsController.add(List.from(_playlists));
    return pl;
  }

  Future<void> renamePlaylist(String id, String newName) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == id);
    if (idx != -1) {
      _playlists[idx].name = newName.trim().isEmpty ? '未命名歌单' : newName.trim();
      await _persist();
      _playlistsController.add(List.from(_playlists));
    }
  }

  Future<void> deletePlaylist(String id) async {
    await init();
    _playlists.removeWhere((p) => p.id == id);
    await _persist();
    _playlistsController.add(List.from(_playlists));
  }

  Future<bool> addSongToPlaylist(String playlistId, Song song) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return false;
    final pl = _playlists[idx];
    if (pl.songs.any((s) => s.id == song.id && s.source == song.source)) {
      return false; // 已在歌单中
    }
    pl.excludedSongKeys.remove(song.key);
    pl.songs.insert(0, song);
    await _persist();
    _playlistsController.add(List.from(_playlists));
    return true;
  }

  Future<void> removeSongFromPlaylist(String playlistId, String songIdOrKey) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx != -1) {
      final pl = _playlists[idx];
      if (pl.isArtistPlaylist) {
        for (final s in pl.songs) {
          if (s.key == songIdOrKey || s.id == songIdOrKey) {
            pl.excludedSongKeys.add(s.key);
          }
        }
      }
      pl.songs.removeWhere((s) => s.key == songIdOrKey || s.id == songIdOrKey);
      await _persist();
      _playlistsController.add(List.from(_playlists));
    }
  }

  Future<void> batchRemoveSongsFromPlaylist(String playlistId, List<String> songIdsOrKeys) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx != -1) {
      final idSet = songIdsOrKeys.toSet();
      final pl = _playlists[idx];
      if (pl.isArtistPlaylist) {
        for (final s in pl.songs) {
          if (idSet.contains(s.key) || idSet.contains(s.id)) {
            pl.excludedSongKeys.add(s.key);
          }
        }
      }
      pl.songs.removeWhere((s) => idSet.contains(s.key) || idSet.contains(s.id));
      await _persist();
      _playlistsController.add(List.from(_playlists));
    }
  }

  /// 批量将歌曲从源歌单移动到目标歌单
  Future<int> batchMoveSongsToPlaylist({
    required String sourcePlaylistId,
    required String targetPlaylistId,
    required List<Song> songs,
  }) async {
    await init();
    if (sourcePlaylistId == targetPlaylistId || songs.isEmpty) return 0;
    final sourceIdx = _playlists.indexWhere((p) => p.id == sourcePlaylistId);
    final targetIdx = _playlists.indexWhere((p) => p.id == targetPlaylistId);
    if (sourceIdx == -1 || targetIdx == -1) return 0;

    final targetPl = _playlists[targetIdx];
    int movedCount = 0;
    final songKeySet = songs.map((s) => s.key).toSet();

    for (final song in songs) {
      if (!targetPl.songs.any((s) => s.key == song.key || (s.id == song.id && s.source == song.source))) {
        targetPl.songs.insert(0, song);
        movedCount++;
      }
    }

    _playlists[sourceIdx].songs.removeWhere((s) => songKeySet.contains(s.key));
    await _persist();
    _playlistsController.add(List.from(_playlists));
    return movedCount;
  }

  /// 自定义全部歌曲顺序（拖拽重排后一次性持久化，绝不丢弃并发新增的曲目）
  Future<void> updateDownloadsOrder(List<Song> orderedSongs) async {
    await init();
    if (_downloads.isEmpty) return;
    final byKey = <String, Song>{
      for (final song in _downloads) song.key: song,
    };
    final reordered = <Song>[];
    final placedKeys = <String>{};
    for (final song in orderedSongs) {
      final current = byKey[song.key];
      if (current != null && placedKeys.add(current.key)) {
        reordered.add(current);
      }
    }
    for (final song in _downloads) {
      if (placedKeys.add(song.key)) {
        reordered.add(song);
      }
    }
    _downloads
      ..clear()
      ..addAll(reordered);
    await _persist(immediate: true);
    _downloadsController.add(List.from(_downloads));
  }

  /// 调整歌单内部歌曲顺序 (拖拽重排)
  Future<void> reorderPlaylistSongs(String playlistId, int oldIndex, int newIndex) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return;
    final list = _playlists[idx].songs;
    if (oldIndex < 0 || oldIndex >= list.length) return;
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    if (newIndex < 0 || newIndex >= list.length) return;
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    await _persist();
    _playlistsController.add(List.from(_playlists));
  }

  /// 调整歌单合集排序 (长按拖拽重排并持久化)
  Future<void> reorderPlaylists(int oldIndex, int newIndex) async {
    await init();
    if (oldIndex < 0 || oldIndex >= _playlists.length) return;
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    if (newIndex < 0 || newIndex >= _playlists.length) return;
    if (oldIndex == newIndex) return;
    final item = _playlists.removeAt(oldIndex);
    _playlists.insert(newIndex, item);
    await _persist();
    _playlistsController.add(List.from(_playlists));
  }

  /// 批量更新歌单内部歌曲顺序 (按规则排序)
  Future<void> updatePlaylistSongOrder(String playlistId, List<Song> newSongs) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return;
    _playlists[idx].songs.clear();
    _playlists[idx].songs.addAll(newSongs);
    await _persist();
    _playlistsController.add(List.from(_playlists));
  }

  /// 歌单单曲置顶到第 1 首
  Future<void> moveSongToTop(String playlistId, String songIdOrKey) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return;
    final list = _playlists[idx].songs;
    final sIdx = list.indexWhere((s) => s.key == songIdOrKey || s.id == songIdOrKey);
    if (sIdx > 0) {
      final s = list.removeAt(sIdx);
      list.insert(0, s);
      await _persist();
      _playlistsController.add(List.from(_playlists));
    }
  }

  /// 查询某首歌曲当前所属的歌单合集列表 (兼容匹配 key 与 id)
  List<CustomPlaylist> getPlaylistsContainingSong(String songIdOrKey) {
    return _playlists.where((p) => p.songs.any((s) => s.key == songIdOrKey || s.id == songIdOrKey)).toList();
  }

  /// 查询某首歌曲当前所属的歌单合集名称列表 (兼容匹配 key 与 id)
  List<String> getPlaylistNamesForSong(String songIdOrKey) {
    return _playlists
        .where((p) => p.songs.any((s) => s.key == songIdOrKey || s.id == songIdOrKey))
        .map((p) => p.name)
        .toList();
  }

  /// 批量添加歌曲到指定歌单合集（复制/引用模式）
  Future<int> batchAddSongsToPlaylist(String playlistId, List<Song> songs) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return 0;
    final pl = _playlists[idx];
    int addedCount = 0;
    for (final song in songs) {
      if (!pl.songs.any((s) => s.key == song.key || (s.id == song.id && s.source == song.source))) {
        pl.excludedSongKeys.remove(song.key);
        pl.songs.insert(0, song);
        addedCount++;
      }
    }
    if (addedCount > 0) {
      await _persist();
      _playlistsController.add(List.from(_playlists));
    }
    return addedCount;
  }

  /// 一键更新单首歌曲所属的歌单合集归属（勾选加入，去勾移出）
  Future<void> updateSongPlaylists(Song song, List<String> targetPlaylistIds) async {
    await init();
    final targetSet = targetPlaylistIds.toSet();
    bool changed = false;

    for (final pl in _playlists) {
      final isInPl = pl.songs.any((s) => s.key == song.key || (s.id == song.id && s.source == song.source));
      if (targetSet.contains(pl.id) && !isInPl) {
        pl.excludedSongKeys.remove(song.key);
        pl.songs.insert(0, song);
        changed = true;
      } else if (!targetSet.contains(pl.id) && isInPl) {
        if (pl.isArtistPlaylist) {
          pl.excludedSongKeys.add(song.key);
        }
        pl.songs.removeWhere((s) => s.key == song.key || (s.id == song.id && s.source == song.source));
        changed = true;
      }
    }

    if (changed) {
      await _persist();
      _playlistsController.add(List.from(_playlists));
    }
  }

  /// 原子批量应用按歌手一键分类/增量合集计划（单次落盘，并保留可撤销快照）
  Future<ArtistApplySummary> applyArtistPlaylistPlans(
    List<ArtistPlaylistApplyAction> actions,
  ) async {
    await init();
    if (_hasLoadFailure) throw StateError('音乐库读取失败，原文件已保留，不能写入分类结果');
    if (actions.isEmpty) {
      return const ArtistApplySummary(
        createdCount: 0,
        updatedCount: 0,
        addedSongsCount: 0,
      );
    }

    final snapshot = _playlists.map((p) => p.clone()).toList();
    var created = 0;
    var updated = 0;
    var addedSongs = 0;
    final now = DateTime.now();

    for (final action in actions) {
      if (action.songs.isEmpty) continue;
      if (action.targetPlaylistId != null) {
        final idx = _playlists.indexWhere((p) => p.id == action.targetPlaylistId);
        if (idx == -1) continue;
        final pl = _playlists[idx];
        var addedToPl = 0;
        for (final song in action.songs) {
          final exists = pl.songs.any(
            (s) => s.key == song.key || (s.id == song.id && s.source == song.source),
          );
          if (exists || pl.excludedSongKeys.contains(song.key)) continue;
          pl.songs.add(song);
          addedToPl++;
        }
        if (addedToPl > 0) {
          if (pl.artistKey == null && action.artistKey.isNotEmpty) {
            pl.artistKey = action.artistKey;
          }
          updated++;
          addedSongs += addedToPl;
        }
      } else {
        final uniqueKeys = <String>{};
        final dedupedSongs = action.songs
            .where((s) => uniqueKeys.add(s.key))
            .toList();
        if (dedupedSongs.isEmpty) continue;
        final newPl = CustomPlaylist(
          id: _nextPlaylistId(),
          name: action.playlistName.trim().isEmpty ? '歌手合集' : action.playlistName.trim(),
          createTime: now,
          songs: dedupedSongs,
          artistKey: action.artistKey.isEmpty ? null : action.artistKey,
        );
        // Append after existing playlists so user-pinned manual playlists remain at top.
        _playlists.add(newPl);
        created++;
        addedSongs += dedupedSongs.length;
      }
    }

    if (created == 0 && updated == 0) {
      return const ArtistApplySummary(
        createdCount: 0,
        updatedCount: 0,
        addedSongsCount: 0,
      );
    }

    try {
      await _persist(immediate: true);
    } catch (_) {
      _playlists
        ..clear()
        ..addAll(snapshot);
      rethrow;
    }

    _artistClassificationSnapshot = snapshot;
    _playlistsController.add(List.from(_playlists));
    return ArtistApplySummary(
      createdCount: created,
      updatedCount: updated,
      addedSongsCount: addedSongs,
    );
  }

  /// 撤销最近一次按歌手一键归类操作
  Future<bool> undoLastArtistClassification() async {
    await init();
    final snapshot = _artistClassificationSnapshot;
    if (snapshot == null) return false;
    final rollback = _playlists.map((p) => p.clone()).toList();
    _playlists
      ..clear()
      ..addAll(snapshot.map((p) => p.clone()));
    try {
      await _persist(immediate: true);
    } catch (_) {
      _playlists
        ..clear()
        ..addAll(rollback);
      rethrow;
    }
    _artistClassificationSnapshot = null;
    _playlistsController.add(List.from(_playlists));
    return true;
  }

  // ==================== 导出到手机公共存储与本地扫描 ====================

  /// 返回本次可用的音频文件，歌词作为附属文件同步导出。
  Future<List<ExportedMusicFile>> batchExportSongs(List<Song> songs) async {
    final targetDirs = [
      if (Platform.isAndroid) ...[
        Directory('/storage/emulated/0/Music/DMusic'),
        Directory('/storage/emulated/0/Download/DMusic'),
      ],
    ];
    try {
      final external = await getExternalStorageDirectories(
        type: StorageDirectory.music,
      );
      if (external != null) targetDirs.addAll(external);
    } catch (_) {}

    final results = <ExportedMusicFile>[];
    final usedPaths = <String>{};
    for (final song in songs) {
      final localPath = song.localFilePath;
      if (localPath == null || localPath.isEmpty) continue;
      final source = File(localPath);
      try {
        if (await source.length() <= 0) continue;
      } on FileSystemException {
        continue;
      }

      final name = source.uri.pathSegments.last;
      final dot = name.lastIndexOf('.');
      final stem = dot > 0 ? name.substring(0, dot) : name;
      final extension = dot > 0 ? name.substring(dot) : '';
      for (final dir in targetDirs) {
        try {
          await dir.create(recursive: true);
          var exportedStem = stem;
          var destination = File('${dir.path}/$name');
          for (var index = 2; usedPaths.contains(destination.path); index++) {
            exportedStem = '$stem ($index)';
            destination = File('${dir.path}/$exportedStem$extension');
          }
          final bytes = await _copyExportFile(source, destination);
          results.add((song: song, path: destination.path, bytes: bytes));
          usedPaths.add(destination.path);

          final lyricPath = song.lrcPath;
          if (lyricPath != null && lyricPath.isNotEmpty) {
            try {
              await _copyExportFile(
                File(lyricPath),
                File('${dir.path}/$exportedStem.lrc'),
              );
            } on FileSystemException {
              // A missing or unwritable lyric does not invalidate the audio.
            }
          }
          break;
        } on FileSystemException {
          // An existing public directory may still be unwritable on Android.
        }
      }
    }
    return results;
  }

  Future<int> _copyExportFile(File source, File destination) async {
    if (await destination.exists() &&
        await FileSystemEntity.identical(source.path, destination.path)) {
      return source.length();
    }
    final name = destination.uri.pathSegments.last;
    final staging = File(
      '${destination.parent.path}/.dmusic-${DateTime.now().microsecondsSinceEpoch}-$name',
    );
    try {
      await source.copy(staging.path);
      final bytes = await staging.length();
      if (bytes == 0) {
        throw FileSystemException('文件为空', source.path);
      }
      await staging.rename(destination.path);
      return bytes;
    } finally {
      try {
        if (await staging.exists()) await staging.delete();
      } on FileSystemException {
        // Leave the original error for the caller to handle.
      }
    }
  }

  /// 扫描手机本地音乐并导入到曲库
  Future<int> scanDeviceMusic() async {
    await init();
    final scanDirs = [
      Directory('/storage/emulated/0/Music'),
      Directory('/storage/emulated/0/Download'),
      Directory('/storage/emulated/0/Download/DMusic'),
      Directory('/storage/emulated/0/Music/DMusic'),
    ];

    final audioExts = {'.mp3', '.flac', '.wav', '.m4a', '.ogg', '.aac'};
    int newCount = 0;
    final existingPaths = _downloads.map((s) => s.localFilePath).whereType<String>().toSet();

    for (final dir in scanDirs) {
      if (!await dir.exists()) continue;
      try {
        final entities = dir.listSync(recursive: true, followLinks: false);
        for (final entity in entities) {
          if (entity is File) {
            final lowerPath = entity.path.toLowerCase();
            final hasAudioExt = audioExts.any((ext) => lowerPath.endsWith(ext));
            if (hasAudioExt && !existingPaths.contains(entity.path)) {
              try {
                final info = await AudioInspector.inspect(entity);
                if (!info.isValid || info.hasVideo) continue;
                final filename = entity.uri.pathSegments.last;
                final cleanName = filename.replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '');
                String songName = cleanName;
                String artist = '本地歌手';
                if (cleanName.contains(' - ')) {
                  final parts = cleanName.split(' - ');
                  artist = parts[0].trim();
                  songName = parts.sublist(1).join(' - ').trim();
                }

                final song = Song(
                  id: 'local_${DateTime.now().millisecondsSinceEpoch}_$newCount',
                  name: songName,
                  artist: artist,
                  album: '本地曲库',
                  source: '本地扫描',
                  quality: Song.cleanQuality(info.qualityLabel),
                  size: info.sizeMb,
                  fileSizeBytes: info.fileSizeBytes,
                  durationSeconds: info.durationSeconds,
                  isLossless: info.isLossless,
                  localFilePath: entity.path,
                  downloadTime: DateTime.now(),
                );

                try {
                  final scannedStat = await entity.stat();
                  if (scannedStat.type != FileSystemEntityType.notFound) {
                    _verifiedFileFingerprints[entity.path] =
                        _fileFingerprint(scannedStat);
                  }
                } catch (_) {}
                _downloads.insert(0, song);
                existingPaths.add(entity.path);
                newCount++;
              } catch (_) {
                // 单个损坏或无法读取的文件不影响同目录内其余音频。
              }
            }
          }
        }
      } catch (_) {}
    }

    if (newCount > 0) {
      await _persist();
      _downloadsController.add(List.from(_downloads));
    }
    return newCount;
  }
}