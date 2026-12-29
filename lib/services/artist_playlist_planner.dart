import 'dart:io';

import '../models/playlist.dart';
import '../models/song.dart';

class ArtistClassifyOptions {
  const ArtistClassifyOptions({
    this.minSongsPerArtist = 5,
    this.skipSongsInOtherPlaylists = true,
    this.excludeBilibili = true,
    this.excludeInstrumentals = true,
    this.deduplicateCrossSource = true,
    this.includeCoArtists = false,
  });

  final int minSongsPerArtist;
  final bool skipSongsInOtherPlaylists;
  final bool excludeBilibili;
  final bool excludeInstrumentals;
  final bool deduplicateCrossSource;
  final bool includeCoArtists;

  ArtistClassifyOptions copyWith({
    int? minSongsPerArtist,
    bool? skipSongsInOtherPlaylists,
    bool? excludeBilibili,
    bool? excludeInstrumentals,
    bool? deduplicateCrossSource,
    bool? includeCoArtists,
  }) => ArtistClassifyOptions(
    minSongsPerArtist: minSongsPerArtist ?? this.minSongsPerArtist,
    skipSongsInOtherPlaylists:
        skipSongsInOtherPlaylists ?? this.skipSongsInOtherPlaylists,
    excludeBilibili: excludeBilibili ?? this.excludeBilibili,
    excludeInstrumentals: excludeInstrumentals ?? this.excludeInstrumentals,
    deduplicateCrossSource:
        deduplicateCrossSource ?? this.deduplicateCrossSource,
    includeCoArtists: includeCoArtists ?? this.includeCoArtists,
  );
}

class ArtistPlaylistPlan {
  ArtistPlaylistPlan({
    required this.artistKey,
    required this.artistName,
    required this.songs,
    required this.matchedPlaylists,
  });

  final String artistKey;
  final String artistName;
  final List<Song> songs;
  final List<CustomPlaylist> matchedPlaylists;

  bool get hasAmbiguousTargets => matchedPlaylists.length > 1;

  CustomPlaylist? get defaultTargetPlaylist =>
      matchedPlaylists.length == 1 ? matchedPlaylists.first : null;

  /// Filter out duplicates or songs the user previously removed from [target].
  List<Song> resolveSongsToAdd(
    CustomPlaylist? target, {
    required bool deduplicateCrossSource,
  }) {
    if (target == null) return List<Song>.from(songs);
    final existingKeys = target.songs.map((s) => s.key).toSet();
    final existingIdentities = target.songs
        .map((s) => '${s.source}::${s.id}')
        .toSet();
    final existingVersions = deduplicateCrossSource
        ? target.songs.map(ArtistPlaylistPlanner.recordingVersionKey).toSet()
        : const <String>{};

    final result = <Song>[];
    for (final song in songs) {
      if (existingKeys.contains(song.key) ||
          existingIdentities.contains('${song.source}::${song.id}') ||
          target.excludedSongKeys.contains(song.key)) {
        continue;
      }
      if (deduplicateCrossSource &&
          existingVersions.contains(
            ArtistPlaylistPlanner.recordingVersionKey(song),
          )) {
        continue;
      }
      result.add(song);
    }
    return result;
  }
}

class ArtistPlanningResult {
  const ArtistPlanningResult({
    required this.totalDownloads,
    required this.availableDownloads,
    required this.missingFilesCount,
    required this.unlocked,
    required this.plans,
    required this.belowThresholdArtistCount,
    required this.belowThresholdSongCount,
    required this.skippedInPlaylistCount,
    required this.skippedBilibiliCount,
    required this.skippedInstrumentalCount,
    required this.skippedGenericArtistCount,
    required this.deduplicatedCount,
  });

  final int totalDownloads;
  final int availableDownloads;
  final int missingFilesCount;
  final bool unlocked;
  final List<ArtistPlaylistPlan> plans;
  final int belowThresholdArtistCount;
  final int belowThresholdSongCount;
  final int skippedInPlaylistCount;
  final int skippedBilibiliCount;
  final int skippedInstrumentalCount;
  final int skippedGenericArtistCount;
  final int deduplicatedCount;
}

