import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dmusic_app/models/library_backup.dart';
import 'package:dmusic_app/models/playlist.dart';
import 'package:dmusic_app/models/song.dart';
import 'package:dmusic_app/services/database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

Song _song(String id, String source) => Song(
  id: id,
  source: source,
  name: 'Song $id',
  artist: 'Artist',
  album: '',
  audioUrl: 'https://audio.example/token=secret',
  coverUrl: 'https://cover.example/?token=secret',
  localFilePath: '/private/song.mp3',
  lrcPath: '/private/song.lrc',
);

void main() {
  test(
    'backup excludes local paths and URLs and deduplicates by source key',
    () {
      final backup = LibraryBackup(
        favorites: [_song('1', 'QQ音乐'), _song('1', 'QQ音乐'), _song('1', '网易云')],
        playlists: [],
      );
      final encoded = backup.encode();
      expect(encoded, isNot(contains('secret')));
      expect(encoded, isNot(contains('/private')));
      expect(encoded, isNot(contains('https://')));
      final restored = LibraryBackup.decode(encoded);
      expect(restored.favorites.map((s) => s.key), ['QQ音乐::1', '网易云::1']);
      expect(restored.favorites.first.localFilePath, isNull);
      expect(restored.favorites.first.audioUrl, isNull);
    },
  );

  test('backup rejects unsupported versions and malformed rows', () {
    for (final data in [
      {
        'format': 'dmusic-library',
        'version': 99,
        'favorites': [],
        'playlists': [],
      },
      {
        'format': 'dmusic-library',
        'version': 1,
        'favorites': [
          {'id': ''},
        ],
        'playlists': [],
      },
      {
        'format': 'dmusic-library',
        'version': 1,
        'favorites': [],
        'playlists': [
          {'id': 'p'},
        ],
      },
    ]) {
      expect(
        () => LibraryBackup.decode(jsonEncode(data)),
        throwsFormatException,
      );
    }
  });

  test(
    'preview is read only; confirmed merge preserves existing order and data',
    () async {
      final result = await Isolate.run(() async {
        final directory = await Directory.systemTemp.createTemp(
          'dmusic-backup-test-',
        );
        PathProviderPlatform.instance = _Paths(directory.path);
        try {
          final db = DatabaseService();
          await db.init();
          final existing = await db.createPlaylist('Existing');
          await db.addSongToPlaylist(existing.id, _song('1', 'QQ音乐'));
          await db.toggleFavorite(_song('1', 'QQ音乐'));
          final backup = LibraryBackup(
            favorites: [_song('1', 'QQ音乐'), _song('1', '网易云')],
            playlists: [
              CustomPlaylist(
                id: existing.id,
                name: 'Changed',
                createTime: DateTime(2020),
                songs: [
                  _song('2', 'QQ音乐'),
                  _song('1', 'QQ音乐'),
                  _song('2', 'QQ音乐'),
                ],
              ),
              CustomPlaylist(
                id: 'new',
                name: 'New',
                createTime: DateTime(2021),
                songs: [_song('3', 'QQ音乐')],
              ),
            ],
          );
          final preview = db.previewLibraryBackup(backup);
          final before = db.favorites.length;
          await db.importLibraryBackup(backup);
          final main =
              jsonDecode(
                    await File(
                      '${directory.path}/dmusic_library.json',
                    ).readAsString(),
                  )
                  as Map;
          return {
            'before': before,
            'preview': [
              preview.newFavorites,
              preview.newPlaylists,
              preview.mergedPlaylists,
              preview.newPlaylistSongs,
            ],
            'favorites': db.favorites.map((s) => s.key).toList(),
            'name': db.playlists.first.name,
            'songs': db.playlists.first.songs.map((s) => s.key).toList(),
            'keptPath': db.favorites.first.localFilePath,
            'importPath': db.favorites.last.localFilePath,
            'persisted': (main['favorites'] as List).length,
          };
        } finally {
          await directory.delete(recursive: true);
        }
      });
      expect(result['before'], 1);
      expect(result['preview'], [1, 1, 1, 2]);
      expect(result['favorites'], ['QQ音乐::1', '网易云::1']);
      expect(result['name'], 'Existing');
      expect(result['songs'], ['QQ音乐::1', 'QQ音乐::2']);
      expect(result['keptPath'], '/private/song.mp3');
      expect(result['importPath'], isNull);
      expect(result['persisted'], 2);
    },
  );

  test(
    'failed import rolls back additions and leaves the existing library intact',
    () async {
      final result = await Isolate.run(() async {
        final directory = await Directory.systemTemp.createTemp(
          'dmusic-backup-failure-',
        );
        PathProviderPlatform.instance = _Paths(directory.path);
        try {
          final db = DatabaseService();
          await db.init();
          final playlist = await db.createPlaylist('Existing');
          await db.addSongToPlaylist(playlist.id, _song('old', 'QQ音乐'));
          // Block the atomic staging file so no library replacement can happen.
          await Directory('${directory.path}/dmusic_library.json.tmp').create();
          var failed = false;
          try {
            await db.importLibraryBackup(
              LibraryBackup(
                favorites: [_song('new', 'QQ音乐')],
                playlists: [
                  CustomPlaylist(
                    id: playlist.id,
                    name: 'Renamed',
                    createTime: DateTime(2020),
                    songs: [_song('new', 'QQ音乐')],
                  ),
                ],
              ),
            );
          } catch (_) {
            failed = true;
          }
          return {
            'failed': failed,
            'favorites': db.favorites.length,
            'songs': db.playlists.single.songs.map((s) => s.id).toList(),
            'name': db.playlists.single.name,
          };
        } finally {
          await directory.delete(recursive: true);
        }
      });
      expect(result, {
        'failed': true,
        'favorites': 0,
        'songs': ['old'],
        'name': 'Existing',
      });
    },
  );

  test(
    'backup preserves artistKey and excludedSongKeys and validates their types',
    () {
      final backup = LibraryBackup(
        favorites: [],
        playlists: [
          CustomPlaylist(
            id: 'artist-1',
            name: '周杰伦',
            createTime: DateTime(2026, 12, 10),
            songs: [_song('1', 'QQ音乐')],
            artistKey: '  周杰伦  ',
            excludedSongKeys: {'网易云::2', 'QQ音乐::3'},
          ),
        ],
      );
      final encoded = backup.encode();
      expect(encoded, isNot(contains('secret')));
      expect(encoded, isNot(contains('https://')));
      final decoded = LibraryBackup.decode(encoded);
      final playlist = decoded.playlists.single;
      expect(playlist.artistKey, '周杰伦');
      expect(playlist.isArtistPlaylist, isTrue);
      expect(playlist.excludedSongKeys, {'QQ音乐::3', '网易云::2'});

      // Malformed optional fields must be rejected.
      for (final bad in [
        {
          'format': 'dmusic-library',
          'version': 1,
          'favorites': [],
          'playlists': [
            {
              'id': 'p1',
              'name': 'Bad',
              'createTime': '2026-12-10T00:00:00.000',
              'songs': [],
              'artistKey': 123,
            },
          ],
        },
        {
          'format': 'dmusic-library',
          'version': 1,
          'favorites': [],
          'playlists': [
            {
              'id': 'p1',
              'name': 'Bad',
              'createTime': '2026-12-10T00:00:00.000',
              'songs': [],
              'excludedSongKeys': ['valid', ''],
            },
          ],
        },
      ]) {
        expect(() => LibraryBackup.decode(jsonEncode(bad)), throwsFormatException);
      }
    },
  );

  test(
    'merge fills missing artistKey and merges excludedSongKeys; failed import rolls both back',
    () async {
      final result = await Isolate.run(() async {
        final directory = await Directory.systemTemp.createTemp(
          'dmusic-backup-artist-',
        );
        PathProviderPlatform.instance = _Paths(directory.path);
        try {
          final db = DatabaseService();
          await db.init();
          final existing = await db.createPlaylist('Jay');
          await db.addSongToPlaylist(existing.id, _song('1', 'QQ音乐'));

          final backup = LibraryBackup(
            favorites: [],
            playlists: [
              CustomPlaylist(
                id: existing.id,
                name: 'Jay Backup',
                createTime: DateTime(2026, 12, 10),
                songs: [_song('1', 'QQ音乐'), _song('2', 'QQ音乐')],
                artistKey: 'jay',
                excludedSongKeys: {'QQ音乐::9'},
              ),
              CustomPlaylist(
                id: 'new-artist',
                name: 'JJ',
                createTime: DateTime(2026, 12, 11),
                songs: [_song('3', 'QQ音乐')],
                artistKey: 'jj',
                excludedSongKeys: {'网易云::8'},
              ),
            ],
          );

          // First verify rollback when persist fails.
          await Directory('${directory.path}/dmusic_library.json.tmp').create();
          var failed = false;
          try {
            await db.importLibraryBackup(backup);
          } catch (_) {
            failed = true;
          }
          final afterFail = {
            'failed': failed,
            'artistKey': db.playlists.single.artistKey,
            'excluded': db.playlists.single.excludedSongKeys.toList(),
            'playlistCount': db.playlists.length,
          };

          // Remove blocker and verify successful merge + persistence.
          await Directory('${directory.path}/dmusic_library.json.tmp').delete();
          await db.importLibraryBackup(backup);
          return {
            'afterFail': afterFail,
            'mergedArtistKey': db.playlists.first.artistKey,
            'mergedExcluded': db.playlists.first.excludedSongKeys.toList(),
            'newArtistKey': db.playlists.last.artistKey,
            'newExcluded': db.playlists.last.excludedSongKeys.toList(),
          };
        } finally {
          await directory.delete(recursive: true);
        }
      });

      expect(result['afterFail'], {
        'failed': true,
        'artistKey': isNull,
        'excluded': <String>[],
        'playlistCount': 1,
      });
      expect(result['mergedArtistKey'], 'jay');
      expect(result['mergedExcluded'], ['QQ音乐::9']);
      expect(result['newArtistKey'], 'jj');
      expect(result['newExcluded'], ['网易云::8']);
    },
  );
}
