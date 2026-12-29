import 'dart:convert';
import 'dart:io';

import 'package:dmusic_app/models/playlist.dart';
import 'package:dmusic_app/models/song.dart';
import 'package:dmusic_app/services/artist_playlist_planner.dart';
import 'package:dmusic_app/services/database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

Song _dl(
  String id,
  String name,
  String artist, {
  String source = 'QQ音乐',
  String quality = '320k 极高',
  bool isLossless = false,
  String? localFilePath = '/music/test.mp3',
  int sizeBytes = 5000000,
}) => Song(
  id: id,
  name: name,
  artist: artist,
  album: '',
  source: source,
  quality: quality,
  isLossless: isLossless,
  localFilePath: localFilePath,
  fileSizeBytes: sizeBytes,
);

void main() {
  bool alwaysAvailable(Song s) =>
      s.localFilePath != null && s.localFilePath!.isNotEmpty;

  test('unlocks only when valid downloaded songs exceed 5 (> 5, i.e. >= 6)', () {
    final fiveSongs = [
      for (var i = 1; i <= 5; i++) _dl('$i', 'Song $i', '周杰伦'),
    ];
    expect(
      ArtistPlaylistPlanner.isLibraryEligible(
        fiveSongs,
        isFileAvailable: alwaysAvailable,
      ),
      isFalse,
    );
    final locked = ArtistPlaylistPlanner.plan(
      downloads: fiveSongs,
      existingPlaylists: const [],
      isFileAvailable: alwaysAvailable,
    );
    expect(locked.unlocked, isFalse);

    // 6th entry with missing physical file still stays locked.
    final withMissing = [...fiveSongs, _dl('6', 'Ghost', '周杰伦', localFilePath: null)];
    final stillLocked = ArtistPlaylistPlanner.plan(
      downloads: withMissing,
      existingPlaylists: const [],
      isFileAvailable: alwaysAvailable,
    );
    expect(stillLocked.unlocked, isFalse);
    expect(stillLocked.missingFilesCount, 1);

    final sixSongs = [...fiveSongs, _dl('6', 'Song 6', '周杰伦')];
    final unlocked = ArtistPlaylistPlanner.plan(
      downloads: sixSongs,
      existingPlaylists: const [],
      isFileAvailable: alwaysAvailable,
    );
    expect(unlocked.unlocked, isTrue);
    expect(unlocked.plans.single.artistName, '周杰伦');
    expect(unlocked.plans.single.songs, hasLength(6));
  });

  test('respects manually split Mao Buyi playlists without duplicating them', () {
    final maoSongs = [
      for (var i = 1; i <= 10; i++) _dl('m$i', '毛歌 $i', '毛不易'),
    ];
    final existing = [
      CustomPlaylist(
        id: 'p1',
        name: '毛不易-深夜慢歌',
        createTime: DateTime(2026, 12, 1),
        songs: maoSongs.sublist(0, 5),
      ),
      CustomPlaylist(
        id: 'p2',
        name: '毛不易-Live现场',
        createTime: DateTime(2026, 12, 2),
        songs: maoSongs.sublist(5, 10),
      ),
    ];

    // All 10 songs are already manually organized -> no third playlist generated.
    final result = ArtistPlaylistPlanner.plan(
      downloads: maoSongs,
      existingPlaylists: existing,
      isFileAvailable: alwaysAvailable,
    );
    expect(result.unlocked, isTrue);
    expect(result.plans, isEmpty);
    expect(result.skippedInPlaylistCount, 10);

    // Adding 5 new uncategorized songs surfaces both existing Mao Buyi playlists for choice.
    final extraSongs = [
      for (var i = 11; i <= 15; i++) _dl('m$i', '毛新歌 $i', '毛不易'),
    ];
    final withNew = ArtistPlaylistPlanner.plan(
      downloads: [...maoSongs, ...extraSongs],
      existingPlaylists: existing,
      isFileAvailable: alwaysAvailable,
    );
    expect(withNew.plans, hasLength(1));
    final plan = withNew.plans.single;
    expect(plan.songs, hasLength(5));
    expect(plan.hasAmbiguousTargets, isTrue);
    expect(plan.matchedPlaylists.map((p) => p.id), containsAll(['p1', 'p2']));
  });

  test('normalizes multi-artist, feat., parenthetical alias, dot spacing, and preserves AC/DC', () {
    expect(ArtistPlaylistPlanner.extractArtists('AC/DC'), ['AC/DC']);
    expect(
      ArtistPlaylistPlanner.extractArtists('周杰伦 / 费玉清'),
      ['周杰伦'],
    );
    expect(
      ArtistPlaylistPlanner.extractArtists('周杰伦 / 费玉清', includeCoArtists: true),
      ['周杰伦', '费玉清'],
    );
    expect(
      ArtistPlaylistPlanner.extractArtists('林俊杰 (feat. 蔡卓妍)', includeCoArtists: true),
      ['林俊杰', '蔡卓妍'],
    );
    expect(
      ArtistPlaylistPlanner.extractArtists('Taylor Swift (泰勒·斯威夫特)'),
      ['Taylor Swift'],
    );
    expect(
      ArtistPlaylistPlanner.extractArtists('未知歌手'),
      isEmpty,
    );
    expect(
      ArtistPlaylistPlanner.extractArtists('群星'),
      isEmpty,
    );
    expect(
      ArtistPlaylistPlanner.extractArtists('歌手A、歌手B、歌手C、歌手D'),
      isEmpty,
    );

    final downloads = [
      _dl('1', '泡沫', 'G.E.M. 邓紫棋'),
      _dl('2', '光年之外', 'G.E.M.邓紫棋'),
      _dl('3', '喜欢你', 'G.E.M. 邓紫棋 (邓紫棋)'),
      _dl('4', '多远都要在一起', 'G.E.M. 邓紫棋'),
      _dl('5', '句号', 'G.E.M. 邓紫棋'),
      _dl('6', '来自天堂的魔鬼', 'G.E.M.邓紫棋'),
    ];
    final res = ArtistPlaylistPlanner.plan(
      downloads: downloads,
      existingPlaylists: const [],
      isFileAvailable: alwaysAvailable,
    );
    expect(res.plans, hasLength(1));
    expect(res.plans.single.songs, hasLength(6));
  });

  test('deduplicates cross-source duplicates keeping highest quality, retains Live, skips Bili & instrumentals', () {
    final downloads = [
      // Cross-source duplicates: QQ 128k + Netease FLAC -> counts as 1 and picks FLAC.
      _dl('q1', '晴天', '周杰伦', source: 'QQ音乐', quality: '128k 标准'),
      _dl('n1', '晴天', '周杰伦', source: '网易云', quality: 'FLAC 无损', isLossless: true),
      // Live version stays separate from studio version!
      _dl('l1', '晴天 (Live)', '周杰伦'),
      _dl('2', '稻香', '周杰伦'),
      _dl('3', '七里香', '周杰伦'),
      _dl('4', '发如雪', '周杰伦'),
      // Instrumental excluded by default!
      _dl('i1', '花海 (伴奏)', '周杰伦'),
      // Bilibili UP host excluded by default!
      _dl('b1', '翻唱合集', '音乐搬运UP', source: '哔哩哔哩'),
      _dl('b2', '翻唱2', '音乐搬运UP', source: '哔哩哔哩'),
      _dl('b3', '翻唱3', '音乐搬运UP', source: '哔哩哔哩'),
      _dl('b4', '翻唱4', '音乐搬运UP', source: '哔哩哔哩'),
      _dl('b5', '翻唱5', '音乐搬运UP', source: '哔哩哔哩'),
    ];

    final res = ArtistPlaylistPlanner.plan(
      downloads: downloads,
      existingPlaylists: const [],
      options: const ArtistClassifyOptions(minSongsPerArtist: 5),
      isFileAvailable: alwaysAvailable,
    );
    expect(res.skippedBilibiliCount, 5);
    expect(res.skippedInstrumentalCount, 1);
    expect(res.deduplicatedCount, 1);
    expect(res.plans, hasLength(1));
    final songs = res.plans.single.songs;
    expect(songs, hasLength(5));
    expect(songs.firstWhere((s) => s.baseName == '晴天' && !s.isLive).source, '网易云');
    expect(songs.any((s) => s.isLive), isTrue);
  });

  test('DatabaseService atomic apply persists unique playlists, remembers excluded removals, and supports undo', () async {
    final dir = await Directory.systemTemp.createTemp('dmusic-artist-db-');
    addTearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    PathProviderPlatform.instance = _TestPaths(dir.path);

    final pinnedManual = CustomPlaylist(
      id: 'manual_pinned',
      name: '车载DJ',
      createTime: DateTime(2026, 12, 1),
      songs: [_dl('dj1', '电音', 'DJ小张')],
    );
    await File('${dir.path}/dmusic_library.json').writeAsString(
      jsonEncode({
        'downloads': [
          for (var i = 1; i <= 5; i++) _dl('z$i', '周歌 $i', '周杰伦').toJson(),
          for (var i = 1; i <= 5; i++) _dl('l$i', '林歌 $i', '林俊杰').toJson(),
        ],
        'favorites': [],
        'history': [],
        'playlists': [pinnedManual.toJson()],
      }),
    );

    final db = DatabaseService();
    await db.init();
    final beforeCount = db.playlists.length;

    final planRes = ArtistPlaylistPlanner.plan(
      downloads: db.downloads,
      existingPlaylists: db.playlists,
      options: const ArtistClassifyOptions(minSongsPerArtist: 5),
      isFileAvailable: alwaysAvailable,
    );
    expect(planRes.plans, hasLength(2));

    final summary = await db.applyArtistPlaylistPlans([
      for (final p in planRes.plans)
        ArtistPlaylistApplyAction(
          artistKey: p.artistKey,
          playlistName: p.artistName,
          songs: p.songs,
        ),
    ]);
    expect(summary.createdCount, 2);
    expect(summary.updatedCount, 0);
    expect(summary.addedSongsCount, 10);
    expect(db.playlists, hasLength(beforeCount + 2));
    // Existing manual playlist remains pinned at top.
    expect(db.playlists.first.id, 'manual_pinned');
    // Newly created playlists have distinct IDs and artistKey bound.
    expect(db.playlists.map((p) => p.id).toSet().length, db.playlists.length);
    final zhouPl = db.playlists.firstWhere((p) => p.name == '周杰伦');
    expect(zhouPl.isArtistPlaylist, isTrue);

    // Manually removing a song records excludedSongKeys so planning won't re-add it.
    await db.removeSongFromPlaylist(zhouPl.id, 'QQ音乐::z1');
    expect(zhouPl.excludedSongKeys, contains('QQ音乐::z1'));
    final afterRemovePlan = ArtistPlaylistPlanner.plan(
      downloads: db.downloads,
      existingPlaylists: db.playlists,
      options: const ArtistClassifyOptions(
        minSongsPerArtist: 5,
        skipSongsInOtherPlaylists: false,
      ),
      isFileAvailable: alwaysAvailable,
    );
    // z1 was excluded; z2..z5 are already in zhouPl -> zero new additions to propose!
    expect(
      afterRemovePlan.plans.where((p) => p.artistKey == '周杰伦'),
      isEmpty,
    );

    // Undo restores exact pre-classification playlist list.
    final undone = await db.undoLastArtistClassification();
    expect(undone, isTrue);
    expect(db.playlists.map((p) => p.id).toList(), ['manual_pinned']);
    expect(db.canUndoArtistClassification, isFalse);
  });
}
