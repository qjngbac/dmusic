import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/song.dart';
import '../services/database_service.dart';
import '../services/fallback_cover_service.dart';
import '../services/listening_stats_service.dart';
import '../services/music_api.dart';
import '../services/player_service.dart';

class AnnualReportPage extends StatefulWidget {
  const AnnualReportPage({
    super.key,
    this.statsService,
    this.databaseService,
    this.initialYear,
  });

  final ListeningStatsService? statsService;
  final DatabaseService? databaseService;
  final int? initialYear;

  @override
  State<AnnualReportPage> createState() => _AnnualReportPageState();
}

class _AnnualReportPageState extends State<AnnualReportPage>
    with SingleTickerProviderStateMixin {
  static const int _pageCount = 8;

  late final PageController _pageController;
  late final AnimationController _vinylController;
  final GlobalKey _posterKey = GlobalKey();

  ListeningStatsService get _stats =>
      widget.statsService ?? ListeningStatsService.instance;
  DatabaseService get _db => widget.databaseService ?? DatabaseService();

  List<int> _years = const [];
  int _selectedYear = DateTime.now().year;
  AnnualReportData? _data;
  bool _loading = true;
  bool _failed = false;

  int _currentPage = 0;
  int _selectedMonth = 0; // 0..11
  int _selectedSeason = 0; // 0..3
  int _selectedArtistChip = 0;
  bool _artistChipsExpanded = false;
  bool _nightClockMode = false;
  int _posterThemeIndex = 0; // 0: 星夜紫, 1: 黑金, 2: 极光青

  AudioPlayer? _bgmPlayer;
  bool _bgmPlaying = false;
  bool _pausedMainPlayerForBgm = false;
  String? _playingRankKey;
  bool _sharingPoster = false;
  bool _creatingPlaylist = false;
  String? _createdPlaylistName;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _vinylController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 18),
    );
    unawaited(_loadInitial());
  }

  @override
  void dispose() {
    final bgm = _bgmPlayer;
    _bgmPlayer = null;
    if (bgm != null) {
      unawaited(bgm.stop().then((_) => bgm.dispose()).catchError((_) {}));
    }
    if (_pausedMainPlayerForBgm) {
      _pausedMainPlayerForBgm = false;
      unawaited(PlayerService().resume());
    }
    _vinylController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final years = await _stats.availableYears();
      final targetYear =
          widget.initialYear != null && years.contains(widget.initialYear)
          ? widget.initialYear!
          : (widget.initialYear ?? years.first);
      final report = await _stats.annualReport(targetYear);
      if (!mounted) return;
      _applyLoadedData(years, targetYear, report);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _switchYear(int year) async {
    if (year == _selectedYear && _data != null) return;
    setState(() {
      _loading = true;
      _failed = false;
      _createdPlaylistName = null;
    });
    try {
      final report = await _stats.annualReport(year);
      if (!mounted) return;
      _applyLoadedData(_years, year, report);
      if (_pageController.hasClients) {
        _pageController.jumpToPage(0);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _applyLoadedData(List<int> years, int year, AnnualReportData report) {
    final bestMonth = (report.peakMonth ?? DateTime.now().month) - 1;
    var bestSeason = 0;
    var bestSeasonMs = -1;
    for (final s in report.seasons) {
      if (s.listenedMs > bestSeasonMs) {
        bestSeasonMs = s.listenedMs;
        bestSeason = s.index;
      }
    }
    setState(() {
      _years = years.contains(year) ? years : [year, ...years];
      _selectedYear = year;
      _data = report;
      _currentPage = 0;
      _selectedMonth = bestMonth.clamp(0, 11);
      _selectedSeason = bestSeason.clamp(0, 3);
      _selectedArtistChip = 0;
      _nightClockMode = report.lateNightRatio >= 0.25;
      _loading = false;
      _failed = false;
    });
  }

  void _goToPage(int index) {
    if (!_pageController.hasClients) return;
    final target = index.clamp(0, _pageCount - 1);
    unawaited(
      _pageController.animateToPage(
        target,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  Song? _resolveSongByRank(ListeningRank rank) {
    final key = rank.songKey;
    final pools = <List<Song>>[
      _db.downloads,
      _db.history,
      _db.favorites,
      for (final p in _db.playlists) p.songs,
    ];
    if (key != null && key.isNotEmpty) {
      for (final pool in pools) {
        for (final song in pool) {
          if (song.key == key) return song;
        }
      }
    }
    final targetTitle = rank.label.trim().toLowerCase();
    final targetArtist = rank.detail.trim().toLowerCase();
    for (final pool in pools) {
      for (final song in pool) {
        if (song.name.trim().toLowerCase() == targetTitle &&
            (targetArtist.isEmpty ||
                song.artist.trim().toLowerCase() == targetArtist)) {
          return song;
        }
      }
    }
    return null;
  }

  Future<void> _stopBgmAndRestoreMain() async {
    final bgm = _bgmPlayer;
    if (bgm != null) {
      try {
        await bgm.stop();
      } catch (_) {}
    }
    if (_pausedMainPlayerForBgm) {
      _pausedMainPlayerForBgm = false;
      unawaited(PlayerService().resume());
    }
  }

  Future<Source?> _resolveBgmSource(Song song) async {
    final localPath = song.localFilePath;
    if (localPath != null &&
        localPath.isNotEmpty &&
        File(localPath).existsSync()) {
      return DeviceFileSource(localPath);
    }
    String? url = (!song.isAudioUrlExpired &&
            song.audioUrl != null &&
            song.audioUrl!.isNotEmpty)
        ? song.audioUrl
        : null;
    url ??= await MusicApi.resolveAudioUrl(
      song,
      preferLossless: false,
      targetQuality: 'auto',
      forPlayback: true,
    );
    if (url == null || url.isEmpty) return null;
    return UrlSource(url);
  }

  Future<void> _togglePlayRank(ListeningRank? rank) async {
    if (rank == null) return;
    final rankId = rank.songKey ?? '${rank.label}::${rank.detail}';
    if (_bgmPlaying && _playingRankKey == rankId) {
      await _stopBgmAndRestoreMain();
      if (!mounted) return;
      _vinylController.stop();
      setState(() {
        _bgmPlaying = false;
      });
      return;
    }
    final song = _resolveSongByRank(rank);
    if (song == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('未在本地曲库或历史记录中找到《${rank.label}》，暂无法直接试听'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    try {
      final source = await _resolveBgmSource(song);
      if (!mounted) return;
      if (source == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('暂未获取到《${song.name}》的可播放音源'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      final mainPlayer = PlayerService();
      if (mainPlayer.isPlaying) {
        await mainPlayer.pause();
        _pausedMainPlayerForBgm = true;
      }
      final bgm = _bgmPlayer ??= AudioPlayer();
      await bgm.stop();
      await bgm.setReleaseMode(ReleaseMode.loop);
      await bgm.play(source);
      if (!mounted) {
        await _stopBgmAndRestoreMain();
        return;
      }
      _vinylController.repeat();
      setState(() {
        _bgmPlaying = true;
        _playingRankKey = rankId;
      });
    } catch (_) {
      if (!_bgmPlaying && _pausedMainPlayerForBgm) {
        _pausedMainPlayerForBgm = false;
        unawaited(PlayerService().resume());
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('试听启动失败，请稍后重试'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _createAnnualPlaylist(AnnualReportData data) async {
    if (_creatingPlaylist) return;
    setState(() => _creatingPlaylist = true);
    try {
      final matched = <Song>[];
      final seenKeys = <String>{};
      for (final rank in data.topSongs) {
        final song = _resolveSongByRank(rank);
        if (song != null && seenKeys.add(song.key)) {
          matched.add(song);
        }
      }
      if (matched.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('本地曲库和历史中暂未匹配到当年 Top 歌曲，请先下载或播放后再试'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      final name = '${data.year} 年度听歌歌单';
      final existing = _db.playlists.where((p) => p.name == name).firstOrNull;
      final playlist = existing ?? await _db.createPlaylist(name);
      final added = await _db.batchAddSongsToPlaylist(playlist.id, matched);
      if (!mounted) return;
      setState(() => _createdPlaylistName = playlist.name);
      final msg = existing != null
          ? '已更新歌单《${playlist.name}》，新增 $added 首年度歌曲'
          : '已生成歌单《${playlist.name}》，共收录 $added 首年度金曲';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
      );
    } finally {
      if (mounted) setState(() => _creatingPlaylist = false);
    }
  }

  Future<void> _shareAnnualPoster(AnnualReportData data) async {
    if (_sharingPoster) return;
    setState(() => _sharingPoster = true);
    try {
      final boundary =
          _posterKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) {
        await SharePlus.instance.share(
          ShareParams(text: _buildShareText(data)),
        );
        return;
      }
      final image = await boundary.toImage(pixelRatio: 3.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return;
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/dmusic_annual_${data.year}_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: _buildShareText(data),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('生成海报失败，请稍后重试'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _sharingPoster = false);
    }
  }

  String _buildShareText(AnnualReportData data) {
    final topSong = data.topSongs.firstOrNull;
    final topArtist = data.topArtists.firstOrNull;
    final buf = StringBuffer()
      ..writeln('🎧 我的 ${data.year} DMusic 年度听歌报告')
      ..writeln('年度听歌人格：${data.persona.title}')
      ..writeln(
        '全年累计聆听 ${_formatDurationCompact(data.listenedMs)} · ${data.plays} 次播放 · ${data.activeDays} 天相伴',
      );
    if (topSong != null) {
      buf.writeln('年度之歌：《${topSong.label}》- ${topSong.detail}');
    }
    if (topArtist != null) {
      buf.writeln('年度歌手：${topArtist.label}');
    }
    buf.write('「${data.persona.quote}」');
    return buf.toString();
  }

  List<Color> _paletteForCurrentPage() {
    if (_currentPage == 5) {
      return _seasonPalettes[_selectedSeason.clamp(0, 3)];
    }
    return _pagePalettes[_currentPage.clamp(0, _pagePalettes.length - 1)];
  }

  Color _accentForCurrentPage() {
    if (_currentPage == 5) {
      return _seasonAccents[_selectedSeason.clamp(0, 3)];
    }
    return _pageAccents[_currentPage.clamp(0, _pageAccents.length - 1)];
  }

  @override
  Widget build(BuildContext context) {
    final palette = _paletteForCurrentPage();
    final accent = _accentForCurrentPage();
    final data = _data;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: palette.first,
        body: AnimatedContainer(
          duration: const Duration(milliseconds: 520),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: palette,
            ),
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _AmbientBackdropPainter(
                      pageIndex: _currentPage,
                      accent: accent,
                      seasonIndex: _selectedSeason,
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: Column(
                  children: [
                    _buildTopChrome(data, accent),
                    Expanded(
                      child: _loading
                          ? const Center(
                              child: CircularProgressIndicator(
                                color: Colors.white70,
                              ),
                            )
                          : _failed || data == null
                          ? _buildErrorState()
                          : !data.hasActivity
                          ? _buildEmptyState(data)
                          : PageView(
                              controller: _pageController,
                              scrollDirection: Axis.vertical,
                              onPageChanged: (idx) {
                                setState(() => _currentPage = idx);
                              },
                              children: [
                                _buildCoverSlide(data, accent),
                                _buildTimeAndMonthsSlide(data),
                                _buildTopSongSlide(data),
                                _buildTopArtistsSlide(data),
                                _buildClockAndNightSlide(data),
                                _buildSeasonsSlide(data),
                                _buildAudiophileSlide(data),
                                _buildPersonaAndShareSlide(data),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopChrome(AnnualReportData? data, Color accent) {
    final hasPages = data != null && data.hasActivity;
    final topSong = data?.topSongs.firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 6),
      child: Column(
        children: [
          if (hasPages)
            Row(
              children: List.generate(_pageCount, (idx) {
                final active = idx <= _currentPage;
                final isCurrent = idx == _currentPage;
                return Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _goToPage(idx),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2.5,
                        vertical: 4,
                      ),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 280),
                        height: isCurrent ? 4 : 3,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(99),
                          color: isCurrent
                              ? accent
                              : active
                              ? Colors.white.withValues(alpha: 0.72)
                              : Colors.white.withValues(alpha: 0.18),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              _buildYearPill(accent),
              const SizedBox(width: 8),
              if (hasPages)
                Expanded(
                  child: Text(
                    '${_currentPage + 1}/$_pageCount · ${_chapterNames[_currentPage]}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.68),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                )
              else
                const Spacer(),
              if (topSong != null)
                Tooltip(
                  message: _bgmPlaying ? '暂停年度主题曲' : '播放年度主题曲',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => _togglePlayRank(topSong),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: _bgmPlaying
                            ? accent.withValues(alpha: 0.25)
                            : Colors.white.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: _bgmPlaying
                              ? accent.withValues(alpha: 0.65)
                              : Colors.white.withValues(alpha: 0.16),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _bgmPlaying
                                ? Icons.graphic_eq_rounded
                                : Icons.music_note_rounded,
                            size: 15,
                            color: _bgmPlaying ? accent : Colors.white70,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _bgmPlaying ? 'BGM 开' : 'BGM',
                            style: TextStyle(
                              color: _bgmPlaying
                                  ? Colors.white
                                  : Colors.white70,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: '关闭年度报告',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white70),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildYearPill(Color accent) {
    final canSwitch = _years.length > 1;
    return PopupMenuButton<int>(
      enabled: canSwitch,
      color: const Color(0xFF1A1D2E),
      onSelected: _switchYear,
      itemBuilder: (_) => [
        for (final y in _years)
          PopupMenuItem<int>(
            value: y,
            child: Row(
              children: [
                Text(
                  '$y 年',
                  style: TextStyle(
                    color: y == _selectedYear ? accent : Colors.white,
                    fontWeight: y == _selectedYear
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                ),
                if (y == _selectedYear) ...[
                  const Spacer(),
                  Icon(Icons.check_rounded, size: 16, color: accent),
                ],
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.11),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$_selectedYear 年度报告',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (canSwitch) ...[
              const SizedBox(width: 2),
              const Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: Colors.white70,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              color: Colors.white54,
              size: 46,
            ),
            const SizedBox(height: 12),
            const Text(
              '读取年度听歌数据失败',
              style: TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _loadInitial,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(AnnualReportData data) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 112,
              height: 112,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.08),
                border: Border.all(color: Colors.white24),
              ),
              child: const Icon(
                Icons.album_rounded,
                size: 56,
                color: Color(0xFFA78BFA),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              '${data.year} 年还没有听歌足迹',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '多听几首歌，DMusic 会自动为你沉淀专属的年度音乐故事与人格海报。',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.68),
                fontSize: 14,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white30),
              ),
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: const Text('返回曲库听歌'),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // PAGE 0: 序幕封面 · 星云流光与黑胶启程
  // ===========================================================================
  Widget _buildCoverSlide(AnnualReportData data, Color accent) {
    final firstSong = data.firstSongOfYear;
    final topCover = data.topSongs.firstOrNull?.coverUrl ?? '';
    return _SlideContainer(
      onOverscrollNext: () => _goToPage(1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          _ChapterBadge(label: 'CHAPTER 01 · 声旅序幕', accent: accent),
          const SizedBox(height: 14),
          Stack(
            children: [
              Positioned(
                right: -6,
                top: -12,
                child: Text(
                  '${data.year}',
                  style: TextStyle(
                    fontSize: 84,
                    fontWeight: FontWeight.w900,
                    color: Colors.white.withValues(alpha: 0.06),
                    letterSpacing: -2,
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '你的 ${data.year}\n声音编年史',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 34,
                      fontWeight: FontWeight.w900,
                      height: 1.18,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    data.firstActiveDate != null
                        ? '从 ${_formatMonthDay(data.firstActiveDate!)} 开始，旋律陪你走过了 ${data.activeDays} 个日子。'
                        : '这一年的每一次按下播放键，都被认真收藏在这里。',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.74),
                      fontSize: 14.5,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 24),
          Center(
            child: GestureDetector(
              onTap: () => _togglePlayRank(data.topSongs.firstOrNull),
              child: _VinylDiscWidget(
                controller: _vinylController,
                coverUrl: topCover,
                size: 196,
                accent: accent,
                playing: _bgmPlaying,
                fallbackSeed: data.topSongs.firstOrNull?.label ?? '${data.year}',
              ),
            ),
          ),
          const SizedBox(height: 24),
          if (firstSong != null)
            _GlassPanel(
              borderColor: accent.withValues(alpha: 0.35),
              child: Row(
                children: [
                  _CoverThumb(
                    coverUrl: firstSong.coverUrl,
                    seed: firstSong.label,
                    size: 48,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${firstSong.note} · 开年第一曲',
                          style: TextStyle(
                            color: accent,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          firstSong.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          firstSong.detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '试听开年第一曲',
                    onPressed: () => _togglePlayRank(firstSong),
                    icon: Icon(
                      Icons.play_circle_fill_rounded,
                      color: accent,
                      size: 30,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 22),
          Center(
            child: InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: () => _goToPage(1),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Column(
                  children: [
                    Text(
                      '上滑开启年度音乐旅程',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Icon(
                      Icons.keyboard_double_arrow_up_rounded,
                      color: accent,
                      size: 22,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // PAGE 1: 年度时光刻度 · 滚动数字 + 12 个月交互柱图
  // ===========================================================================
  Widget _buildTimeAndMonthsSlide(AnnualReportData data) {
    const accent = Color(0xFFF59E0B);
    final totalHours = data.listenedMs / 3600000.0;
    final maxMonthMs = data.monthlyMs.fold<int>(0, math.max);
    final selectedMs = data.monthlyMs[_selectedMonth];
    final selectedPlays = data.monthlyPlays[_selectedMonth];

    return _SlideContainer(
      onOverscrollPrev: () => _goToPage(0),
      onOverscrollNext: () => _goToPage(2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _ChapterBadge(label: 'CHAPTER 02 · 时光刻度', accent: accent),
          const SizedBox(height: 12),
          const Text(
            '这一年，你与音乐\n共度了这些时光',
            style: TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w800,
              height: 1.22,
            ),
          ),
          const SizedBox(height: 18),
          _GlassPanel(
            borderColor: accent.withValues(alpha: 0.35),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '全年累计聆听',
                        style: TextStyle(color: Colors.white60, fontSize: 12),
                      ),
                      const SizedBox(height: 4),
                      TweenAnimationBuilder<double>(
                        key: ValueKey('hours_${data.year}_${data.listenedMs}'),
                        tween: Tween(begin: 0, end: totalHours),
                        duration: const Duration(milliseconds: 900),
                        curve: Curves.easeOutCubic,
                        builder: (_, value, _) {
                          final display = totalHours >= 1
                              ? '${value.toStringAsFixed(1)} 小时'
                              : '${(value * 60).round()} 分钟';
                          return Text(
                            display,
                            style: const TextStyle(
                              color: Color(0xFFFDE68A),
                              fontSize: 30,
                              fontWeight: FontWeight.w900,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                Container(width: 1, height: 42, color: Colors.white12),
                const SizedBox(width: 16),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    TweenAnimationBuilder<double>(
                      key: ValueKey('plays_${data.year}_${data.plays}'),
                      tween: Tween(begin: 0, end: data.plays.toDouble()),
                      duration: const Duration(milliseconds: 850),
                      curve: Curves.easeOutCubic,
                      builder: (_, v, _) => Text(
                        '${v.round()} 次',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Text(
                      '${data.songCount} 首歌 · ${data.artistCount} 位歌手',
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _GlassPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '12 个月听歌节奏',
                      maxLines: 1,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${_selectedMonth + 1}月 · ${_formatDurationCompact(selectedMs)} · $selectedPlays次',
                              maxLines: 1,
                              style: const TextStyle(
                                color: Color(0xFFFDE68A),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 132,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: List.generate(12, (idx) {
                      final ms = data.monthlyMs[idx];
                      final ratio = maxMonthMs > 0 ? ms / maxMonthMs : 0.0;
                      final selected = idx == _selectedMonth;
                      final isPeak = data.peakMonth == idx + 1;
                      return Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _selectedMonth = idx),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              if (isPeak)
                                const Icon(
                                  Icons.star_rounded,
                                  size: 11,
                                  color: Color(0xFFFBBF24),
                                )
                              else
                                const SizedBox(height: 11),
                              const SizedBox(height: 3),
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 260),
                                width: selected ? 14 : 10,
                                height: math.max(8, 86 * ratio),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6),
                                  gradient: LinearGradient(
                                    begin: Alignment.bottomCenter,
                                    end: Alignment.topCenter,
                                    colors: selected
                                        ? const [
                                            Color(0xFFF59E0B),
                                            Color(0xFFFDE68A),
                                          ]
                                        : ms > 0
                                        ? [
                                            accent.withValues(alpha: 0.35),
                                            accent.withValues(alpha: 0.72),
                                          ]
                                        : [Colors.white10, Colors.white12],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '${idx + 1}',
                                style: TextStyle(
                                  color: selected
                                      ? const Color(0xFFFDE68A)
                                      : Colors.white54,
                                  fontSize: 10.5,
                                  fontWeight: selected
                                      ? FontWeight.w800
                                      : FontWeight.normal,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  '点击任意月份柱子可查看当月详情',
                  style: TextStyle(color: Colors.white38, fontSize: 11),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _MiniMetricTile(
                  icon: Icons.calendar_today_rounded,
                  accent: accent,
                  label: '相伴天数',
                  value: '${data.activeDays} 天',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _MiniMetricTile(
                  icon: Icons.local_fire_department_rounded,
                  accent: const Color(0xFFFB7185),
                  label: '最长连续',
                  value: '${data.longestStreakDays} 天',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _MiniMetricTile(
                  icon: Icons.bolt_rounded,
                  accent: const Color(0xFF38BDF8),
                  label: '单日巅峰',
                  value: data.peakDay != null
                      ? _formatDurationCompact(data.peakDay!.listenedMs)
                      : '—',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // PAGE 2: 年度之歌 · 丝绒舞台 + 旋转唱片 + Top 5 歌单
  // ===========================================================================
  Widget _buildTopSongSlide(AnnualReportData data) {
    const accent = Color(0xFFFB7185);
    final top = data.topSongs.firstOrNull;
    final runnersUp = data.topSongs.skip(1).take(4).toList();

    return _SlideContainer(
      onOverscrollPrev: () => _goToPage(1),
      onOverscrollNext: () => _goToPage(3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _ChapterBadge(label: 'CHAPTER 03 · 年度之歌', accent: accent),
          const SizedBox(height: 12),
          const Text(
            '这一年，最懂你的\n那首单曲是它',
            style: TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w800,
              height: 1.22,
            ),
          ),
          const SizedBox(height: 16),
          if (top != null)
            _GlassPanel(
              borderColor: accent.withValues(alpha: 0.42),
              child: Column(
                children: [
                  Row(
                    children: [
                      GestureDetector(
                        onTap: () => _togglePlayRank(top),
                        child: _VinylDiscWidget(
                          controller: _vinylController,
                          coverUrl: top.coverUrl,
                          size: 96,
                          accent: accent,
                          playing:
                              _bgmPlaying &&
                              _playingRankKey ==
                                  (top.songKey ?? '${top.label}::${top.detail}'),
                          fallbackSeed: top.label,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.22),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text(
                                'NO.1 年度单曲',
                                style: TextStyle(
                                  color: Color(0xFFFDA4AF),
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              top.label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 19,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              top.detail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 13.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _InlineStatBadge(
                          label: '累计播放',
                          value: '${top.plays} 次',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _InlineStatBadge(
                          label: '沉浸时长',
                          value: _formatDurationCompact(top.listenedMs),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _InlineStatBadge(
                          label: '单曲循环',
                          value: '${data.singleRepeats} 次',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (data.rediscoveredSong != null) ...[
            const SizedBox(height: 12),
            _GlassPanel(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const Icon(
                    Icons.history_edu_rounded,
                    color: Color(0xFFFDA4AF),
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '念念不忘：《${data.rediscoveredSong!.label}》（${data.rediscoveredSong!.note}）',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (runnersUp.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Text(
              '年度热播 TOP 2 – 5（点击可试听）',
              style: TextStyle(
                color: Colors.white60,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < runnersUp.length; i++) ...[
              _buildRunnerUpSongTile(i + 2, runnersUp[i], accent),
              const SizedBox(height: 8),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildRunnerUpSongTile(int rankNum, ListeningRank song, Color accent) {
    final isPlaying =
        _bgmPlaying &&
        _playingRankKey == (song.songKey ?? '${song.label}::${song.detail}');
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => _togglePlayRank(song),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: isPlaying
              ? accent.withValues(alpha: 0.18)
              : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isPlaying
                ? accent.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: Text(
                '$rankNum',
                style: TextStyle(
                  color: rankNum <= 3 ? accent : Colors.white54,
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            _CoverThumb(coverUrl: song.coverUrl, seed: song.label, size: 36),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    song.detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              '${song.plays}次',
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              isPlaying ? Icons.pause_circle_rounded : Icons.play_arrow_rounded,
              color: isPlaying ? accent : Colors.white54,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // PAGE 3: 年度歌手殿堂 · 3D 阶梯领奖台 + 歌手星图
  // ===========================================================================
  Widget _buildTopArtistsSlide(AnnualReportData data) {
    const accent = Color(0xFF34D399);
    final top3 = data.topArtists.take(3).toList();
    final others = data.topArtists.skip(3).take(7).toList();
    final selectedOther = others.isNotEmpty
        ? others[_selectedArtistChip.clamp(0, others.length - 1)]
        : null;

    return _SlideContainer(
      onOverscrollPrev: () => _goToPage(2),
      onOverscrollNext: () => _goToPage(4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _ChapterBadge(label: 'CHAPTER 04 · 歌手殿堂', accent: accent),
          const SizedBox(height: 12),
          Text(
            '今年你一共邂逅了\n${data.artistCount} 位音乐人',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w800,
              height: 1.22,
            ),
          ),
          const SizedBox(height: 14),
          if (top3.isNotEmpty)
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: top3.length >= 2
                      ? _buildPodiumColumn(
                          rank: 2,
                          artist: top3[1],
                          cover: data.artistTopCovers[top3[1].label] ?? '',
                          height: 108,
                          color: const Color(0xFF94A3B8),
                        )
                      : const SizedBox.shrink(),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildPodiumColumn(
                    rank: 1,
                    artist: top3[0],
                    cover: data.artistTopCovers[top3[0].label] ?? '',
                    height: 138,
                    color: const Color(0xFFFBBF24),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: top3.length >= 3
                      ? _buildPodiumColumn(
                          rank: 3,
                          artist: top3[2],
                          cover: data.artistTopCovers[top3[2].label] ?? '',
                          height: 90,
                          color: const Color(0xFFD97706),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          const SizedBox(height: 14),
          if (others.isNotEmpty) ...[
            Row(
              children: [
                const Text(
                  '你的歌手星图',
                  style: TextStyle(
                    color: Colors.white60,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                if (others.length > 3)
                  GestureDetector(
                    onTap: () => setState(
                      () => _artistChipsExpanded = !_artistChipsExpanded,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        _artistChipsExpanded ? '收起 ▴' : '展开全部 ▾',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (_artistChipsExpanded)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: List.generate(others.length, (idx) {
                  final item = others[idx];
                  final active = idx == _selectedArtistChip;
                  return ChoiceChip(
                    label: Text('NO.${idx + 4} ${item.label}'),
                    visualDensity: VisualDensity.compact,
                    selected: active,
                    selectedColor: accent.withValues(alpha: 0.28),
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    side: BorderSide(
                      color: active
                          ? accent
                          : Colors.white.withValues(alpha: 0.14),
                    ),
                    labelStyle: TextStyle(
                      color: active ? const Color(0xFFA7F3D0) : Colors.white70,
                      fontSize: 12,
                      fontWeight: active ? FontWeight.w700 : FontWeight.normal,
                    ),
                    onSelected: (_) =>
                        setState(() => _selectedArtistChip = idx),
                  );
                }),
              )
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: List.generate(others.length, (idx) {
                    final item = others[idx];
                    final active = idx == _selectedArtistChip;
                    return Padding(
                      padding: EdgeInsets.only(
                        right: idx == others.length - 1 ? 0 : 8,
                      ),
                      child: ChoiceChip(
                        label: Text('NO.${idx + 4} ${item.label}'),
                        visualDensity: VisualDensity.compact,
                        selected: active,
                        selectedColor: accent.withValues(alpha: 0.28),
                        backgroundColor: Colors.white.withValues(alpha: 0.08),
                        side: BorderSide(
                          color: active
                              ? accent
                              : Colors.white.withValues(alpha: 0.14),
                        ),
                        labelStyle: TextStyle(
                          color: active
                              ? const Color(0xFFA7F3D0)
                              : Colors.white70,
                          fontSize: 12,
                          fontWeight:
                              active ? FontWeight.w700 : FontWeight.normal,
                        ),
                        onSelected: (_) =>
                            setState(() => _selectedArtistChip = idx),
                      ),
                    );
                  }),
                ),
              ),
            if (selectedOther != null) ...[
              const SizedBox(height: 10),
              _GlassPanel(
                borderColor: accent.withValues(alpha: 0.35),
                child: Row(
                  children: [
                    _CoverThumb(
                      coverUrl: data.artistTopCovers[selectedOther.label] ?? '',
                      seed: selectedOther.label,
                      size: 44,
                      circular: true,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'NO.${_selectedArtistChip + 4} · ${selectedOther.label}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '累计陪伴 ${_formatDurationCompact(selectedOther.listenedMs)} · 播放 ${selectedOther.plays} 次',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ] else if (top3.isNotEmpty) ...[
            _GlassPanel(
              child: Text(
                '这一年里，${top3.first.label} 占据了你耳畔最稳固的位置，共陪伴了 ${_formatDurationCompact(top3.first.listenedMs)}。',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 14,
                  height: 1.5,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPodiumColumn({
    required int rank,
    required ListeningRank artist,
    required String cover,
    required double height,
    required Color color,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (rank == 1)
          const Icon(
            Icons.workspace_premium_rounded,
            color: Color(0xFFFBBF24),
            size: 26,
          )
        else
          const SizedBox(height: 20),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: color, width: 2),
          ),
          child: _CoverThumb(
            coverUrl: cover,
            seed: artist.label,
            size: rank == 1 ? 62 : 48,
            circular: true,
          ),
        ),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            artist.label,
            maxLines: 1,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Container(
          height: height,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                color.withValues(alpha: 0.34),
                color.withValues(alpha: 0.08),
              ],
            ),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'TOP $rank',
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Column(
                children: [
                  Text(
                    _formatDurationCompact(artist.listenedMs),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    '${artist.plays}次',
                    style: const TextStyle(color: Colors.white60, fontSize: 11),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // PAGE 4: 24 小时声波时钟 · 极坐标雷达 + 深夜电台模式切换
  // ===========================================================================
  Widget _buildClockAndNightSlide(AnnualReportData data) {
    const accent = Color(0xFF60A5FA);
    final peakHour = data.peakHour;
    final peakLabel = peakHour != null
        ? '${peakHour.toString().padLeft(2, '0')}:00 – ${((peakHour + 1) % 24).toString().padLeft(2, '0')}:00'
        : '尚无时段记录';

    return _SlideContainer(
      onOverscrollPrev: () => _goToPage(3),
      onOverscrollNext: () => _goToPage(5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _ChapterBadge(label: 'CHAPTER 05 · 昼夜声波', accent: accent),
          const SizedBox(height: 12),
          Text(
            _nightClockMode ? '零点之后的\n秘密电台频率' : '你的 24 小时\n听歌生物钟',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w800,
              height: 1.22,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _SegmentPill(
                label: '全天雷达',
                active: !_nightClockMode,
                accent: accent,
                onTap: () => setState(() => _nightClockMode = false),
              ),
              const SizedBox(width: 8),
              _SegmentPill(
                label: '深夜模式 (0-5点)',
                active: _nightClockMode,
                accent: const Color(0xFFA78BFA),
                onTap: () => setState(() => _nightClockMode = true),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Center(
            child: SizedBox(
              width: 224,
              height: 224,
              child: CustomPaint(
                painter: _PolarClockPainter(
                  hourlyMs: data.hourlyMs,
                  peakHour: peakHour,
                  nightFocus: _nightClockMode,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _nightClockMode ? '深夜累计' : '巅峰时段',
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _nightClockMode
                            ? _formatDurationCompact(data.lateNightMs)
                            : (peakHour != null
                                  ? '${peakHour.toString().padLeft(2, '0')}:00'
                                  : '--:--'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        _nightClockMode
                            ? '占比 ${(data.lateNightRatio * 100).round()}%'
                            : (peakHour != null
                                  ? _formatDurationCompact(
                                      data.hourlyMs[peakHour],
                                    )
                                  : '暂无'),
                        style: TextStyle(
                          color: _nightClockMode
                              ? const Color(0xFFC4B5FD)
                              : const Color(0xFF93C5FD),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (!_nightClockMode)
            _GlassPanel(
              borderColor: accent.withValues(alpha: 0.35),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '你最常在 $peakLabel 戴上耳机',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    data.latestNightHour != null
                        ? '最晚的一次深夜听歌停留在凌晨 ${data.latestNightHour!.toString().padLeft(2, '0')} 点档，深夜累计听歌 ${data.lateNightPlays} 次。'
                        : '你的作息相当规律，绝大多数音乐时光都留在清醒而明亮的时段。',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            )
          else
            _GlassPanel(
              borderColor: const Color(0xFFA78BFA).withValues(alpha: 0.42),
              child: data.lateNightTopSong != null
                  ? Row(
                      children: [
                        _CoverThumb(
                          coverUrl: data.lateNightTopSong!.coverUrl,
                          seed: data.lateNightTopSong!.label,
                          size: 50,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '深夜最常陪你的歌',
                                style: TextStyle(
                                  color: Color(0xFFC4B5FD),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                data.lateNightTopSong!.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                '${data.lateNightTopSong!.detail} · 深夜播放 ${data.lateNightTopSong!.plays} 次',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () =>
                              _togglePlayRank(data.lateNightTopSong),
                          icon: const Icon(
                            Icons.play_circle_fill_rounded,
                            color: Color(0xFFC4B5FD),
                            size: 30,
                          ),
                        ),
                      ],
                    )
                  : const Text(
                      '今年你在 00:00 – 05:00 还没有熬夜听歌记录，好睡眠就是最好的耳机保养！',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 13.5,
                        height: 1.5,
                      ),
                    ),
            ),
        ],
      ),
    );
  }

  // ===========================================================================
  // PAGE 5: 四季声音明信片 · 随季节变色的交互明信片
  // ===========================================================================
  Widget _buildSeasonsSlide(AnnualReportData data) {
    final season = data.seasons[_selectedSeason.clamp(0, 3)];
    final accent = _seasonAccents[_selectedSeason.clamp(0, 3)];
    const icons = [
      Icons.local_florist_rounded,
      Icons.wb_sunny_rounded,
      Icons.eco_rounded,
      Icons.ac_unit_rounded,
    ];

    return _SlideContainer(
      onOverscrollPrev: () => _goToPage(4),
      onOverscrollNext: () => _goToPage(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ChapterBadge(label: 'CHAPTER 06 · 四季声景', accent: accent),
          const SizedBox(height: 12),
          const Text(
            '四季更迭，每一季\n都有专属主题曲',
            style: TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w800,
              height: 1.22,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: List.generate(4, (idx) {
              final s = data.seasons[idx];
              final selected = idx == _selectedSeason;
              final sAccent = _seasonAccents[idx];
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: idx < 3 ? 8 : 0),
                  child: GestureDetector(
                    onTap: () => setState(() => _selectedSeason = idx),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 280),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      decoration: BoxDecoration(
                        color: selected
                            ? sAccent.withValues(alpha: 0.26)
                            : Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selected
                              ? sAccent
                              : Colors.white.withValues(alpha: 0.14),
                          width: selected ? 1.5 : 1,
                        ),
                      ),
                      child: Column(
                        children: [
                          Icon(
                            icons[idx],
                            size: 18,
                            color: selected ? sAccent : Colors.white60,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            s.name,
                            style: TextStyle(
                              color: selected ? Colors.white : Colors.white70,
                              fontSize: 13.5,
                              fontWeight: selected
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 18),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 320),
            child: _GlassPanel(
              key: ValueKey('season_${season.index}'),
              borderColor: accent.withValues(alpha: 0.45),
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${season.name}季 · ${season.monthsLabel}',
                          style: TextStyle(
                            color: accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        season.hasActivity
                            ? '${_formatDurationCompact(season.listenedMs)} · ${season.plays}次'
                            : '静谧留白',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    season.subtitle,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (season.topSong != null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.24),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          _CoverThumb(
                            coverUrl: season.topSong!.coverUrl,
                            seed: season.topSong!.label,
                            size: 54,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${season.name}季代表曲',
                                  style: TextStyle(
                                    color: accent,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  season.topSong!.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  '${season.topSong!.detail} · ${season.topSong!.plays}次播放',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => _togglePlayRank(season.topSong),
                            icon: Icon(
                              Icons.play_circle_fill_rounded,
                              color: accent,
                              size: 32,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    const Text(
                      '这个季节暂时没有留下听歌足迹，留待下一次旋律填满。',
                      style: TextStyle(color: Colors.white60, fontSize: 13.5),
                    ),
                  if (season.topArtist != null) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(Icons.person_rounded, size: 16, color: accent),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${season.name}季最爱歌手：${season.topArtist!.label}（${_formatDurationCompact(season.topArtist!.listenedMs)}）',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // PAGE 6: 发烧友听音档案 · 双环声学仪表盘 + 音质/来源构成
  // ===========================================================================
  Widget _buildAudiophileSlide(AnnualReportData data) {
    const gold = Color(0xFFEAB308);
    const cyan = Color(0xFF22D3EE);
    final topQualities = data.qualities.take(4).toList();
    final topSources = data.sources.take(3).toList();

    return _SlideContainer(
      onOverscrollPrev: () => _goToPage(5),
      onOverscrollNext: () => _goToPage(7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _ChapterBadge(label: 'CHAPTER 07 · 发烧档案', accent: gold),
          const SizedBox(height: 12),
          const Text(
            '你的挑剔耳朵与\nHi-Fi 听音习惯',
            style: TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w800,
              height: 1.22,
            ),
          ),
          const SizedBox(height: 16),
          _GlassPanel(
            borderColor: gold.withValues(alpha: 0.32),
            child: Row(
              children: [
                SizedBox(
                  width: 118,
                  height: 118,
                  child: CustomPaint(
                    painter: _AudiophileGaugePainter(
                      outerRatio: data.losslessRatio,
                      innerRatio: data.offlineRatio,
                      outerColor: gold,
                      innerColor: cyan,
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${(data.losslessRatio * 100).round()}%',
                            style: const TextStyle(
                              color: Color(0xFFFEF08A),
                              fontSize: 21,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const Text(
                            '无损占比',
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _GaugeLegendRow(
                        color: gold,
                        label: '无损 / Hi-Res',
                        value:
                            '${(data.losslessRatio * 100).round()}% · ${_formatDurationCompact(data.losslessMs)}',
                      ),
                      const SizedBox(height: 10),
                      _GaugeLegendRow(
                        color: cyan,
                        label: '本地 / 完整缓存',
                        value:
                            '${(data.offlineRatio * 100).round()}% · ${_formatDurationCompact(data.offlineMs)}',
                      ),
                      const SizedBox(height: 10),
                      _GaugeLegendRow(
                        color: const Color(0xFFA78BFA),
                        label: '单次最长沉浸',
                        value: data.longestSessionMs > 0
                            ? _formatDurationCompact(data.longestSessionMs)
                            : '—',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (topQualities.isNotEmpty)
            _GlassPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '音质构成分布',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (final q in topQualities) ...[
                    _ProgressBarRow(
                      label: q.label,
                      valueText:
                          '${data.listenedMs > 0 ? (q.listenedMs * 100 / data.listenedMs).round() : 0}%',
                      ratio: data.listenedMs > 0
                          ? q.listenedMs / data.listenedMs
                          : 0,
                      color:
                          q.label.toLowerCase().contains('flac') ||
                              q.label.contains('无损')
                          ? gold
                          : cyan,
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
          if (topSources.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                for (var i = 0; i < topSources.length; i++) ...[
                  Expanded(
                    child: _MiniMetricTile(
                      icon: i == 0
                          ? Icons.download_done_rounded
                          : i == 1
                          ? Icons.sd_storage_rounded
                          : Icons.cloud_queue_rounded,
                      accent: i == 0 ? gold : cyan,
                      label: topSources[i].label,
                      value:
                          '${data.listenedMs > 0 ? (topSources[i].listenedMs * 100 / data.listenedMs).round() : 0}%',
                    ),
                  ),
                  if (i < topSources.length - 1) const SizedBox(width: 8),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ===========================================================================
  // PAGE 7: 年度听歌人格 + 三皮肤纪念票根海报 + 一键生成年度歌单
  // ===========================================================================
  Widget _buildPersonaAndShareSlide(AnnualReportData data) {
    final skin =
        _posterSkins[_posterThemeIndex.clamp(0, _posterSkins.length - 1)];
    final topSong = data.topSongs.firstOrNull;
    final topArtist = data.topArtists.firstOrNull;

    return _SlideContainer(
      onOverscrollPrev: () => _goToPage(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ChapterBadge(label: 'FINALE · 年度人格票根', accent: skin.accent),
              const Spacer(),
              for (var i = 0; i < _posterSkins.length; i++)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: GestureDetector(
                    onTap: () => setState(() => _posterThemeIndex = i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: _posterSkins[i].colors,
                        ),
                        border: Border.all(
                          color: _posterThemeIndex == i
                              ? Colors.white
                              : Colors.white24,
                          width: _posterThemeIndex == i ? 2.2 : 1,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: skin.accent.withValues(alpha: 0.5)),
              boxShadow: [
                BoxShadow(
                  color: skin.accent.withValues(alpha: 0.22),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(23),
              child: RepaintBoundary(
                key: _posterKey,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 350),
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: skin.colors,
                    ),
                  ),
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'DMUSIC ${data.year} ANNUAL PASS',
                        style: TextStyle(
                          color: skin.accent,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.3,
                        ),
                      ),
                      const Spacer(),
                      Icon(Icons.album_rounded, color: skin.accent, size: 18),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    data.persona.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    data.persona.subtitle,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.8),
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tag in data.persona.tags)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: skin.accent.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: skin.accent.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Text(
                            '# $tag',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.24),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      '「${data.persona.quote}」',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        height: 1.5,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _PosterMiniFact(
                          label: '全年时长',
                          value: _formatDurationCompact(data.listenedMs),
                        ),
                      ),
                      Expanded(
                        child: _PosterMiniFact(
                          label: '年度之歌',
                          value: topSong?.label ?? '—',
                        ),
                      ),
                      Expanded(
                        child: _PosterMiniFact(
                          label: '年度歌手',
                          value: topArtist?.label ?? '—',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: skin.accent,
                foregroundColor: Colors.black87,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              onPressed: _creatingPlaylist
                  ? null
                  : () => _createAnnualPlaylist(data),
              icon: Icon(
                _createdPlaylistName != null
                    ? Icons.playlist_add_check_rounded
                    : Icons.queue_music_rounded,
                size: 20,
              ),
              label: Text(
                _creatingPlaylist
                    ? '正在生成年度歌单…'
                    : _createdPlaylistName != null
                    ? '已生成《$_createdPlaylistName》'
                    : '一键生成《${data.year} 年度听歌歌单》',
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.28),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _sharingPoster
                      ? null
                      : () => _shareAnnualPoster(data),
                  icon: const Icon(Icons.share_rounded, size: 18),
                  label: Text(_sharingPoster ? '生成海报中…' : '分享年度海报'),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white70,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () => _goToPage(0),
                icon: const Icon(Icons.replay_rounded, size: 18),
                label: const Text('再看一遍'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _formatMonthDay(DateTime date) => '${date.month}月${date.day}日';

  static String _formatDurationCompact(int ms) {
    if (ms <= 0) return '0 分钟';
    final minutes = ms ~/ 60000;
    if (minutes < 60) return '${math.max(1, minutes)} 分钟';
    final hours = ms / 3600000.0;
    return '${hours.toStringAsFixed(1)} 小时';
  }

  static const _chapterNames = [
    '声旅序幕',
    '时光刻度',
    '年度之歌',
    '歌手殿堂',
    '昼夜声波',
    '四季声景',
    '发烧档案',
    '年度人格',
  ];

  static const List<List<Color>> _pagePalettes = [
    [Color(0xFF0E0B22), Color(0xFF211647), Color(0xFF0B132B)],
    [Color(0xFF1A1109), Color(0xFF311E0E), Color(0xFF140F1C)],
    [Color(0xFF210B17), Color(0xFF3D122A), Color(0xFF140A1A)],
    [Color(0xFF071B17), Color(0xFF0E332B), Color(0xFF0B1420)],
    [Color(0xFF070E24), Color(0xFF102252), Color(0xFF0A0C20)],
    [Color(0xFF14182B), Color(0xFF232946), Color(0xFF101322)],
    [Color(0xFF111318), Color(0xFF212630), Color(0xFF0C0E14)],
    [Color(0xFF160E2E), Color(0xFF2B1754), Color(0xFF0E172A)],
  ];

  static const List<Color> _pageAccents = [
    Color(0xFFA78BFA),
    Color(0xFFF59E0B),
    Color(0xFFFB7185),
    Color(0xFF34D399),
    Color(0xFF60A5FA),
    Color(0xFF38BDF8),
    Color(0xFFEAB308),
    Color(0xFFC084FC),
  ];

  static const List<List<Color>> _seasonPalettes = [
    [Color(0xFF1B1020), Color(0xFF3B1A34), Color(0xFF112628)],
    [Color(0xFF071A2F), Color(0xFF0D3B66), Color(0xFF082032)],
    [Color(0xFF221109), Color(0xFF4A200E), Color(0xFF1A1014)],
    [Color(0xFF0C1624), Color(0xFF1C2E4A), Color(0xFF0F172A)],
  ];

  static const List<Color> _seasonAccents = [
    Color(0xFFF472B6),
    Color(0xFF38BDF8),
    Color(0xFFFB923C),
    Color(0xFF93C5FD),
  ];

  static const List<({String name, Color accent, List<Color> colors})>
  _posterSkins = [
    (
      name: '星夜紫',
      accent: Color(0xFFC084FC),
      colors: [Color(0xFF261447), Color(0xFF151936), Color(0xFF0E1324)],
    ),
    (
      name: '黑金唱片',
      accent: Color(0xFFFBBF24),
      colors: [Color(0xFF261E10), Color(0xFF171411), Color(0xFF0D0C0B)],
    ),
    (
      name: '极光青',
      accent: Color(0xFF2DD4BF),
      colors: [Color(0xFF0B2B2C), Color(0xFF0E1D34), Color(0xFF091320)],
    ),
  ];
}

class _SlideContainer extends StatefulWidget {
  const _SlideContainer({
    required this.child,
    this.onOverscrollNext,
    this.onOverscrollPrev,
  });

  final Widget child;
  final VoidCallback? onOverscrollNext;
  final VoidCallback? onOverscrollPrev;

  @override
  State<_SlideContainer> createState() => _SlideContainerState();
}

class _SlideContainerState extends State<_SlideContainer> {
  double _overscrollSum = 0;
  bool _turnCooldown = false;
  Timer? _cooldownTimer;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    super.dispose();
  }

  void _tryTurnPage({required bool next}) {
    if (_turnCooldown) return;
    final callback = next ? widget.onOverscrollNext : widget.onOverscrollPrev;
    if (callback == null) return;
    _turnCooldown = true;
    _overscrollSum = 0;
    _cooldownTimer?.cancel();
    _cooldownTimer = Timer(const Duration(milliseconds: 380), () {
      _turnCooldown = false;
    });
    callback();
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollStartNotification ||
        notification is ScrollEndNotification) {
      _overscrollSum = 0;
      return false;
    }
    if (notification is OverscrollNotification) {
      if (notification.dragDetails != null) {
        _overscrollSum += notification.overscroll;
        if (_overscrollSum >= 20) {
          _tryTurnPage(next: true);
        } else if (_overscrollSum <= -20) {
          _tryTurnPage(next: false);
        }
      } else if (notification.velocity.abs() >= 240) {
        _tryTurnPage(next: notification.velocity > 0);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context).copyWith(overscroll: false);
    return LayoutBuilder(
      builder: (context, constraints) {
        return NotificationListener<ScrollNotification>(
          onNotification: _handleScrollNotification,
          child: ScrollConfiguration(
            behavior: behavior,
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: math.max(0, constraints.maxHeight - 36),
                ),
                child: widget.child,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ChapterBadge extends StatelessWidget {
  const _ChapterBadge({required this.label, required this.accent});

  final String label;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: accent.withValues(alpha: 0.42)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: accent,
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _GlassPanel extends StatelessWidget {
  const _GlassPanel({
    super.key,
    required this.child,
    this.borderColor,
    this.padding = const EdgeInsets.all(15),
  });

  final Widget child;
  final Color? borderColor;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: borderColor ?? Colors.white.withValues(alpha: 0.12),
        ),
      ),
      child: child,
    );
  }
}

class _MiniMetricTile extends StatelessWidget {
  const _MiniMetricTile({
    required this.icon,
    required this.accent,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final Color accent;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: accent),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _InlineStatBadge extends StatelessWidget {
  const _InlineStatBadge({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.24),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(color: Colors.white54, fontSize: 10.5),
          ),
        ],
      ),
    );
  }
}

class _SegmentPill extends StatelessWidget {
  const _SegmentPill({
    required this.label,
    required this.active,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final bool active;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active
              ? accent.withValues(alpha: 0.24)
              : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: active ? accent : Colors.white.withValues(alpha: 0.14),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.white : Colors.white60,
            fontSize: 12.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}

class _GaugeLegendRow extends StatelessWidget {
  const _GaugeLegendRow({
    required this.color,
    required this.label,
    required this.value,
  });

  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(color: Colors.white60, fontSize: 11),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  maxLines: 1,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ProgressBarRow extends StatelessWidget {
  const _ProgressBarRow({
    required this.label,
    required this.valueText,
    required this.ratio,
    required this.color,
  });

  final String label;
  final String valueText;
  final double ratio;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
            ),
            Text(
              valueText,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            minHeight: 6,
            value: ratio.clamp(0.0, 1.0),
            backgroundColor: Colors.white12,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

class _PosterMiniFact extends StatelessWidget {
  const _PosterMiniFact({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: Colors.white54, fontSize: 10.5),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VinylDiscWidget extends StatelessWidget {
  const _VinylDiscWidget({
    required this.controller,
    required this.coverUrl,
    required this.size,
    required this.accent,
    required this.playing,
    required this.fallbackSeed,
  });

  final AnimationController controller;
  final String coverUrl;
  final double size;
  final Color accent;
  final bool playing;
  final String fallbackSeed;

  @override
  Widget build(BuildContext context) {
    final disc = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const RadialGradient(
          colors: [
            Color(0xFF1F2430),
            Color(0xFF0A0B0E),
            Color(0xFF1B1F2A),
            Color(0xFF08090C),
          ],
          stops: [0.25, 0.55, 0.78, 1.0],
        ),
        border: Border.all(color: accent.withValues(alpha: 0.45), width: 2),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.25),
            blurRadius: 28,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Center(
        child: Stack(
          alignment: Alignment.center,
          children: [
            _CoverThumb(
              coverUrl: coverUrl,
              seed: fallbackSeed,
              size: size * 0.54,
              circular: true,
            ),
            Container(
              width: size * 0.14,
              height: size * 0.14,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF0E1018),
                border: Border.all(color: Colors.white24, width: 1.5),
              ),
              child: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: size * 0.09,
                color: accent,
              ),
            ),
          ],
        ),
      ),
    );

    return RotationTransition(turns: controller, child: disc);
  }
}

class _CoverThumb extends StatelessWidget {
  const _CoverThumb({
    required this.coverUrl,
    required this.seed,
    required this.size,
    this.circular = false,
  });

  final String coverUrl;
  final String seed;
  final double size;
  final bool circular;

  @override
  Widget build(BuildContext context) {
    final fallbackAsset = FallbackCoverService.assetPathForKey(seed);
    Widget child;
    if (coverUrl.startsWith('http://') || coverUrl.startsWith('https://')) {
      child = Image.network(
        coverUrl,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Image.asset(
          fallbackAsset,
          width: size,
          height: size,
          fit: BoxFit.cover,
        ),
      );
    } else if (coverUrl.isNotEmpty && File(coverUrl).existsSync()) {
      child = Image.file(
        File(coverUrl),
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Image.asset(
          fallbackAsset,
          width: size,
          height: size,
          fit: BoxFit.cover,
        ),
      );
    } else {
      child = Image.asset(
        fallbackAsset,
        width: size,
        height: size,
        fit: BoxFit.cover,
      );
    }

    return circular
        ? ClipOval(child: child)
        : ClipRRect(borderRadius: BorderRadius.circular(10), child: child);
  }
}

class _AmbientBackdropPainter extends CustomPainter {
  const _AmbientBackdropPainter({
    required this.pageIndex,
    required this.accent,
    required this.seasonIndex,
  });

  final int pageIndex;
  final Color accent;
  final int seasonIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final seed = pageIndex == 5 ? 50 + seasonIndex : pageIndex;
    final dx1 = size.width * (0.2 + (seed % 3) * 0.28);
    final dy1 = size.height * (0.16 + ((seed + 1) % 3) * 0.12);
    final p1 = Paint()
      ..shader = RadialGradient(
        colors: [accent.withValues(alpha: 0.2), accent.withValues(alpha: 0.0)],
      ).createShader(Rect.fromCircle(center: Offset(dx1, dy1), radius: 190));
    canvas.drawCircle(Offset(dx1, dy1), 190, p1);

    final dx2 = size.width * (0.82 - (seed % 2) * 0.3);
    final dy2 = size.height * 0.78;
    final p2 = Paint()
      ..shader = RadialGradient(
        colors: [Colors.white.withValues(alpha: 0.08), Colors.transparent],
      ).createShader(Rect.fromCircle(center: Offset(dx2, dy2), radius: 170));
    canvas.drawCircle(Offset(dx2, dy2), 170, p2);
  }

  @override
  bool shouldRepaint(covariant _AmbientBackdropPainter oldDelegate) =>
      oldDelegate.pageIndex != pageIndex ||
      oldDelegate.accent != accent ||
      oldDelegate.seasonIndex != seasonIndex;
}

class _PolarClockPainter extends CustomPainter {
  const _PolarClockPainter({
    required this.hourlyMs,
    required this.peakHour,
    required this.nightFocus,
  });

  final List<int> hourlyMs;
  final int? peakHour;
  final bool nightFocus;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = math.min(size.width, size.height) / 2 - 14;
    final innerRadius = outerRadius * 0.46;
    final maxMs = hourlyMs.fold<int>(0, math.max);

    final ringPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.12)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawCircle(center, innerRadius, ringPaint);
    canvas.drawCircle(center, outerRadius, ringPaint);

    for (var h = 0; h < 24; h++) {
      final angle = -math.pi / 2 + (h / 24.0) * math.pi * 2;
      final ratio = maxMs > 0 ? hourlyMs[h] / maxMs : 0.0;
      final isNight = h < 5;
      final isPeak = h == peakHour;
      final barLen = math.max(4.0, (outerRadius - innerRadius - 4) * ratio);
      final start = Offset(
        center.dx + math.cos(angle) * (innerRadius + 2),
        center.dy + math.sin(angle) * (innerRadius + 2),
      );
      final end = Offset(
        center.dx + math.cos(angle) * (innerRadius + 2 + barLen),
        center.dy + math.sin(angle) * (innerRadius + 2 + barLen),
      );
      final barPaint = Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = isPeak ? 5.5 : 4.0
        ..color = nightFocus
            ? (isNight
                  ? const Color(0xFFC084FC)
                  : Colors.white.withValues(alpha: 0.18))
            : (isPeak
                  ? const Color(0xFF93C5FD)
                  : hourlyMs[h] > 0
                  ? const Color(0xFF60A5FA).withValues(alpha: 0.65)
                  : Colors.white.withValues(alpha: 0.12));
      canvas.drawLine(start, end, barPaint);
    }

    const labels = [(0, '00'), (6, '06'), (12, '12'), (18, '18')];
    for (final (hour, text) in labels) {
      final angle = -math.pi / 2 + (hour / 24.0) * math.pi * 2;
      final pos = Offset(
        center.dx + math.cos(angle) * (outerRadius + 9),
        center.dy + math.sin(angle) * (outerRadius + 9),
      );
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(
            color: Colors.white54,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(pos.dx - tp.width / 2, pos.dy - tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _PolarClockPainter oldDelegate) =>
      oldDelegate.hourlyMs != hourlyMs ||
      oldDelegate.peakHour != peakHour ||
      oldDelegate.nightFocus != nightFocus;
}

class _AudiophileGaugePainter extends CustomPainter {
  const _AudiophileGaugePainter({
    required this.outerRatio,
    required this.innerRatio,
    required this.outerColor,
    required this.innerColor,
  });

  final double outerRatio;
  final double innerRatio;
  final Color outerColor;
  final Color innerColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerR = math.min(size.width, size.height) / 2 - 6;
    final innerR = outerR - 12;

    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.1)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7;

    canvas.drawCircle(center, outerR, trackPaint);
    canvas.drawCircle(center, innerR, trackPaint);

    final outerPaint = Paint()
      ..color = outerColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: outerR),
      -math.pi / 2,
      math.pi * 2 * outerRatio.clamp(0.0, 1.0),
      false,
      outerPaint,
    );

    final innerPaint = Paint()
      ..color = innerColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: innerR),
      -math.pi / 2,
      math.pi * 2 * innerRatio.clamp(0.0, 1.0),
      false,
      innerPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _AudiophileGaugePainter oldDelegate) =>
      oldDelegate.outerRatio != outerRatio ||
      oldDelegate.innerRatio != innerRatio;
}