class ArtistPlaylistApplyAction {
  const ArtistPlaylistApplyAction({
    required this.artistKey,
    required this.playlistName,
    required this.songs,
    this.targetPlaylistId,
  });

  final String artistKey;
  final String playlistName;
  final String? targetPlaylistId;
  final List<Song> songs;
}

class ArtistApplySummary {
  const ArtistApplySummary({
    required this.createdCount,
    required this.updatedCount,
    required this.addedSongsCount,
  });

  final int createdCount;
  final int updatedCount;
  final int addedSongsCount;
}

class ArtistPlaylistPlanner {
  /// Strict prerequisite: total downloaded songs must exceed 5 (> 5, i.e., >= 6).
  static const int minDownloadsRequired = 6;

  static const Set<String> _ignoredArtists = {
    '未知歌手',
    '未知',
    '群星',
    '华语群星',
    '欧美群星',
    '日韩群星',
    'various artists',
    'va',
    'soundtrack',
    'ost',
    '原声带',
    '影视原声',
    '纯音乐',
    'dj',
    '网络歌手',
  };

  static bool isLibraryEligible(
    List<Song> downloads, {
    bool Function(Song song)? isFileAvailable,
  }) {
    final checker = isFileAvailable ?? defaultFileAvailable;
    var count = 0;
    for (final song in downloads) {
      if (checker(song)) {
        count++;
        if (count >= minDownloadsRequired) return true;
      }
    }
    return false;
  }

  static bool defaultFileAvailable(Song song) {
    final path = song.localFilePath;
    if (path == null || path.trim().isEmpty) return false;
    try {
      final file = File(path);
      return file.existsSync() && file.lengthSync() > 0;
    } catch (_) {
      return false;
    }
  }

  /// Build grouping plans strictly in memory without side effects.
  static ArtistPlanningResult plan({
    required List<Song> downloads,
    required List<CustomPlaylist> existingPlaylists,
    ArtistClassifyOptions options = const ArtistClassifyOptions(),
    bool Function(Song song)? isFileAvailable,
  }) {
    final fileChecker = isFileAvailable ?? defaultFileAvailable;
    final validDownloads = <Song>[];
    var missingFilesCount = 0;
    for (final song in downloads) {
      if (fileChecker(song)) {
        validDownloads.add(song);
      } else {
        missingFilesCount++;
      }
    }

    final unlocked = validDownloads.length >= minDownloadsRequired;
    final inPlaylistKeys = <String>{};
    for (final pl in existingPlaylists) {
      for (final s in pl.songs) {
        inPlaylistKeys.add(s.key);
      }
    }

    var skippedInPlaylistCount = 0;
    var skippedBilibiliCount = 0;
    var skippedInstrumentalCount = 0;
    var skippedGenericArtistCount = 0;
    var deduplicatedCount = 0;

    final grouped = <String, List<Song>>{};
    final displayFreq = <String, Map<String, int>>{};

    for (final song in validDownloads) {
      if (options.skipSongsInOtherPlaylists &&
          inPlaylistKeys.contains(song.key)) {
        skippedInPlaylistCount++;
        continue;
      }
      if (options.excludeBilibili && song.source == '哔哩哔哩') {
        skippedBilibiliCount++;
        continue;
      }
      if (options.excludeInstrumentals && song.isInstrumental) {
        skippedInstrumentalCount++;
        continue;
      }

      final extracted = extractArtists(
        song.artist,
        includeCoArtists: options.includeCoArtists,
      );
      if (extracted.isEmpty) {
        skippedGenericArtistCount++;
        continue;
      }

      for (final token in extracted) {
        final key = normalizeArtistKey(token);
        if (key.isEmpty || _ignoredArtists.contains(key)) continue;
        (grouped[key] ??= []).add(song);
        final counts = displayFreq[key] ??= {};
        counts[token] = (counts[token] ?? 0) + 1;
      }
    }

    final candidatePlans = <ArtistPlaylistPlan>[];
    var belowThresholdArtistCount = 0;
    var belowThresholdSongCount = 0;

    for (final entry in grouped.entries) {
      final key = entry.key;
      var songs = entry.value;
      if (options.deduplicateCrossSource) {
        final deduped = _deduplicateArtistSongs(songs);
        deduplicatedCount += songs.length - deduped.length;
        songs = deduped;
      }

      if (songs.length < options.minSongsPerArtist) {
        belowThresholdArtistCount++;
        belowThresholdSongCount += songs.length;
        continue;
      }

      final bestName = _pickBestDisplayName(displayFreq[key]!);
      final matched = _matchExistingPlaylists(
        artistKey: key,
        playlists: existingPlaylists,
      );

      final planItem = ArtistPlaylistPlan(
        artistKey: key,
        artistName: bestName,
        songs: songs,
        matchedPlaylists: matched,
      );

      // If a single existing target already contains every song (or remaining
      // ones were manually removed by the user), skip noise in the preview list.
      if (matched.length == 1 &&
          planItem
              .resolveSongsToAdd(
                matched.first,
                deduplicateCrossSource: options.deduplicateCrossSource,
              )
              .isEmpty) {
        continue;
      }

      candidatePlans.add(planItem);
    }

    candidatePlans.sort((a, b) {
      final lenCmp = b.songs.length.compareTo(a.songs.length);
      return lenCmp != 0 ? lenCmp : a.artistName.compareTo(b.artistName);
    });

    return ArtistPlanningResult(
      totalDownloads: downloads.length,
      availableDownloads: validDownloads.length,
      missingFilesCount: missingFilesCount,
      unlocked: unlocked,
      plans: candidatePlans,
      belowThresholdArtistCount: belowThresholdArtistCount,
      belowThresholdSongCount: belowThresholdSongCount,
      skippedInPlaylistCount: skippedInPlaylistCount,
      skippedBilibiliCount: skippedBilibiliCount,
      skippedInstrumentalCount: skippedInstrumentalCount,
      skippedGenericArtistCount: skippedGenericArtistCount,
      deduplicatedCount: deduplicatedCount,
    );
  }

