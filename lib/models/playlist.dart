import 'song.dart';

class CustomPlaylist {
  final String id;
  String name;
  final DateTime createTime;
  final List<Song> songs;
  String? artistKey;
  final Set<String> excludedSongKeys;

  CustomPlaylist({
    required this.id,
    required this.name,
    required this.createTime,
    required this.songs,
    this.artistKey,
    Set<String>? excludedSongKeys,
  }) : excludedSongKeys = excludedSongKeys ?? <String>{};

  bool get isArtistPlaylist => artistKey != null && artistKey!.trim().isNotEmpty;

  CustomPlaylist clone() => CustomPlaylist(
    id: id,
    name: name,
    createTime: createTime,
    songs: List<Song>.from(songs),
    artistKey: artistKey,
    excludedSongKeys: Set<String>.from(excludedSongKeys),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'createTime': createTime.toIso8601String(),
    'songs': songs.map((s) => s.toJson()).toList(),
    if (artistKey != null && artistKey!.trim().isNotEmpty)
      'artistKey': artistKey,
    if (excludedSongKeys.isNotEmpty)
      'excludedSongKeys': excludedSongKeys.toList(),
  };

  factory CustomPlaylist.fromJson(Map<String, dynamic> json) => CustomPlaylist(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? '新建歌单',
    createTime: DateTime.tryParse(json['createTime']?.toString() ?? '') ?? DateTime.now(),
    songs: (json['songs'] as List? ?? []).map((s) => Song.fromJson(s)).toList(),
    artistKey: json['artistKey'] is String && (json['artistKey'] as String).trim().isNotEmpty
        ? (json['artistKey'] as String).trim()
        : null,
    excludedSongKeys: json['excludedSongKeys'] is List
        ? (json['excludedSongKeys'] as List).whereType<String>().toSet()
        : null,
  );
}
