import 'dart:convert';

import 'playlist.dart';
import 'song.dart';

/// Portable library metadata. URLs, device paths and audio are never included.
class LibraryBackup {
  final List<Song> favorites;
  final List<CustomPlaylist> playlists;

  LibraryBackup({
    required Iterable<Song> favorites,
    required Iterable<CustomPlaylist> playlists,
  }) : favorites = List.unmodifiable(_unique(favorites.map(_portable))),
       playlists = List.unmodifiable(
         playlists.map(
           (p) => CustomPlaylist(
             id: p.id,
             name: p.name,
             createTime: p.createTime,
             songs: _unique(p.songs.map(_portable)),
             artistKey: p.artistKey != null && p.artistKey!.trim().isNotEmpty
                 ? p.artistKey!.trim()
                 : null,
             excludedSongKeys: p.excludedSongKeys
                 .where((k) => k.trim().isNotEmpty)
                 .toSet(),
           ),
         ),
       );

  static List<Song> _unique(Iterable<Song> songs) {
    final keys = <String>{};
    return songs.where((song) => keys.add(song.key)).toList();
  }

  static Map<String, dynamic> _songJson(Song s) => {
    'id': s.id,
    'source': s.source,
    'name': s.name,
    'artist': s.artist,
    'album': s.album,
    'quality': s.quality,
    'durationSeconds': s.durationSeconds,
    'isLossless': s.isLossless,
    'losslessId': s.losslessId,
    'highQualityId': s.highQualityId,
  };

  static Song _portable(Song song) => Song.fromJson(_songJson(song));

  String encode() => const JsonEncoder.withIndent('  ').convert({
    'format': 'dmusic-library',
    'version': 1,
    'favorites': favorites.map(_songJson).toList(),
    'playlists': playlists
        .map(
          (p) => {
            'id': p.id,
            'name': p.name,
            'createTime': p.createTime.toIso8601String(),
            'songs': p.songs.map(_songJson).toList(),
            if (p.artistKey != null && p.artistKey!.trim().isNotEmpty)
              'artistKey': p.artistKey!.trim(),
            if (p.excludedSongKeys.isNotEmpty)
              'excludedSongKeys': (p.excludedSongKeys.toList()..sort()),
          },
        )
        .toList(),
  });

  factory LibraryBackup.decode(String raw) {
    if (utf8.encode(raw).length > 20 * 1024 * 1024) {
      throw const FormatException('备份文件超过 20MB');
    }
    final data = jsonDecode(raw);
    if (data is! Map ||
        data['format'] != 'dmusic-library' ||
        data['version'] != 1 ||
        data['favorites'] is! List ||
        data['playlists'] is! List) {
      throw const FormatException('不是受支持的 DMusic 备份文件');
    }
    String requiredText(Map row, String key) {
      final value = row[key];
      if (value is! String || value.trim().isEmpty || value.length > 4096) {
        throw FormatException('备份字段无效：$key');
      }
      return value;
    }

    Song readSong(dynamic row) {
      if (row is! Map) throw const FormatException('歌曲记录无效');
      requiredText(row, 'id');
      requiredText(row, 'source');
      requiredText(row, 'name');
      for (final field in [
        'artist',
        'album',
        'quality',
        'losslessId',
        'highQualityId',
      ]) {
        if (row[field] != null && row[field] is! String) {
          throw FormatException('歌曲字段无效：$field');
        }
      }
      if (row['durationSeconds'] != null &&
          (row['durationSeconds'] is! int ||
              (row['durationSeconds'] as int) < 0)) {
        throw const FormatException('歌曲时长无效');
      }
      return _portable(Song.fromJson(Map<String, dynamic>.from(row)));
    }

    final ids = <String>{};
    final playlists = (data['playlists'] as List).map((dynamic row) {
      if (row is! Map || row['songs'] is! List) {
        throw const FormatException('歌单记录无效');
      }
      final id = requiredText(row, 'id');
      if (!ids.add(id)) throw const FormatException('备份中存在重复歌单 ID');
      final name = requiredText(row, 'name');
      final created = DateTime.tryParse(requiredText(row, 'createTime'));
      if (created == null) throw const FormatException('歌单创建时间无效');
      String? artistKey;
      final rawArtistKey = row['artistKey'];
      if (rawArtistKey != null) {
        if (rawArtistKey is! String || rawArtistKey.length > 4096) {
          throw const FormatException('歌单字段无效：artistKey');
        }
        final trimmed = rawArtistKey.trim();
        if (trimmed.isNotEmpty) artistKey = trimmed;
      }
      final excludedSongKeys = <String>{};
      final rawExcluded = row['excludedSongKeys'];
      if (rawExcluded != null) {
        if (rawExcluded is! List) {
          throw const FormatException('歌单字段无效：excludedSongKeys');
        }
        for (final key in rawExcluded) {
          if (key is! String || key.trim().isEmpty || key.length > 4096) {
            throw const FormatException('歌单字段无效：excludedSongKeys');
          }
          excludedSongKeys.add(key);
        }
      }
      return CustomPlaylist(
        id: id,
        name: name,
        createTime: created,
        songs: (row['songs'] as List).map(readSong).toList(),
        artistKey: artistKey,
        excludedSongKeys: excludedSongKeys,
      );
    }).toList();
    return LibraryBackup(
      favorites: (data['favorites'] as List).map(readSong),
      playlists: playlists,
    );
  }
}

class LibraryBackupPreview {
  final int newFavorites;
  final int newPlaylists;
  final int mergedPlaylists;
  final int newPlaylistSongs;
  const LibraryBackupPreview({
    required this.newFavorites,
    required this.newPlaylists,
    required this.mergedPlaylists,
    required this.newPlaylistSongs,
  });
}