  /// Recording identity distinguishing studio, live, and instrumental versions.
  static String recordingVersionKey(Song song) =>
      '${song.baseName}|live:${song.isLive ? 1 : 0}|inst:${song.isInstrumental ? 1 : 0}';

  static List<String> extractArtists(
    String rawArtist, {
    bool includeCoArtists = false,
  }) {
    var text = rawArtist.replaceAll('\u3000', ' ').trim();
    if (text.isEmpty || _ignoredArtists.contains(text.toLowerCase())) {
      return const [];
    }

    final results = <String>[];
    final seenKeys = <String>{};

    void addCandidate(String candidate) {
      final cleaned = _cleanSingleArtist(candidate);
      if (cleaned.isEmpty) return;
      final key = normalizeArtistKey(cleaned);
      if (key.isEmpty || _ignoredArtists.contains(key)) return;
      if (seenKeys.add(key)) results.add(cleaned);
    }

    // Extract `(feat. ...)` / `[ft. ...]` before stripping parenthetical aliases.
    final featBracketRegex = RegExp(
      r'[\(\[（【]\s*(?:feat\.?|ft\.?|featuring|with)\s+([^\)\]）】]+)[\)\]）】]',
      caseSensitive: false,
    );
    final coArtistsFromFeat = <String>[];
    for (final m in featBracketRegex.allMatches(text)) {
      final inner = m.group(1);
      if (inner != null) coArtistsFromFeat.add(inner);
    }
    text = text.replaceAll(featBracketRegex, ' ');

    // Also split trailing inline `feat. B` / `ft. B` / `featuring B` outside brackets.
    final inlineFeatMatch = RegExp(
      r'\s+(?:feat\.?|ft\.?|featuring)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (inlineFeatMatch != null) {
      final trailing = inlineFeatMatch.group(1);
      if (trailing != null) coArtistsFromFeat.add(trailing);
      text = text.substring(0, inlineFeatMatch.start);
    }

    final splitPattern = RegExp(
      r'(?:[,，、;；]+|\s+[/&]\s+|(?<=[^\x00-\x7F])[/&]|[/&](?=[^\x00-\x7F]))',
    );
    final mainTokens = text
        .split(splitPattern)
        .map(_cleanSingleArtist)
        .where((t) => t.isNotEmpty)
        .toList();

    for (final t in mainTokens) {
      addCandidate(t);
    }
    for (final coRaw in coArtistsFromFeat) {
      for (final t in coRaw.split(splitPattern)) {
        addCandidate(t);
      }
    }

    // Mega-ensembles (4+ artists, e.g., gala choruses) are ignored unless user opts into co-artists.
    if (!includeCoArtists && results.length >= 4) {
      return const [];
    }
    if (!includeCoArtists && results.isNotEmpty) {
      return [results.first];
    }
    return results;
  }

