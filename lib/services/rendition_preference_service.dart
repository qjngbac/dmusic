import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../models/song.dart';
import 'music_api.dart';

/// Keeps recording choices separate from transient search filters and audio URLs.
class RenditionPreferenceService {
  // Keep the named argument public while the storage field stays private.
  // ignore: prefer_initializing_formals
  RenditionPreferenceService({File? file}) : _file = file;
  static final instance = RenditionPreferenceService();
  File? _file;
  Future<void>? _initializing;
  Future<void> _writes = Future.value();
  final Map<String, Song> _preferred = {};

  static String groupKey(Song song) {
    final artists = song.artist.toLowerCase().split(RegExp(r'[,;/、&+]+'))
        .map((part) => part.trim().replaceAll(RegExp(r'\s+'), ' '))
        .where((part) => part.isNotEmpty).toSet().toList()..sort();
    return jsonEncode([song.baseName, artists]);
  }

  Future<void> init() => _initializing ??= _load();
  Future<void> _load() async {
    _file ??= File('${(await getApplicationDocumentsDirectory()).path}/dmusic_rendition_preferences.json');
    if (!await _file!.exists()) return;
    try {
      final data = jsonDecode(await _file!.readAsString());
      if (data is! Map) return;
      for (final entry in data.entries) {
        if (entry.key is! String || entry.value is! Map) continue;
        try {
          final song = Song.fromJson(Map<String, dynamic>.from(entry.value as Map));
          if (song.id.isNotEmpty && groupKey(song) == entry.key) {
            _preferred[entry.key as String] = song;
            MusicApi.rememberPreferredRecording(song);
          }
        } on FormatException {
          continue;
        } on TypeError {
          continue;
        }
      }
    } on FormatException { return; }
  }

  Song? preferredFor(Song song) => _preferred[groupKey(song)];
  bool isPreferred(Song song) => preferredFor(song)?.key == song.key;

  Song choose(Song original, List<Song> candidates, {bool allowOffList = true}) {
    final preferred = preferredFor(original);
    if (preferred == null) return original;
    for (final song in candidates) {
      if (song.key == preferred.key) return song;
    }
    for (final song in candidates) {
      if (MusicApi.isSameRecording(preferred, song, requireEvidence: true)) {
        // A verified alias must keep the same strict rules if its link fails.
        MusicApi.rememberPreferredRecording(song);
        return song;
      }
    }
    // Keep the selected recording when search omits it. Normal resolution can
    // still try verified sources; a studio/live/remix substitute is not chosen.
    return allowOffList ? preferred.copyWith() : original;
  }

  Future<void> setPreferred(Song song) async {
    await init();
    final saved = song.copyWith(audioUrl: null, audioUrlTimestamp: null,
        audioUrlQuality: null, audioUrlSource: null, localFilePath: null,
        lrcPath: null, fileSizeBytes: 0, size: '', downloadTime: null);
    _preferred[groupKey(song)] = saved;
    MusicApi.rememberPreferredRecording(saved);
    final snapshot = jsonEncode(_preferred.map((key, value) => MapEntry(key, value.toJson())));
    final write = _writes.then((_) async {
      final temp = File('${_file!.path}.tmp');
      await temp.writeAsString(snapshot, flush: true);
      await temp.rename(_file!.path);
    });
    _writes = write.catchError((Object _) {});
    await write;
  }
}
