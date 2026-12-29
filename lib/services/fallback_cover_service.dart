import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models/song.dart';

/// Deterministic offline fallback cover service.
///
/// Uses a 32-bit FNV-1a hash of the normalized song title + artist so the same
/// song always maps to the same curated cover across restarts and across all
/// surfaces (library, bottom mini player, full-screen player, lockscreen,
/// Dynamic Island / Live Alerts, and 4x2 desktop vinyl widget).
class FallbackCoverService {
  static const int coverCount = 12;
  static const String _assetPrefix = 'assets/fallback_covers/cover_';
  static final Map<String, String> _cachedPaths = <String, String>{};

  static String songKey(Song song) {
    final cleanName = Song.cleanTitle(song.name).trim().toLowerCase();
    final cleanArtist = song.artist.trim().toLowerCase();
    if (cleanName.isNotEmpty || cleanArtist.isNotEmpty) {
      return '$cleanName::$cleanArtist';
    }
    return '${song.source}::${song.id}';
  }

  /// Deterministic 32-bit FNV-1a hash (stable across Dart VM restarts).
  static int stableHash32(String input) {
    var hash = 0x811c9dc5;
    final bytes = utf8.encode(input);
    for (final b in bytes) {
      hash ^= b;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash;
  }

  static int indexForKey(String key) {
    if (key.isEmpty) return 0;
    return stableHash32(key) % coverCount;
  }

  static String assetPathForKey(String key) {
    final idx = indexForKey(key) + 1;
    final padded = idx.toString().padLeft(2, '0');
    return '$_assetPrefix$padded.jpg';
  }

  static String assetPathForSong(Song song) => assetPathForKey(songKey(song));

  /// Returns an already-cached local file path synchronously if available.
  static String? cachedFilePathSync(Song song) {
    final asset = assetPathForSong(song);
    final cached = _cachedPaths[asset];
    if (cached != null && File(cached).existsSync()) {
      return cached;
    }
    return null;
  }

  /// Materializes the deterministic fallback asset to a local temp file so
  /// Android lockscreen MediaSession (`Uri.file`) and the 4x2 desktop widget
  /// (`BitmapFactory.decodeFile`) can read it directly.
  static Future<String?> ensureCachedFilePath(Song song) {
    return ensureCachedFilePathForAsset(assetPathForSong(song));
  }

  static Future<String?> ensureCachedFilePathForAsset(String assetPath) async {
    final cached = _cachedPaths[assetPath];
    if (cached != null && File(cached).existsSync()) {
      return cached;
    }
    try {
      final dir = await getTemporaryDirectory();
      final coverDir = Directory('${dir.path}/dmusic_fallback_covers');
      if (!await coverDir.exists()) {
        await coverDir.create(recursive: true);
      }
      final fileName = assetPath.split('/').last;
      final file = File('${coverDir.path}/$fileName');
      if (!await file.exists() || await file.length() == 0) {
        final data = await rootBundle.load(assetPath);
        await file.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      }
      _cachedPaths[assetPath] = file.path;
      return file.path;
    } catch (_) {
      return null;
    }
  }
}

/// Reusable cover widget that loads `song.coverUrl` when present and falls back
/// seamlessly to the song's deterministic local curated cover artwork.
class SongCoverImage extends StatelessWidget {
  final Song song;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget? placeholder;

  const SongCoverImage({
    super.key,
    required this.song,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.placeholder,
  });

  Widget _buildAssetFallback() {
    final assetPath = FallbackCoverService.assetPathForSong(song);
    return Image.asset(
      assetPath,
      width: width,
      height: height,
      fit: fit,
      errorBuilder: (_, _, _) =>
          placeholder ??
          Container(
            width: width,
            height: height,
            color: const Color(0xFF1E293B),
            child: const Icon(Icons.music_note_rounded, color: Colors.white38),
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = song.coverUrl.trim();
    if (url.isEmpty) {
      return _buildAssetFallback();
    }
    return Image.network(
      url,
      width: width,
      height: height,
      fit: fit,
      errorBuilder: (_, _, _) => _buildAssetFallback(),
    );
  }
}