  static String _cleanSingleArtist(String raw) {
    var text = raw.replaceAll('\u3000', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return '';

    // Strip trailing parenthetical alias/English translation only when base name precedes it.
    final trailingParen = RegExp(r'^(.+?)\s*[\(\（]([^\)\）]+)[\)\）]$').firstMatch(text);
    if (trailingParen != null) {
      final base = trailingParen.group(1)!.trim();
      if (base.isNotEmpty) text = base;
    }
    return text.trim();
  }

  static String normalizeArtistKey(String artist) {
    var key = _cleanSingleArtist(artist).toLowerCase();
    if (key.isEmpty) return '';
    // Unify initialed stage names across platforms: "G.E.M. 邓紫棋" == "G.E.M.邓紫棋"
    key = key.replaceAll(RegExp(r'(?<=\.)\s+(?=[^\x00-\x7F])'), '');
    key = key.replaceAll('·', '.');
    key = key.replaceAll(RegExp(r'\s+'), ' ').trim();
    return key;
  }

  static List<Song> _deduplicateArtistSongs(List<Song> songs) {
    final bestByVersion = <String, Song>{};
    final order = <String>[];

    for (final song in songs) {
      final vKey = recordingVersionKey(song);
      final existing = bestByVersion[vKey];
      if (existing == null) {
        bestByVersion[vKey] = song;
        order.add(vKey);
      } else if (_isBetterQuality(song, existing)) {
        bestByVersion[vKey] = song;
      }
    }
    return [for (final k in order) bestByVersion[k]!];
  }

  static bool _isBetterQuality(Song candidate, Song current) {
    final rankDiff = candidate.qualityRank.compareTo(current.qualityRank);
    if (rankDiff != 0) return rankDiff > 0;
    final sizeDiff = candidate.fileSizeBytes.compareTo(current.fileSizeBytes);
    if (sizeDiff != 0) return sizeDiff > 0;
    return candidate.downloadTime != null &&
        current.downloadTime != null &&
        candidate.downloadTime!.isAfter(current.downloadTime!);
  }

  static String _pickBestDisplayName(Map<String, int> freq) {
    final entries = freq.entries.toList()
      ..sort((a, b) {
        final c = b.value.compareTo(a.value);
        return c != 0 ? c : a.key.length.compareTo(b.key.length);
      });
    return entries.first.key;
  }

  static List<CustomPlaylist> _matchExistingPlaylists({
    required String artistKey,
    required List<CustomPlaylist> playlists,
  }) {
    final scored = <({CustomPlaylist pl, int score})>[];
    for (final pl in playlists) {
      if (pl.artistKey != null && normalizeArtistKey(pl.artistKey!) == artistKey) {
        scored.add((pl: pl, score: 3));
        continue;
      }
      if (normalizeArtistKey(pl.name) == artistKey) {
        scored.add((pl: pl, score: 2));
        continue;
      }
      if (pl.songs.isNotEmpty) {
        var hits = 0;
        for (final s in pl.songs) {
          final keys = extractArtists(s.artist, includeCoArtists: true)
              .map(normalizeArtistKey)
              .toSet();
          if (keys.contains(artistKey)) hits++;
        }
        if ((pl.songs.length >= 2 && hits / pl.songs.length >= 0.7) ||
            (pl.songs.length == 1 &&
                hits == 1 &&
                artistKey.length >= 2 &&
                normalizeArtistKey(pl.name).contains(artistKey))) {
          scored.add((pl: pl, score: 1));
        }
      }
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.map((e) => e.pl).toList();
  }
}
