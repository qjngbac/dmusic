import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/song.dart';
import '../models/app_settings.dart';
import '../services/database_service.dart';
import '../services/listening_stats_service.dart';
import 'annual_report_page.dart';
import '../services/player_service.dart';

const _background = Color(0xFF0A0D14);
const _surface = Color(0xFF131A29);
const _surfaceElevated = Color(0xFF192236);
const _primary = Color(0xFF6366F1);
const _accent = Color(0xFF818CF8);
const _cyan = Color(0xFF06B6D4);
const _cyanLight = Color(0xFF22D3EE);
const _amber = Color(0xFFF59E0B);
const _amberLight = Color(0xFFFBBF24);
const _emerald = Color(0xFF10B981);
const _emeraldLight = Color(0xFF34D399);
const _violetLight = Color(0xFFD8B4FE);

const _coverGradients = <List<Color>>[
  [Color(0xFF6366F1), Color(0xFF06B6D4)],
  [Color(0xFFF59E0B), Color(0xFFEF4444)],
  [Color(0xFF10B981), Color(0xFF0284C7)],
  [Color(0xFF8B5CF6), Color(0xFFEC4899)],
  [Color(0xFF3B82F6), Color(0xFF6366F1)],
];

enum _ReportView {
  overview('听歌报告'),
  rankings('听歌排行'),
  discovery('发现与重听'),
  habits('时段与播放习惯'),
  audio('音质与播放路径');

  const _ReportView(this.title);

  final String title;
}

enum _RankGroup {
  songs('歌曲'),
  artists('歌手'),
  albums('专辑'),
  playlists('自建歌单');

  const _RankGroup(this.label);

  final String label;
}

class ListeningReportPage extends StatefulWidget {
  const ListeningReportPage({
    super.key,
    this.service,
    this.songLookup,
    this.onPlaySong,
    this.currentSongStream,
    this.currentSong,
  });

  final ListeningStatsService? service;
  final Song? Function(ListeningRank rank)? songLookup;
  final Future<void> Function(Song song)? onPlaySong;
  final Stream<Song?>? currentSongStream;
  final Song? currentSong;

  @override
  State<ListeningReportPage> createState() => _ListeningReportPageState();
}

class _ListeningReportPageState extends State<ListeningReportPage> {
  late final ListeningStatsService _service;
  StreamSubscription<void>? _subscription;
  Timer? _debounceRefresh;
  ListeningPeriod _period = ListeningPeriod.today;
  ListeningPeriod? _reportPeriod;
  _ReportView _view = _ReportView.overview;
  _RankGroup _rankGroup = _RankGroup.songs;
  ListeningReport? _report;
  bool _loading = true;
  bool _failed = false;
  bool _clearing = false;
  bool _byPlays = false;
  int _request = 0;
  int? _selectedTrendIndex;
  final ScrollController _trendScrollController = ScrollController();
  int? _selectedHour;
  final Set<String> _expandedDiscovery = {};
  bool _showAllRankings = false;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? ListeningStatsService.instance;
    _subscription = _service.changes.listen((_) {
      _debounceRefresh?.cancel();
      _debounceRefresh = Timer(
        const Duration(milliseconds: 200),
        () => _load(silent: true),
      );
      if (widget.service != null) {
        // Widget tests with injected mock streams pump once without waiting 200ms.
        _debounceRefresh?.cancel();
        _load(silent: true);
      }
    });
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    final request = ++_request;
    final period = _period;
    if (!silent) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final report = await _service.report(period);
      if (!mounted || request != _request) return;
      setState(() {
        _report = report;
        _reportPeriod = period;
        _loading = false;
        _failed = false;
        _selectedTrendIndex = _defaultTrendIndex(report);
        _selectedHour = _defaultPeakHour(report);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_trendScrollController.hasClients) return;
        _trendScrollController.jumpTo(
          _trendScrollController.position.maxScrollExtent,
        );
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _report = null;
        _failed = true;
        _loading = false;
      });
    }
  }

  int? _defaultTrendIndex(ListeningReport report) {
    final days = _bucketDays(report.days);
    if (days.isEmpty) return null;
    return days.length - 1;
  }

  int? _defaultPeakHour(ListeningReport report) {
    if (report.hours.isEmpty) return null;
    final sorted = List<ListeningRank>.of(report.hours)
      ..sort((a, b) => b.listenedMs.compareTo(a.listenedMs));
    return int.tryParse(sorted.first.label.split(':').first);
  }

  Song? _resolveSong(ListeningRank rank) {
    if (widget.songLookup != null) return widget.songLookup!(rank);
    final db = DatabaseService();
    final pools = [
      ...db.downloads,
      ...db.favorites,
      ...db.history,
      for (final pl in db.playlists) ...pl.songs,
    ];
    if (rank.songKey != null && rank.songKey!.isNotEmpty) {
      for (final song in pools) {
        if (song.key == rank.songKey) return song;
      }
    }
    final title = rank.label.trim().toLowerCase();
    final artist = rank.detail.trim().toLowerCase();
    for (final song in pools) {
      if (song.name.trim().toLowerCase() == title &&
          (artist.isEmpty ||
              song.artist.trim().toLowerCase() == artist ||
              Song.isArtistMatch(song.artist, rank.detail))) {
        return song;
      }
    }
    return null;
  }

  String _resolveCover(ListeningRank rank) {
    if (rank.coverUrl.isNotEmpty) return rank.coverUrl;
    return _resolveSong(rank)?.coverUrl ?? '';
  }

  Future<void> _playRankSong(ListeningRank rank) async {
    final song = _resolveSong(rank);
    if (song == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('本地历史中暂未找到《${rank.label}》的可播曲目信息')),
      );
      return;
    }
    if (widget.onPlaySong != null) {
      await widget.onPlaySong!(song);
      return;
    }
    if (widget.service != null) return;
    await PlayerService().playSong(song);
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('开始播放《${song.name}》 - ${song.artist}'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Stream<Song?>? get _currentSongStream => widget.currentSongStream ??
      (widget.service == null ? PlayerService().currentSongStream : null);

  Song? get _initialCurrentSong => widget.currentSong ??
      (widget.service == null ? PlayerService().currentSong : null);

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('清除听歌统计？'),
        content: const Text(
          '将清除所有时间范围的听歌统计，之后从零开始记录。此操作无法撤销。音乐库、收藏、歌单和下载记录不会受影响。',
          style: TextStyle(color: Colors.white70, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              '确认清除',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _clearing = true);
    try {
      await _service.clear();
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('听歌统计已清除')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('清除失败，请稍后重试')));
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  void _showMethodologyDialog(ListeningReport report) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Row(
          children: [
            Icon(Icons.info_outline_rounded, color: _accent, size: 22),
            SizedBox(width: 8),
            Text('统计口径与数据范围', style: TextStyle(fontSize: 17)),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _scopeItem(
                '数据起点',
                report.startedAt == null
                    ? '尚未开始记录'
                    : _date(report.startedAt!),
              ),
              _scopeItem(
                '行为明细起点',
                report.detailedSince == null
                    ? '暂无明细记录'
                    : _date(report.detailedSince!),
              ),
              const Divider(color: Colors.white12, height: 20),
              const Text(
                '• 实际听歌时长按播放器真实播放时间累计，暂停、缓冲停滞与拖动跳转不计入；倍速播放按实际聆听耗时统计。\n'
                '• 有效播放：单曲实际连续/累计听满 30 秒（或短曲目满一半时长）记 1 次。\n'
                '• 自然播完：正常播到曲终；小幅调整或回拉重听只要听满 70% 仍计入，大段跳过不计。\n'
                '• 久别重逢：相隔至少 7 个自然日再次听到同一首歌。',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 12.5,
                  height: 1.55,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Widget _scopeItem(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: Colors.white54, fontSize: 13)),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  void _showShareSheet(ListeningReport report) {
    final posterKey = GlobalKey();
    var sharing = false;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final topSong = report.songs.firstOrNull;
          final topArtist = report.artists.firstOrNull;
          final topCover = topSong != null ? _resolveCover(topSong) : '';
          final peakHour = _sortedHours(report.hours).firstOrNull;
          final persona = _listeningPersona(report);
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 38,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const Row(
                    children: [
                      Icon(Icons.auto_awesome, color: _amberLight, size: 20),
                      SizedBox(width: 8),
                      Text(
                        '分享听歌战报',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: _accent.withValues(alpha: 0.35),
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(19),
                      child: RepaintBoundary(
                        key: posterKey,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(18),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color(0xFF231E47),
                                Color(0xFF11182A),
                                Color(0xFF0A0D14),
                              ],
                            ),
                          ),
                          child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: double.infinity,
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  'DMusic · ${_periodTitle(_period)}足迹',
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                _personaPill(persona),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _duration(report.listenedMs),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 30,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${report.plays} 次有效播放 · ${report.songCount} 首歌曲 · ${report.artistCount} 位歌手',
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 12,
                            ),
                          ),
                          if (topSong != null) ...[
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: Colors.white10),
                              ),
                              child: Row(
                                children: [
                                  _ArtworkBadge(
                                    label: topSong.label,
                                    coverUrl: topCover,
                                    size: 42,
                                    colorIndex: topSong.label.hashCode.abs(),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '最常循环 · ${topSong.label}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          [
                                            if (topArtist != null)
                                              topArtist.label,
                                            if (peakHour != null)
                                              '高峰 ${peakHour.label}',
                                          ].join(' · '),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white60,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),
                          const Divider(color: Colors.white12, height: 1),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  _periodRangeLabel(_period, report),
                                  style: const TextStyle(
                                    color: Colors.white38,
                                    fontSize: 11,
                                  ),
                                ),
                                const Text(
                                  'DMusic 发烧音乐客户端',
                                  style: TextStyle(
                                    color: Colors.white38,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: sharing
                              ? null
                              : () async {
                                  Navigator.pop(ctx);
                                  await SharePlus.instance.share(
                                    ShareParams(
                                      text: _shareSummaryText(report),
                                    ),
                                  );
                                },
                          icon: const Icon(Icons.text_snippet_rounded, size: 18),
                          label: const Text('分享文字'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: _primary,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: sharing
                              ? null
                              : () async {
                                  setSheetState(() => sharing = true);
                                  try {
                                    final boundary =
                                        posterKey.currentContext
                                                ?.findRenderObject()
                                            as RenderRepaintBoundary?;
                                    if (boundary == null) return;
                                    final image = await boundary.toImage(
                                      pixelRatio: 3.0,
                                    );
                                    final data = await image.toByteData(
                                      format: ui.ImageByteFormat.png,
                                    );
                                    if (data == null) return;
                                    final dir = await getTemporaryDirectory();
                                    final file = File(
                                      '${dir.path}/dmusic_report_${DateTime.now().millisecondsSinceEpoch}.png',
                                    );
                                    await file.writeAsBytes(
                                      data.buffer.asUint8List(),
                                      flush: true,
                                    );
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    await SharePlus.instance.share(
                                      ShareParams(
                                        files: [XFile(file.path)],
                                        text: _shareSummaryText(report),
                                      ),
                                    );
                                  } finally {
                                    if (ctx.mounted) {
                                      setSheetState(() => sharing = false);
                                    }
                                  }
                                },
                          icon: const Icon(Icons.image_rounded, size: 18),
                          label: Text(sharing ? '生成中…' : '分享战报卡片'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  String _shareSummaryText(ListeningReport report) {
    final topSong = report.songs.firstOrNull;
    final topArtist = report.artists.firstOrNull;
    final peak = _sortedHours(report.hours).firstOrNull;
    final parts = <String>[
      '我的 DMusic ${_periodTitle(_period)}听歌报告：累计听歌 ${_duration(report.listenedMs)}，有效播放 ${report.plays} 次（${report.songCount} 首歌曲 · ${report.artistCount} 位歌手）。',
      if (topSong != null) '单曲榜首：《${topSong.label}》- ${topSong.detail}',
      if (topArtist != null) '偏爱歌手：${topArtist.label}',
      if (peak != null) '常听时段：${peak.label}',
    ];
    return parts.join('\n');
  }

  @override
  void dispose() {
    _request++;
    _trendScrollController.dispose();
    _debounceRefresh?.cancel();
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final overview = _view == _ReportView.overview;
    final hasActivity =
        report != null &&
        (report.listenedMs > 0 ||
            report.plays > 0 ||
            report.completedPlays > 0 ||
            report.quickSkips > 0 ||
            report.singleRepeats > 0);
    return Scaffold(
      backgroundColor: _background,
      appBar: AppBar(
        backgroundColor: _background,
        foregroundColor: Colors.white,
        elevation: 0,
        titleSpacing: 4,
        title: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _viewAccent(_view).withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(_viewIcon(_view), color: _viewAccent(_view), size: 17),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                _view.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (!overview)
            PopupMenuButton<ListeningPeriod>(
              tooltip: '切换时间范围',
              color: _surfaceElevated,
              padding: EdgeInsets.zero,
              offset: const Offset(0, 38),
              constraints: const BoxConstraints(minWidth: 92, maxWidth: 112),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
              ),
              onSelected: (value) {
                if (_period == value) return;
                setState(() {
                  _period = value;
                  _showAllRankings = false;
                  _expandedDiscovery.clear();
                });
                _load();
              },
              itemBuilder: (_) => [
                for (final period in ListeningPeriod.values)
                  PopupMenuItem<ListeningPeriod>(
                    value: period,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _periodRangeBadge(period),
                          style: TextStyle(
                            color: _period == period ? _accent : Colors.white70,
                            fontSize: 13,
                            fontWeight: _period == period
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                        if (_period == period)
                          Container(
                            width: 5,
                            height: 5,
                            decoration: const BoxDecoration(
                              color: _accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
              child: Container(
                margin: const EdgeInsets.only(right: 12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: _surface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.1),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _periodRangeBadge(_period),
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 2),
                    const Icon(
                      Icons.arrow_drop_down_rounded,
                      color: Colors.white54,
                      size: 16,
                    ),
                  ],
                ),
              ),
            ),
          if (overview && AppSettings.isAnnualReportWindow())
            IconButton(
              tooltip: '年度听歌报告',
              visualDensity: VisualDensity.compact,
              onPressed: _openAnnualReport,
              icon: const Icon(Icons.auto_stories_rounded, size: 20),
            ),
          if (overview && hasActivity)
            IconButton(
              tooltip: '分享战报',
              visualDensity: VisualDensity.compact,
              onPressed: () => _showShareSheet(report),
              icon: const Icon(Icons.share_rounded, size: 20),
            ),
          if (overview && report != null)
            IconButton(
              tooltip: '统计口径',
              visualDensity: VisualDensity.compact,
              onPressed: () => _showMethodologyDialog(report),
              icon: const Icon(Icons.info_outline_rounded, size: 20),
            ),
          if (overview)
            PopupMenuButton<String>(
              tooltip: '报告选项',
              enabled: !_clearing,
              color: _surfaceElevated,
              onSelected: (value) => value == 'clear' ? _clear() : _load(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'refresh', child: Text('刷新报告')),
                PopupMenuItem(value: 'clear', child: Text('清除听歌统计')),
              ],
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (overview) _periodSelector(report),
            if (_loading || _clearing)
              const LinearProgressIndicator(minHeight: 2, color: _accent),
            Expanded(
              child: _failed
                  ? _failure()
                  : report == null
                  ? const Center(
                      child: Text(
                        '正在读取听歌报告…',
                        style: TextStyle(color: Colors.white54),
                      ),
                    )
                  : RefreshIndicator(
                      color: _accent,
                      onRefresh: () => _load(),
                      child: ListView(
                        key: PageStorageKey((_period, _view)),
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(18, 6, 18, 28),
                        children: hasActivity
                            ? _content(report)
                            : [_emptyState(report)],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _periodSelector(ListeningReport? report) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: _chips<ListeningPeriod>(
            const {
              ListeningPeriod.today: '今天',
              ListeningPeriod.week: '本周',
              ListeningPeriod.month: '本月',
              ListeningPeriod.allTime: '累计',
            },
            selected: _period,
            onSelect: _clearing
                ? null
                : (value) {
                    if (_period == value) return;
                    setState(() => _period = value);
                    _load();
                  },
          ),
        ),

      ],
    ),
  );

  Widget _chips<T>(
    Map<T, String> labels, {
    required T selected,
    required ValueChanged<T>? onSelect,
    Color selectedColor = _primary,
  }) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final entry in labels.entries)
        ChoiceChip(
          label: Text(entry.value),
          selected: selected == entry.key,
          showCheckmark: false,
          selectedColor: selectedColor,
          backgroundColor: _surface,
          shape: const StadiumBorder(),
          side: BorderSide(
            color: selected == entry.key
                ? Colors.transparent
                : Colors.white.withValues(alpha: 0.07),
          ),
          labelStyle: TextStyle(
            color: selected == entry.key ? Colors.white : Colors.white70,
            fontSize: 13,
            fontWeight:
                selected == entry.key ? FontWeight.w600 : FontWeight.normal,
          ),
          onSelected: onSelect == null ? null : (_) => onSelect(entry.key),
        ),
    ],
  );

  List<Widget> _content(ListeningReport report) => switch (_view) {
    _ReportView.overview => [
      _overview(report),
      if (report.songs.isNotEmpty || report.artists.isNotEmpty) ...[
        const SizedBox(height: 14),
        _spotlightPair(report),
      ],
      if (_period == ListeningPeriod.today &&
          _reportPeriod == _period &&
          report.hours.isNotEmpty) ...[
        const SizedBox(height: 14),
        _todayPulseCard(report),
      ],
      if (_period != ListeningPeriod.today && _reportPeriod == _period) ...[
        const SizedBox(height: 14),
        _trend(report.days),
      ],
      const SizedBox(height: 14),
      _highlights(report),
      const SizedBox(height: 12),
      _reportLinks(report),
      if (AppSettings.isAnnualReportWindow()) ...[
        const SizedBox(height: 14),
        _annualReportBanner(),
      ],
    ],
    _ReportView.rankings => [_ranking(report)],
    _ReportView.discovery => [_discovery(report)],
    _ReportView.habits => [
      _rhythm(report, showPeakDay: _period != ListeningPeriod.today),
      const SizedBox(height: 14),
      _habits(report),
    ],
    _ReportView.audio => [
      _stackedDistribution(
        '播放路径',
        '按实际听歌时长占比',
        report.sources,
        colorFor: _sourceColor,
        preciseDuration: true,
      ),
      const SizedBox(height: 14),
      _stackedDistribution(
        '实测音质',
        '按音频真实规格占比',
        report.qualities,
        colorFor: _qualityColor,
        labelFor: _friendlyQualityLabel,
        preciseDuration: true,
      ),
      const SizedBox(height: 14),
      _qualityChoices(report.qualityChoices),
    ],
  };

  void _showDetails(_ReportView view) {
    if (_reportPeriod != _period) return;
    ModalRoute.of(context)!.addLocalHistoryEntry(
      LocalHistoryEntry(
        onRemove: () {
          if (mounted) {
            setState(() {
              _view = _ReportView.overview;
              _showAllRankings = false;
              _expandedDiscovery.clear();
            });
          }
        },
      ),
    );
    setState(() => _view = view);
  }

  void _openAnnualReport() {
    final targetYear = AppSettings.annualReportTargetYear() ?? DateTime.now().year;
    final db = DatabaseService();
    if (db.appSettings.shouldShowAnnualReportNewBadge()) {
      unawaited(
        db.saveAppSettings(
          db.appSettings.copyWith(lastSeenAnnualReportYear: targetYear),
        ),
      );
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnnualReportPage(
          statsService: _service,
          initialYear: targetYear,
        ),
      ),
    );
  }

  Widget _annualReportBanner() {
    final year = AppSettings.annualReportTargetYear() ?? DateTime.now().year;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: _openAnnualReport,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF2E1A5F), Color(0xFF1A2347), Color(0xFF132A38)],
            ),
            border: Border.all(
              color: const Color(0xFFA78BFA).withValues(alpha: 0.45),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFFA78BFA).withValues(alpha: 0.2),
                  border: Border.all(
                    color: const Color(0xFFA78BFA).withValues(alpha: 0.5),
                  ),
                ),
                child: const Icon(
                  Icons.auto_stories_rounded,
                  color: Color(0xFFD8B4FE),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$year 年度听歌报告 · 翻页回顾',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      '8 页沉浸式年度故事、24 小时时钟、四季声景与专属海报',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              const Icon(
                Icons.arrow_forward_ios_rounded,
                color: Color(0xFFD8B4FE),
                size: 15,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overview(ListeningReport report) {
    final topSong = report.songs.firstOrNull;
    final topCover = topSong != null ? _resolveCover(topSong) : '';
    final persona = _listeningPersona(report);
    final story = _storyLine(report);
    final metrics = {
      '有效播放': '${report.plays} 次',
      '听过歌曲': '${report.songCount} 首',
      '听过歌手': '${report.artistCount} 位',
      if (_period != ListeningPeriod.today) '活跃天数': '${report.activeDays} 天',
    };
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        border: Border.all(color: _accent.withValues(alpha: 0.28)),
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF25204B), Color(0xFF151C34), Color(0xFF111728)],
        ),
        boxShadow: [
          BoxShadow(
            color: _primary.withValues(alpha: 0.14),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          if (topCover.isNotEmpty)
            Positioned.fill(
              child: Opacity(
                opacity: 0.16,
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                  child: Image.network(
                    topCover,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          Positioned(
            right: -30,
            top: -30,
            child: IgnorePointer(
              child: Container(
                width: 130,
                height: 130,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.06),
                    width: 18,
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 18,
                          color: _accent,
                        ),
                        SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '实际听歌时长',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                    _personaPill(persona),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _duration(report.listenedMs),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                    height: 1.14,
                  ),
                ),
                if (_period != ListeningPeriod.allTime &&
                    _reportPeriod == _period) ...[
                  const SizedBox(height: 10),
                  _comparison(report),
                ],
                if (story.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.055),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.06),
                      ),
                    ),
                    child: Text(
                      story,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
                const Divider(color: Colors.white12, height: 24),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final largeText =
                        MediaQuery.textScalerOf(context).scale(12) > 18;
                    final count = largeText ? 2 : metrics.length;
                    const spacing = 8.0;
                    final width =
                        (constraints.maxWidth - spacing * (count - 1)) / count;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: 12,
                      children: [
                        for (final entry in metrics.entries)
                          SizedBox(
                            width: width,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.value,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  entry.key,
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _spotlightPair(ListeningReport report) {
    final topSong = report.songs.firstOrNull;
    final topArtist = report.artists.firstOrNull;
    final songCard = topSong == null
        ? null
        : _buildTopSongSpotlight(topSong);
    final artistCard = topArtist == null
        ? null
        : _buildTopArtistSpotlight(topArtist, report.listenedMs);
    return LayoutBuilder(
      builder: (context, constraints) {
        final largeText = MediaQuery.textScalerOf(context).scale(12) > 16;
        final stackVertically = largeText || constraints.maxWidth < 330;
        if (songCard != null && artistCard != null && !stackVertically) {
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: songCard),
                const SizedBox(width: 10),
                Expanded(child: artistCard),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?songCard,
            if (songCard != null && artistCard != null)
              const SizedBox(height: 10),
            ?artistCard,
          ],
        );
      },
    );
  }

  Widget _buildTopSongSpotlight(ListeningRank song) {
    final cover = _resolveCover(song);
    return Material(
      color: _surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showDetails(_ReportView.rankings),
        splashColor: _amber.withValues(alpha: 0.16),
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  const Text(
                    '单曲榜首',
                    style: TextStyle(color: Colors.white54, fontSize: 11.5),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: _amber.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: const Text(
                      'TOP 1',
                      style: TextStyle(
                        color: _amberLight,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _ArtworkBadge(
                    label: song.label,
                    coverUrl: cover,
                    size: 38,
                    colorIndex: song.label.hashCode.abs(),
                  ),
                  const SizedBox(width: 8),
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
                        const SizedBox(height: 2),
                        Text(
                          song.detail.isEmpty ? '未知歌手' : song.detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: Colors.white38,
                    size: 18,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${_preciseDuration(song.listenedMs)} · ${song.plays}次',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _amberLight,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopArtistSpotlight(ListeningRank artist, int totalMs) {
    final share = totalMs <= 0
        ? 0.0
        : (artist.listenedMs / totalMs).clamp(0.0, 1.0);
    final pct = (share * 100).round();
    return Material(
      color: _surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          setState(() => _rankGroup = _RankGroup.artists);
          _showDetails(_ReportView.rankings);
        },
        splashColor: _cyan.withValues(alpha: 0.16),
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  const Text(
                    '偏爱歌手',
                    style: TextStyle(color: Colors.white54, fontSize: 11.5),
                  ),
                  Text(
                    '$pct%',
                    style: const TextStyle(
                      color: _cyanLight,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _ArtworkBadge(
                    label: artist.label,
                    coverUrl: '',
                    size: 40,
                    circular: true,
                    colorIndex: 0,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          artist.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_compactDuration(artist.listenedMs)} · ${artist.plays}次',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 9),
              _ProgressBar(
                value: share,
                height: 4,
                color: _cyanLight,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _todayPulseCard(ListeningReport report) {
    final peak = _sortedHours(report.hours).firstOrNull;
    return Material(
      color: _surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showDetails(_ReportView.habits),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  const Text(
                    '今日时段脉搏',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (peak != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: _cyan.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '高峰 ${peak.label.split('–').first} · ${_compactDuration(peak.listenedMs)}',
                        style: const TextStyle(
                          color: _cyanLight,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _hourChart(report.hours, height: 64),
            ],
          ),
        ),
      ),
    );
  }

  Widget _comparison(ListeningReport report) {
    final label = switch (_period) {
      ListeningPeriod.today => '较昨天全天',
      ListeningPeriod.week => '较上周同期',
      ListeningPeriod.month => '较上月同期',
      ListeningPeriod.allTime => '',
    };
    final previous = report.previousListenedMs;
    const valueStyle = TextStyle(color: Color(0xFFC7C7FF), fontSize: 12);
    final isUp = previous != null && report.listenedMs >= previous;
    final pillColor = previous == null || (previous == 0 && report.previousPlays == 0)
        ? const Color(0xFFC7C7FF)
        : (isUp ? _emeraldLight : Colors.white70);
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.white60, fontSize: 12),
        ),
        if (previous == null)
          const Text('暂无可比的上期数据', style: valueStyle)
        else if (previous == 0 && report.previousPlays == 0)
          const Text('上期无听歌记录', style: valueStyle)
        else ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: (isUp ? _emerald : Colors.white).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '时长 ${_smartChange(report.listenedMs, previous, isDuration: true)}',
              style: TextStyle(
                color: pillColor,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (report.previousPlays != null)
            Text(
              '有效播放 ${_smartChange(report.plays, report.previousPlays!, isDuration: false)}',
              style: valueStyle,
            ),
        ],
      ],
    );
  }

  Widget _highlights(ListeningReport report) {
    final topSongs = report.songs.take(3).toList();
    final artist = report.artists.firstOrNull;
    final summary = [
      if (topSongs.isNotEmpty)
        '最常听的歌  ${topSongs.first.label}',
      if (artist != null) '最常听的歌手  ${artist.label}',
    ];
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Material(
        color: _surface,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: _detailLink(
          _ReportView.rankings,
          icon: Icons.leaderboard_rounded,
          iconColor: _amberLight,
          label: '听歌排行',
          captions: summary.isEmpty ? ['暂无排行'] : summary,
          trailingPreview: topSongs.isEmpty
              ? null
              : _MiniCoverStack(
                  items: [
                    for (var i = 0; i < topSongs.length; i++)
                      (
                        label: topSongs[i].label,
                        coverUrl: _resolveCover(topSongs[i]),
                        colorIndex: topSongs[i].label.hashCode.abs(),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _reportLinks(ListeningReport report) {
    final peakHour = _sortedHours(report.hours).firstOrNull;
    final topSource = report.sources.firstOrNull;
    final lossless = report.qualities
        .where(
          (q) =>
              q.label.toLowerCase().contains('flac') ||
              q.label.contains('无损'),
        )
        .fold<int>(0, (sum, q) => sum + q.listenedMs);
    final totalAudioMs = report.qualities.fold<int>(
      0,
      (sum, q) => sum + q.listenedMs,
    );
    final completionPct = report.plays > 0 && _hasDetailedHistory(report)
        ? (report.completedPlays / report.plays * 100).round().clamp(0, 100)
        : null;
    final habitParts = <String>[
      if (peakHour != null) '常听时段  ${peakHour.label}',
      if (completionPct != null) '完播率 $completionPct%',
    ];
    final audioParts = <String>[
      if (topSource != null)
        '${topSource.label} ${(topSource.listenedMs / math.max(1, report.sources.fold<int>(0, (s, e) => s + e.listenedMs)) * 100).round()}%',
      if (lossless > 0 && totalAudioMs > 0)
        '无损 ${(lossless / totalAudioMs * 100).round()}%',
    ];
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Material(
        color: _surface,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            _detailLink(
              _ReportView.discovery,
              icon: Icons.explore_rounded,
              iconColor: _emeraldLight,
              label: '发现与重听',
              captions: [
                '首次 ${report.firstListens.length} 首 · 重听 ${report.repeatedSongs.length} 首 · 重逢 ${report.rediscoveredSongs.length} 首',
              ],
            ),
            const Divider(
              height: 1,
              indent: 62,
              endIndent: 16,
              color: Colors.white10,
            ),
            _detailLink(
              _ReportView.habits,
              icon: Icons.access_time_rounded,
              iconColor: _accent,
              label: '时段与播放习惯',
              captions: habitParts.isEmpty
                  ? ['查看 24 小时分布与习惯统计']
                  : [habitParts.join(' · ')],
            ),
            const Divider(
              height: 1,
              indent: 62,
              endIndent: 16,
              color: Colors.white10,
            ),
            _detailLink(
              _ReportView.audio,
              icon: Icons.headphones_rounded,
              iconColor: _cyanLight,
              label: '音质与播放路径',
              captions: audioParts.isEmpty
                  ? const []
                  : [audioParts.join(' · ')],
              bottomPreview: report.sources.isEmpty
                  ? null
                  : _MiniStackedBar(
                      values: report.sources,
                      colorFor: _sourceColor,
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detailLink(
    _ReportView view, {
    required IconData icon,
    required String label,
    Color iconColor = _accent,
    List<String> captions = const [],
    Widget? trailingPreview,
    Widget? bottomPreview,
  }) => InkWell(
    key: ValueKey(view),
    onTap: _reportPeriod == _period ? () => _showDetails(view) : null,
    splashColor: iconColor.withValues(alpha: .20),
    highlightColor: iconColor.withValues(alpha: .14),
    focusColor: iconColor.withValues(alpha: .14),
    hoverColor: iconColor.withValues(alpha: .08),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: iconColor, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (trailingPreview != null) ...[
                      const SizedBox(width: 8),
                      trailingPreview,
                    ],
                  ],
                ),
                for (final caption in captions)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      caption,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 12,
                      ),
                    ),
                  ),
                if (bottomPreview != null) ...[
                  const SizedBox(height: 7),
                  bottomPreview,
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          const Icon(
            Icons.chevron_right_rounded,
            color: Colors.white54,
            size: 20,
          ),
        ],
      ),
    ),
  );

  Widget _failure() => Padding(
    padding: const EdgeInsets.all(24),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_rounded, size: 40, color: _accent),
          const SizedBox(height: 16),
          const Text(
            '听歌报告暂时无法读取',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 17),
          ),
          const SizedBox(height: 8),
          const Text(
            '统计数据读取失败或文件已损坏。',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white54),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              TextButton(
                onPressed: _clearing ? null : () => _load(),
                child: const Text('重试'),
              ),
              TextButton(
                onPressed: _clearing ? null : _clear,
                child: const Text(
                  '清除并重新开始',
                  style: TextStyle(color: Colors.redAccent),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _emptyState(ListeningReport report) => _card(
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: _primary.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.headphones_rounded,
              size: 30,
              color: _accent,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            report.startedAt == null ? '还没有听歌记录' : '这段时间还没有听歌记录',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            '播放喜欢的音乐，慢慢积累你的听歌足迹。',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
          if (report.startedAt != null && _period != ListeningPeriod.allTime) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () {
                setState(() => _period = ListeningPeriod.allTime);
                _load();
              },
              icon: const Icon(Icons.history_rounded, size: 17),
              label: const Text('查看累计足迹'),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _card(Widget child) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _surface,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
    ),
    child: child,
  );

  Widget _rhythm(ListeningReport report, {required bool showPeakDay}) {
    final peak = report.peakDay;
    final hours = _sortedHours(report.hours);
    final peakMs = hours.firstOrNull?.listenedMs ?? 0;
    final byHour = <int, ListeningRank>{};
    for (final row in report.hours) {
      final hour = int.tryParse(row.label.split(':').first) ?? -1;
      if (hour >= 0 && hour < 24) byHour[hour] = row;
    }
    final activeHour =
        _selectedHour ??
        (hours.isNotEmpty
            ? int.tryParse(hours.first.label.split(':').first)
            : null);
    final selectedRank = activeHour != null ? byHour[activeHour] : null;
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              const Text(
                '听歌节奏',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (selectedRank != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: _cyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${selectedRank.label} · ${_compactDuration(selectedRank.listenedMs)}',
                    style: const TextStyle(
                      color: _cyanLight,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (showPeakDay) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: _surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    '听得最多的一天',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  Text(
                    peak == null
                        ? '暂无每日数据'
                        : '${_date(peak.date)} · ${_duration(peak.listenedMs)}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (hours.isNotEmpty) ...[
            const Text(
              '24 小时分布（点按柱条查看详情）',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const SizedBox(height: 12),
            _hourChart(
              report.hours,
              height: 88,
              selectedHour: activeHour,
              onSelectHour: (h) => setState(() => _selectedHour = h),
            ),
            const SizedBox(height: 16),
          ],
          const Text(
            '常听时段 · 前 3 名',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
          if (hours.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('暂无时段明细', style: TextStyle(color: Colors.white54)),
            ),
          for (var i = 0; i < math.min(3, hours.length); i++)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _HourTopRow(
                rank: hours[i],
                maxMs: peakMs,
                isPeak: i == 0,
              ),
            ),
        ],
      ),
    );
  }

  Widget _hourChart(
    List<ListeningRank> hours, {
    double height = 76,
    int? selectedHour,
    ValueChanged<int>? onSelectHour,
  }) {
    final byHour = <int, int>{};
    for (final row in hours) {
      final hour = int.tryParse(row.label.split(':').first) ?? -1;
      if (hour >= 0 && hour < 24) byHour[hour] = row.listenedMs;
    }
    var peak = 0;
    var peakHour = -1;
    for (final entry in byHour.entries) {
      if (entry.value > peak) {
        peak = entry.value;
        peakHour = entry.key;
      }
    }
    final highlightHour = selectedHour ?? peakHour;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: height,
          child: Stack(
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (var i = 0; i < 3; i++)
                    Container(
                      height: 1,
                      color: Colors.white.withValues(alpha: 0.05),
                    ),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var hour = 0; hour < 24; hour++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onSelectHour == null
                            ? null
                            : () => onSelectHour(hour),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: 6,
                            height: peak == 0
                                ? 4
                                : math
                                      .max(
                                        4,
                                        (height - 8) *
                                            (byHour[hour] ?? 0) /
                                            peak,
                                      )
                                      .toDouble(),
                            decoration: BoxDecoration(
                              color: (byHour[hour] ?? 0) == 0
                                  ? Colors.white12
                                  : (hour == highlightHour
                                        ? _cyanLight
                                        : _accent),
                              borderRadius: BorderRadius.circular(3),
                              boxShadow:
                                  (byHour[hour] ?? 0) > 0 &&
                                      hour == highlightHour
                                  ? [
                                      BoxShadow(
                                        color: _cyanLight.withValues(
                                          alpha: 0.45,
                                        ),
                                        blurRadius: 8,
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '0',
              textScaler: TextScaler.noScaling,
              style: TextStyle(color: Colors.white38, fontSize: 10),
            ),
            Text(
              '6',
              textScaler: TextScaler.noScaling,
              style: TextStyle(color: Colors.white38, fontSize: 10),
            ),
            Text(
              '12',
              textScaler: TextScaler.noScaling,
              style: TextStyle(color: Colors.white38, fontSize: 10),
            ),
            Text(
              '18',
              textScaler: TextScaler.noScaling,
              style: TextStyle(color: Colors.white38, fontSize: 10),
            ),
            Text(
              '24',
              textScaler: TextScaler.noScaling,
              style: TextStyle(color: Colors.white38, fontSize: 10),
            ),
          ],
        ),
      ],
    );
  }

  Widget _section(
    String title,
    Widget child, {
    String? subtitle,
    Widget? trailingAction,
  }) => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (subtitle != null && subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      style: const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                ],
              ),
            ),
            if (trailingAction != null) ...[
              const SizedBox(width: 8),
              trailingAction,
            ],
          ],
        ),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );

  Widget _collapseHeaderButton(VoidCallback onPressed) => TextButton.icon(
    style: TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: _accent,
    ),
    onPressed: onPressed,
    icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 16),
    label: const Text(
      '收起',
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
    ),
  );

  Widget _discovery(ListeningReport report) {
    final sameToday =
        _period == ListeningPeriod.today &&
        report.firstListens.isNotEmpty &&
        report.firstListens.every(
          (item) =>
              item.note == _date(_clockDate()) ||
              item.note == '首次 ${_date(_clockDate())}',
        );
    final hasAny =
        report.firstListens.isNotEmpty ||
        report.repeatedSongs.isNotEmpty ||
        report.rediscoveredSongs.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _countTag(
              '首次听到 ${report.firstListens.length}',
              _emeraldLight,
            ),
            _countTag(
              '反复聆听 ${report.repeatedSongs.length}',
              _violetLight,
            ),
            _countTag(
              '久别重逢 ${report.rediscoveredSongs.length}',
              report.rediscoveredSongs.isEmpty ? Colors.white54 : _amberLight,
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (!hasAny || report.firstListens.isNotEmpty) ...[
          _section(
            '首次听到 · ${report.firstListens.length} 首',
            _noteRows(
              report.firstListens,
              sectionKey: 'first',
              hideRepeatedTodayNote: sameToday,
            ),
            subtitle: sameToday ? '今日首次相遇 · ${_date(_clockDate())}' : null,
            trailingAction: report.firstListens.length > 10 &&
                    _expandedDiscovery.contains('first')
                ? _collapseHeaderButton(
                    () => setState(() => _expandedDiscovery.remove('first')),
                  )
                : null,
          ),
          const SizedBox(height: 12),
        ],
        if (!hasAny || report.repeatedSongs.isNotEmpty) ...[
          _section(
            '反复聆听 · ${report.repeatedSongs.length} 首',
            _noteRows(report.repeatedSongs, sectionKey: 'repeated'),
            subtitle: report.repeatedSongs.isNotEmpty ? '有效播放 ≥ 2 次' : null,
            trailingAction: report.repeatedSongs.length > 10 &&
                    _expandedDiscovery.contains('repeated')
                ? _collapseHeaderButton(
                    () => setState(() => _expandedDiscovery.remove('repeated')),
                  )
                : null,
          ),
          const SizedBox(height: 12),
        ],
        if (report.rediscoveredSongs.isNotEmpty)
          _section(
            '久别重逢 · ${report.rediscoveredSongs.length} 首',
            _noteRows(report.rediscoveredSongs, sectionKey: 'rediscovered'),
            trailingAction: report.rediscoveredSongs.length > 10 &&
                    _expandedDiscovery.contains('rediscovered')
                ? _collapseHeaderButton(
                    () => setState(
                      () => _expandedDiscovery.remove('rediscovered'),
                    ),
                  )
                : null,
          )
        else
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
            ),
            child: const Text(
              '久别重逢 · 0 首：当一首歌在相隔至少 7 天后再次被你听起，它会出现在这里。',
              style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.45),
            ),
          ),
      ],
    );
  }

  DateTime _clockDate() => DateTime.now();

  Widget _countTag(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: color.withValues(alpha: 0.28)),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: color,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _habits(ListeningReport report) {
    final detailed = _hasDetailedHistory(report);
    final completionRate = report.plays > 0
        ? (report.completedPlays / report.plays).clamp(0.0, 1.0)
        : null;
    final tiles = [
      (
        label: '自然播完',
        value: '${report.completedPlays} 次',
        icon: Icons.check_circle_outline_rounded,
        color: _emeraldLight,
      ),
      (
        label: '最长连续听歌',
        value: _duration(report.longestSessionMs),
        icon: Icons.timer_outlined,
        color: _cyanLight,
      ),
      (
        label: '单曲循环重播',
        value: '${report.singleRepeats} 次',
        icon: Icons.repeat_one_rounded,
        color: _violetLight,
      ),
      (
        label: '10 秒内手动切歌',
        value: '${report.quickSkips} 次',
        icon: Icons.skip_next_rounded,
        color: _amberLight,
      ),
    ];
    return _section(
      '播放习惯',
      !detailed
          ? const Text('暂无播放习惯明细', style: TextStyle(color: Colors.white54))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (completionRate != null) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          '自然完播率',
                          style: TextStyle(color: Colors.white70, fontSize: 12.5),
                        ),
                      ),
                      Text(
                        '${(completionRate * 100).toStringAsFixed(1)}%',
                        style: const TextStyle(
                          color: _emeraldLight,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _ProgressBar(
                    value: completionRate,
                    height: 5,
                    color: _emeraldLight,
                  ),
                  const SizedBox(height: 14),
                ],
                LayoutBuilder(
                  builder: (context, constraints) {
                    final largeText =
                        MediaQuery.textScalerOf(context).scale(12) > 18;
                    final cols =
                        largeText || constraints.maxWidth < 290 ? 1 : 2;
                    const spacing = 10.0;
                    final tileW =
                        (constraints.maxWidth - spacing * (cols - 1)) / cols;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: [
                        for (final tile in tiles)
                          Container(
                            width: tileW,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: _surfaceElevated,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.05),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 5,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Icon(
                                      tile.icon,
                                      size: 14,
                                      color: tile.color,
                                    ),
                                    Text(
                                      tile.label,
                                      style: TextStyle(
                                        color: tile.color,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  tile.value,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    '快速切歌仅计手动按上一首或下一首且实际听歌不足 10 秒的播放；连续听歌合并间隔不超过 10 分钟的片段，暂停时间不计入。',
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 11.5,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _qualityChoices(List<ListeningRank> values) {
    final groups = <String, List<ListeningRank>>{};
    for (final row in values.where((row) => row.listenedMs > 0)) {
      groups.putIfAbsent(row.label, () => []).add(row);
    }
    final totals = {
      for (final group in groups.entries)
        group.key: group.value.fold<int>(
          0,
          (sum, item) => sum + item.listenedMs,
        ),
    };
    return _section(
      '选择音质与实际规格',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (groups.isEmpty)
            const Text('暂无选择音质明细', style: TextStyle(color: Colors.white54)),
          for (var gIdx = 0; gIdx < groups.length; gIdx++) ...[
            if (gIdx > 0) const Divider(color: Colors.white12, height: 26),
            Builder(
              builder: (context) {
                final entry = groups.entries.elementAt(gIdx);
                final total = totals[entry.key]!;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Text(
                          '选择：${_friendlyQualityLabel(entry.key)}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                          ),
                        ),
                        Text(
                          _preciseDuration(total),
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: SizedBox(
                        height: 8,
                        child: Row(
                          children: [
                            for (final row in entry.value)
                              Expanded(
                                flex: math.max(1, row.listenedMs),
                                child: Container(
                                  margin: const EdgeInsets.only(right: 1.5),
                                  color: _qualityColor(row.detail),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    for (final row in entry.value) ...[
                      const SizedBox(height: 10),
                      Builder(
                        builder: (context) {
                          final largeText =
                              MediaQuery.textScalerOf(context).scale(12) > 18;
                          final name = row.detail.isEmpty ? '未知规格' : row.detail;
                          final stat =
                              '${_preciseDuration(row.listenedMs)} · ${(row.listenedMs / total * 100).toStringAsFixed(1)}%';
                          if (largeText) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name,
                                  style: const TextStyle(color: Colors.white70),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  stat,
                                  style: const TextStyle(
                                    color: _accent,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: _qualityColor(row.detail),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  name,
                                  style: const TextStyle(color: Colors.white70),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  stat,
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    color: _accent,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        ],
      ),
      subtitle: '仅统计在线与缓存请求档位',
    );
  }

  Widget _trend(List<ListeningDay> days) {
    final data = _bucketDays(days);
    final maximum = data.fold<int>(
      1,
      (value, day) => math.max(value, day.listenedMs),
    );
    final bucketed = data.length != days.length;
    final selectedIdx =
        _selectedTrendIndex != null && _selectedTrendIndex! < data.length
        ? _selectedTrendIndex
        : null;
    final selectedDay = selectedIdx != null ? data[selectedIdx] : null;
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '每日趋势',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Text(
                bucketed
                    ? (days.length > 180 ? '累计按月聚合' : '累计按周聚合')
                    : '点按柱条查看',
                style: const TextStyle(color: Colors.white54, fontSize: 11.5),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (data.isEmpty)
            const Text('暂无每日数据', style: TextStyle(color: Colors.white54))
          else ...[
            LayoutBuilder(
              builder: (context, constraints) {
                final width = math.max(
                  46.0,
                  constraints.maxWidth / data.length,
                );
                return SizedBox(
                  height: 138 + MediaQuery.textScalerOf(context).scale(16),
                  child: ListView.builder(
                    controller: _trendScrollController,
                    scrollDirection: Axis.horizontal,
                    itemExtent: width,
                    itemCount: data.length,
                    itemBuilder: (_, index) {
                      final day = data[index];
                      final isSelected = selectedIdx == index;
                      final description =
                          '${_date(day.date)}${bucketed ? ' 起' : ''}，${_duration(day.listenedMs)}，${day.plays} 次有效播放';
                      return Semantics(
                        label: description,
                        child: ExcludeSemantics(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () =>
                                setState(() => _selectedTrendIndex = index),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                if (day.listenedMs > 0)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(
                                      _shortTrendLabel(day.listenedMs),
                                      maxLines: 1,
                                      style: TextStyle(
                                        color: isSelected
                                            ? _cyanLight
                                            : Colors.white38,
                                        fontSize: 9.5,
                                        fontWeight: isSelected
                                            ? FontWeight.bold
                                            : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  width: 20,
                                  height: math
                                      .max(4, 96 * day.listenedMs / maximum)
                                      .toDouble(),
                                  decoration: BoxDecoration(
                                    color: day.listenedMs == 0
                                        ? Colors.white12
                                        : (isSelected ? _cyanLight : _accent),
                                    borderRadius: BorderRadius.circular(5),
                                    border: isSelected
                                        ? Border.all(
                                            color: Colors.white,
                                            width: 1.5,
                                          )
                                        : null,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  '${day.date.month}/${day.date.day}',
                                  maxLines: 1,
                                  style: TextStyle(
                                    color: isSelected
                                        ? Colors.white
                                        : Colors.white54,
                                    fontSize: 11,
                                    fontWeight: isSelected
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
            if (selectedDay != null) ...[
              const Divider(color: Colors.white10, height: 18),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                    '${_date(selectedDay.date)}${bucketed ? ' 起' : ''}',
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                  Text(
                    '${_duration(selectedDay.listenedMs)} · ${selectedDay.plays} 次有效播放',
                    style: const TextStyle(
                      color: _cyanLight,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  List<ListeningDay> _bucketDays(List<ListeningDay> days) {
    if (_period != ListeningPeriod.allTime || days.length <= 60) return days;
    final monthly = days.length > 180;
    final buckets = <DateTime, List<int>>{};
    for (final day in days) {
      final key = monthly
          ? DateTime(day.date.year, day.date.month)
          : DateTime(
              day.date.year,
              day.date.month,
              day.date.day - day.date.weekday + 1,
            );
      final bucket = buckets[key] ??= <int>[0, 0];
      bucket[0] += day.listenedMs;
      bucket[1] += day.plays;
    }
    final keys = buckets.keys.toList()..sort();
    return [
      for (final key in keys)
        ListeningDay(
          date: key,
          listenedMs: buckets[key]![0],
          plays: buckets[key]![1],
        ),
    ];
  }

  Widget _ranking(ListeningReport report) {
    final values = switch (_rankGroup) {
      _RankGroup.songs => report.songs,
      _RankGroup.artists => report.artists,
      _RankGroup.albums => report.albums,
      _RankGroup.playlists => report.playlists,
    };
    final limit = _showAllRankings ? values.length : math.min(10, values.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _chips(
          {for (final group in _RankGroup.values) group: group.label},
          selected: _rankGroup,
          onSelect: (group) => setState(() {
            _rankGroup = group;
            _showAllRankings = false;
          }),
        ),
        const SizedBox(height: 8),
        _chips(
          const {false: '按时长', true: '按次数'},
          selected: _byPlays,
          onSelect: (value) => setState(() => _byPlays = value),
          selectedColor: const Color(0xFF4F46E5),
        ),
        const SizedBox(height: 12),
        _section(
          '${_rankGroup.label} · 前 ${values.isEmpty ? 10 : math.max(10, limit)} 名',
          _rankRows(values, limit: limit),
          subtitle: _rankGroup == _RankGroup.songs && values.isNotEmpty
              ? '点按歌曲直接播放'
              : null,
          trailingAction: values.length > 10 && _showAllRankings
              ? _collapseHeaderButton(
                  () => setState(() => _showAllRankings = false),
                )
              : null,
        ),
      ],
    );
  }

  Widget _rankRows(List<ListeningRank> values, {required int limit}) {
    final sorted = List<ListeningRank>.of(values)
      ..sort((a, b) {
        final comparison = _byPlays
            ? b.plays.compareTo(a.plays)
            : b.listenedMs.compareTo(a.listenedMs);
        if (comparison != 0) return comparison;
        return a.label.compareTo(b.label);
      });
    var topMs = 0;
    var topPlays = 0;
    for (final row in sorted) {
      if (row.listenedMs > topMs) topMs = row.listenedMs;
      if (row.plays > topPlays) topPlays = row.plays;
    }
    final isSongGroup = _rankGroup == _RankGroup.songs;
    final visibleCount = math.min(limit, sorted.length);
    return StreamBuilder<Song?>(
      stream: _currentSongStream,
      initialData: _initialCurrentSong,
      builder: (context, currentSnap) {
        final currentKey = currentSnap.data?.key;
        final largeText = MediaQuery.textScalerOf(context).scale(12) > 20;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (sorted.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text('暂无排行', style: TextStyle(color: Colors.white54)),
              ),
            for (var index = 0; index < visibleCount; index++) ...[
              if (index > 0)
                const Divider(
                  height: 1,
                  color: Colors.white10,
                ),
              _buildRankRowItem(
                row: sorted[index],
                index: index,
                topMs: topMs,
                topPlays: topPlays,
                isSongGroup: isSongGroup,
                isCurrent:
                    isSongGroup &&
                    currentKey != null &&
                    sorted[index].songKey == currentKey,
                largeText: largeText,
              ),
            ],
            if (sorted.length > 10)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Center(
                  child: TextButton.icon(
                    onPressed: () =>
                        setState(() => _showAllRankings = !_showAllRankings),
                    icon: Icon(
                      _showAllRankings
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _showAllRankings
                          ? '收起（仅显示前 10 项）'
                          : '展开全部 (${sorted.length} 项)',
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildRankRowItem({
    required ListeningRank row,
    required int index,
    required int topMs,
    required int topPlays,
    required bool isSongGroup,
    required bool isCurrent,
    required bool largeText,
  }) {
    final playable = isSongGroup && _resolveSong(row) != null;
    final cover = _resolveCover(row);
    final progress = _byPlays
        ? (topPlays == 0 ? 0.0 : row.plays / topPlays)
        : (topMs == 0 ? 0.0 : row.listenedMs / topMs);
    final primaryStat = _byPlays
        ? '${row.plays} 次'
        : _preciseDuration(row.listenedMs);
    final secondaryStat = _byPlays
        ? _compactDuration(row.listenedMs)
        : '${row.plays} 次';
    final barColor = index == 0 ? _amberLight : _accent;
    return Material(
      color: isCurrent
          ? _primary.withValues(alpha: 0.14)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: playable ? () => _playRankSong(row) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _RankBadge(rank: index + 1),
              const SizedBox(width: 8),
              _ArtworkBadge(
                label: row.label,
                coverUrl: cover,
                size: 40,
                circular: _rankGroup == _RankGroup.artists,
                isPlaying: isCurrent,
                colorIndex: row.label.hashCode.abs(),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (largeText) ...[
                      Text(
                        row.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isCurrent ? _accent : Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Wrap(
                        spacing: 6,
                        runSpacing: 2,
                        children: [
                          Text(
                            primaryStat,
                            style: TextStyle(
                              color: index == 0 ? _amberLight : _accent,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '· $secondaryStat',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                      if (row.detail.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            row.detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                        ),
                    ] else ...[
                      Row(
                        children: [
                          Expanded(
                            child: _AutoScrollText(
                              row.label,
                              style: TextStyle(
                                color: isCurrent ? _accent : Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            primaryStat,
                            style: TextStyle(
                              color: index == 0 ? _amberLight : _accent,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: row.detail.isNotEmpty
                                  ? _AutoScrollText(
                                      row.detail,
                                      style: const TextStyle(
                                        color: Colors.white54,
                                        fontSize: 12,
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              secondaryStat,
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    _ProgressBar(
                      value: progress,
                      height: 3.5,
                      color: barColor,
                    ),
                  ],
                ),
              ),
              if (playable) ...[
                const SizedBox(width: 8),
                const _PlayPillButton(size: 26),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _noteRows(
    List<ListeningRank> values, {
    required String sectionKey,
    bool hideRepeatedTodayNote = false,
  }) {
    final expanded = _expandedDiscovery.contains(sectionKey);
    final limit = expanded ? values.length : math.min(10, values.length);
    return StreamBuilder<Song?>(
      stream: _currentSongStream,
      initialData: _initialCurrentSong,
      builder: (context, currentSnap) {
        final currentKey = currentSnap.data?.key;
        final largeText = MediaQuery.textScalerOf(context).scale(12) > 20;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (values.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('暂无记录', style: TextStyle(color: Colors.white54)),
              ),
            for (var i = 0; i < limit; i++) ...[
              if (i > 0) const Divider(height: 1, color: Colors.white10),
              _buildDiscoveryRow(
                row: values[i],
                index: i,
                isCurrent:
                    currentKey != null && values[i].songKey == currentKey,
                largeText: largeText,
                hideRepeatedTodayNote: hideRepeatedTodayNote,
              ),
            ],
            if (values.length > 10)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Center(
                  child: TextButton.icon(
                    onPressed: () => setState(() {
                      if (expanded) {
                        _expandedDiscovery.remove(sectionKey);
                      } else {
                        _expandedDiscovery.add(sectionKey);
                      }
                    }),
                    icon: Icon(
                      expanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                    ),
                    label: Text(
                      expanded
                          ? '收起（仅显示前 10 首）'
                          : '展开全部 (${values.length} 首)',
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildDiscoveryRow({
    required ListeningRank row,
    required int index,
    required bool isCurrent,
    required bool largeText,
    required bool hideRepeatedTodayNote,
  }) {
    final playable = _resolveSong(row) != null;
    final cover = _resolveCover(row);
    final badgeText = hideRepeatedTodayNote
        ? _preciseDuration(row.listenedMs)
        : row.note;
    return Material(
      color: isCurrent
          ? _primary.withValues(alpha: 0.14)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: playable ? () => _playRankSong(row) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
          child: Row(
            children: [
              _ArtworkBadge(
                label: row.label,
                coverUrl: cover,
                size: 38,
                isPlaying: isCurrent,
                colorIndex: row.label.hashCode.abs(),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (largeText) ...[
                      Text(
                        row.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (badgeText.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          badgeText,
                          style: const TextStyle(color: _accent, fontSize: 12),
                        ),
                      ],
                    ] else
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              row.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (badgeText.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: _accent.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                badgeText,
                                style: const TextStyle(
                                  color: _accent,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    if (row.detail.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          hideRepeatedTodayNote
                              ? row.detail
                              : '${row.detail} · ${_preciseDuration(row.listenedMs)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (playable) ...[
                const SizedBox(width: 8),
                const _PlayPillButton(size: 26),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _stackedDistribution(
    String title,
    String caption,
    List<ListeningRank> values, {
    required Color Function(String) colorFor,
    String Function(String)? labelFor,
    bool preciseDuration = false,
  }) {
    final active = values.where((row) => row.listenedMs > 0).toList()
      ..sort((a, b) => b.listenedMs.compareTo(a.listenedMs));
    final total = active.fold<int>(0, (value, row) => value + row.listenedMs);
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                caption,
                style: const TextStyle(color: Colors.white54, fontSize: 11.5),
              ),
            ],
          ),
          if (total == 0)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: Text('暂无分布数据', style: TextStyle(color: Colors.white54)),
            )
          else ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: 11,
                child: Row(
                  children: [
                    for (var i = 0; i < active.length; i++)
                      Expanded(
                        flex: math.max(1, active[i].listenedMs),
                        child: Container(
                          margin: EdgeInsets.only(
                            right: i == active.length - 1 ? 0 : 2,
                          ),
                          color: colorFor(active[i].label),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            for (final row in active)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Builder(
                  builder: (context) {
                    final largeText =
                        MediaQuery.textScalerOf(context).scale(12) > 18;
                    final label = labelFor != null
                        ? labelFor(row.label)
                        : row.label;
                    final stat =
                        '${preciseDuration ? _preciseDuration(row.listenedMs) : _duration(row.listenedMs)} · ${(row.listenedMs / total * 100).toStringAsFixed(1)}%';
                    if (largeText) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            stat,
                            style: TextStyle(
                              color: colorFor(row.label),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: colorFor(row.label),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            label,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            stat,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              color: colorFor(row.label),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _AutoScrollText extends StatefulWidget {
  const _AutoScrollText(
    this.text, {
    required this.style,
  });

  final String text;
  final TextStyle style;

  @override
  State<_AutoScrollText> createState() => _AutoScrollTextState();
}

class _AutoScrollTextState extends State<_AutoScrollText> {
  final ScrollController _controller = ScrollController();
  Timer? _timer;
  double _lastOverflow = 0;
  bool _loopActive = false;

  @override
  void didUpdateWidget(covariant _AutoScrollText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _resetCycle();
    }
  }

  @override
  void dispose() {
    _loopActive = false;
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _resetCycle() {
    _loopActive = false;
    _timer?.cancel();
    _timer = null;
    _lastOverflow = 0;
    if (_controller.hasClients && _controller.offset != 0) {
      _controller.jumpTo(0);
    }
  }

  void _ensureScrollScheduled(double overflow, bool tickerEnabled) {
    if (!tickerEnabled || overflow <= 1) {
      if (_loopActive) _resetCycle();
      return;
    }
    if (_loopActive && (overflow - _lastOverflow).abs() < 1) return;
    _resetCycle();
    _lastOverflow = overflow;
    _loopActive = true;
    _schedulePauseAndAdvance();
  }

  void _schedulePauseAndAdvance() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1400), () async {
      if (!mounted || !_loopActive || !_controller.hasClients) return;
      final maxExtent = _controller.position.maxScrollExtent;
      if (maxExtent <= 1) {
        _resetCycle();
        return;
      }
      final forwardMs = ((maxExtent / 34) * 1000).round().clamp(1400, 6500);
      try {
        await _controller.animateTo(
          maxExtent,
          duration: Duration(milliseconds: forwardMs),
          curve: Curves.linear,
        );
      } catch (_) {
        return;
      }
      if (!mounted || !_loopActive) return;
      _timer = Timer(const Duration(milliseconds: 1200), () async {
        if (!mounted || !_loopActive || !_controller.hasClients) return;
        try {
          await _controller.animateTo(
            0,
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeOutCubic,
          );
        } catch (_) {
          return;
        }
        if (!mounted || !_loopActive) return;
        _schedulePauseAndAdvance();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        if (!maxWidth.isFinite || maxWidth <= 0) {
          return Text(
            widget.text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: widget.style,
          );
        }
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: widget.style),
          maxLines: 1,
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        )..layout();
        final overflow = painter.width - maxWidth;
        painter.dispose();
        if (overflow <= 0.5) {
          if (_loopActive) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _loopActive) _resetCycle();
            });
          }
          return Text(
            widget.text,
            maxLines: 1,
            style: widget.style,
          );
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _ensureScrollScheduled(overflow + 14, tickerEnabled);
        });
        return SizedBox(
          width: maxWidth,
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [Colors.white, Colors.white, Colors.transparent],
              stops: [0.0, 0.92, 1.0],
            ).createShader(bounds),
            child: SingleChildScrollView(
              controller: _controller,
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              child: Padding(
                padding: const EdgeInsets.only(right: 14),
                child: Text(
                  widget.text,
                  maxLines: 1,
                  softWrap: false,
                  style: widget.style,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RankBadge extends StatelessWidget {
  const _RankBadge({required this.rank});

  final int rank;

  @override
  Widget build(BuildContext context) {
    final text = '$rank'.padLeft(2, '0');
    final gradient = switch (rank) {
      1 => const [Color(0xFFF59E0B), Color(0xFFD97706)],
      2 => const [Color(0xFF94A3B8), Color(0xFF64748B)],
      3 => const [Color(0xFFB45309), Color(0xFF78350F)],
      _ => null,
    };
    return Container(
      width: 26,
      height: 22,
      alignment: Alignment.center,
      decoration: gradient == null
          ? null
          : BoxDecoration(
              gradient: LinearGradient(colors: gradient),
              borderRadius: BorderRadius.circular(6),
            ),
      child: Text(
        text,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          color: gradient == null ? Colors.white38 : Colors.white,
          fontSize: gradient == null ? 12.5 : 11.5,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

class _ArtworkBadge extends StatelessWidget {
  const _ArtworkBadge({
    required this.label,
    required this.coverUrl,
    required this.size,
    this.circular = false,
    this.isPlaying = false,
    this.colorIndex = 0,
  });

  final String label;
  final String coverUrl;
  final double size;
  final bool circular;
  final bool isPlaying;
  final int colorIndex;

  @override
  Widget build(BuildContext context) {
    final colors = _coverGradients[colorIndex % _coverGradients.length];
    final initial = label.trim().isEmpty
        ? '♪'
        : String.fromCharCode(label.trim().runes.first);
    final placeholder = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: Text(
        initial,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.42,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
    final inner = Stack(
      alignment: Alignment.center,
      children: [
        SizedBox(
          width: size,
          height: size,
          child: coverUrl.isNotEmpty
              ? Image.network(
                  coverUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => placeholder,
                )
              : placeholder,
        ),
        if (isPlaying)
          Container(
            width: size,
            height: size,
            color: Colors.black54,
            child: const Icon(
              Icons.equalizer_rounded,
              color: _accent,
              size: 20,
            ),
          ),
      ],
    );
    return circular
        ? ClipOval(child: inner)
        : ClipRRect(
            borderRadius: BorderRadius.circular(size * 0.22),
            child: inner,
          );
  }
}

class _MiniCoverStack extends StatelessWidget {
  const _MiniCoverStack({required this.items});

  final List<({String label, String coverUrl, int colorIndex})> items;

  @override
  Widget build(BuildContext context) {
    const size = 24.0;
    const overlap = 16.0;
    return SizedBox(
      width: size + overlap * (items.length - 1),
      height: size,
      child: Stack(
        children: [
          for (var i = 0; i < items.length; i++)
            Positioned(
              left: i * overlap,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: _surface, width: 1.5),
                ),
                child: _ArtworkBadge(
                  label: items[i].label,
                  coverUrl: items[i].coverUrl,
                  size: size - 3,
                  colorIndex: items[i].colorIndex,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PlayPillButton extends StatelessWidget {
  const _PlayPillButton({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: _primary.withValues(alpha: 0.24),
      border: Border.all(color: _accent.withValues(alpha: 0.45)),
    ),
    child: Icon(
      Icons.play_arrow_rounded,
      color: Colors.white,
      size: size * 0.62,
    ),
  );
}

class _MiniStackedBar extends StatelessWidget {
  const _MiniStackedBar({required this.values, required this.colorFor});

  final List<ListeningRank> values;
  final Color Function(String) colorFor;

  @override
  Widget build(BuildContext context) {
    final active = values.where((v) => v.listenedMs > 0).toList();
    if (active.isEmpty) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 4.5,
        child: Row(
          children: [
            for (var i = 0; i < active.length; i++)
              Expanded(
                flex: math.max(1, active[i].listenedMs),
                child: Container(
                  margin: EdgeInsets.only(right: i == active.length - 1 ? 0 : 1.5),
                  color: colorFor(active[i].label),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HourTopRow extends StatelessWidget {
  const _HourTopRow({
    required this.rank,
    required this.maxMs,
    required this.isPeak,
  });

  final ListeningRank rank;
  final int maxMs;
  final bool isPeak;

  @override
  Widget build(BuildContext context) {
    final ratio = maxMs <= 0 ? 0.0 : (rank.listenedMs / maxMs).clamp(0.0, 1.0);
    return Row(
      children: [
        SizedBox(
          width: 90,
          child: Text(
            rank.label,
            style: TextStyle(
              color: isPeak ? Colors.white : Colors.white70,
              fontSize: 12.5,
              fontWeight: isPeak ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ),
        Expanded(
          child: _ProgressBar(
            value: ratio,
            height: 6,
            color: isPeak ? _cyanLight : _accent,
          ),
        ),
        const SizedBox(width: 10),
        Text(
          _compactDuration(rank.listenedMs),
          style: TextStyle(
            color: isPeak ? _cyanLight : _accent,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({
    required this.value,
    required this.height,
    required this.color,
  });

  final double value;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final clamped = value.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: height,
        width: double.infinity,
        color: Colors.white10,
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: clamped,
          heightFactor: 1,
          child: Container(color: color),
        ),
      ),
    );
  }
}

List<ListeningRank> _sortedHours(List<ListeningRank> hours) =>
    List<ListeningRank>.of(hours)
      ..sort((a, b) => b.listenedMs.compareTo(a.listenedMs));

IconData _viewIcon(_ReportView view) => switch (view) {
  _ReportView.overview => Icons.graphic_eq_rounded,
  _ReportView.rankings => Icons.leaderboard_rounded,
  _ReportView.discovery => Icons.explore_rounded,
  _ReportView.habits => Icons.access_time_rounded,
  _ReportView.audio => Icons.headphones_rounded,
};

Color _viewAccent(_ReportView view) => switch (view) {
  _ReportView.overview => _accent,
  _ReportView.rankings => _amberLight,
  _ReportView.discovery => _emeraldLight,
  _ReportView.habits => _accent,
  _ReportView.audio => _cyanLight,
};

Color _sourceColor(String label) {
  if (label.contains('下载') || label.contains('本地')) return _emeraldLight;
  if (label.contains('缓存')) return _cyanLight;
  if (label.contains('网络')) return _accent;
  return Colors.white38;
}

Color _qualityColor(String label) {
  final lower = label.toLowerCase();
  if (lower.contains('hi-res') ||
      lower.contains('母带') ||
      lower.contains('flac') ||
      lower.contains('wav') ||
      lower.contains('无损')) {
    return _amberLight;
  }
  if (lower.contains('320')) return _cyanLight;
  if (lower.contains('256') || lower.contains('192') || lower.contains('aac')) {
    return _accent;
  }
  if (lower.contains('128') || lower.contains('标准')) return _violetLight;
  return Colors.white38;
}

String _friendlyQualityLabel(String raw) {
  final lower = raw.trim().toLowerCase();
  if (lower == 'flac') return 'FLAC 无损';
  if (lower == '320k') return '320k 极高';
  if (lower == '256k') return '256k 高品';
  if (lower == '128k') return '128k 标准';
  return raw;
}

Widget _personaPill(String label) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
  decoration: BoxDecoration(
    color: _emerald.withValues(alpha: 0.16),
    borderRadius: BorderRadius.circular(999),
    border: Border.all(color: _emerald.withValues(alpha: 0.35)),
  ),
  child: Text(
    label,
    style: const TextStyle(
      color: _emeraldLight,
      fontSize: 11,
      fontWeight: FontWeight.w600,
    ),
  ),
);

String _listeningPersona(ListeningReport report) {
  final losslessMs = report.qualities
      .where(
        (q) =>
            q.label.toLowerCase().contains('flac') ||
            q.label.contains('无损'),
      )
      .fold<int>(0, (sum, q) => sum + q.listenedMs);
  final peakHour = _sortedHours(report.hours).firstOrNull;
  final hourNum = peakHour == null
      ? -1
      : int.tryParse(peakHour.label.split(':').first) ?? -1;
  if (hourNum >= 23 || (hourNum >= 0 && hourNum < 5)) return '深夜沉浸派';
  if (report.singleRepeats >= 3) return '单曲循环控';
  if (report.plays >= 4 &&
      report.quickSkips == 0 &&
      report.completedPlays * 2 >= report.plays) {
    return '全曲沉浸派';
  }
  if (report.listenedMs > 0 && losslessMs * 2 >= report.listenedMs) {
    return '无损发烧友';
  }
  if (report.songCount >= 15) return '曲库探索家';
  return '音乐同行中';
}

String _storyLine(ListeningReport report) {
  final artist = report.artists.firstOrNull;
  final song = report.songs.firstOrNull;
  final peakHour = _sortedHours(report.hours).firstOrNull;
  if (artist == null && song == null) return '';
  final parts = <String>[
    if (artist != null) '偏爱 ${artist.label}',
    if (peakHour != null) '常在 ${peakHour.label} 聆听',
    if (song != null) '单曲循环最多是《${song.label}》',
  ];
  return parts.join('，');
}

String _periodTitle(ListeningPeriod period) => switch (period) {
  ListeningPeriod.today => '今日',
  ListeningPeriod.week => '本周',
  ListeningPeriod.month => '本月',
  ListeningPeriod.allTime => '累计',
};

String _periodRangeBadge(ListeningPeriod period) => switch (period) {
  ListeningPeriod.today => '今日',
  ListeningPeriod.week => '本周',
  ListeningPeriod.month => '本月',
  ListeningPeriod.allTime => '累计',
};

String _periodRangeLabel(ListeningPeriod period, ListeningReport report) {
  if (report.days.isEmpty) return _periodTitle(period);
  final first = report.days.first.date;
  final last = report.days.last.date;
  if (period == ListeningPeriod.today) {
    return '${_date(last)} · 今日实时足迹';
  }
  return '${first.month}/${first.day} – ${last.month}/${last.day} · 共 ${report.days.length} 天';
}

String _date(DateTime date) => '${date.year}/${date.month}/${date.day}';

bool _hasDetailedHistory(ListeningReport report) {
  final since = report.detailedSince;
  if (since == null) return false;
  final firstDay = DateTime(since.year, since.month, since.day);
  return report.days.any((day) => !day.date.isBefore(firstDay));
}

String _smartChange(
  int current,
  int previous, {
  required bool isDuration,
}) {
  if (previous == 0) return current == 0 ? '持平' : '上期为零';
  final percent = (current - previous) / previous * 100;
  if (percent == 0) return '持平';
  if (percent.abs() < 0.05) return '基本持平';
  if (percent > 300) {
    final diff = current - previous;
    if (isDuration) {
      return '+${_compactDuration(diff)}（大幅提升）';
    }
    return '+$diff 次（大幅提升）';
  }
  return '${percent > 0 ? '+' : ''}${percent.toStringAsFixed(1)}%';
}

String _shortTrendLabel(int milliseconds) {
  final minutes = milliseconds ~/ 60000;
  if (minutes >= 60) return '${(minutes / 60).toStringAsFixed(1)}h';
  if (minutes > 0) return '${minutes}m';
  return '<1m';
}

String _compactDuration(int milliseconds) {
  if (milliseconds <= 0) return '0秒';
  final duration = Duration(milliseconds: milliseconds);
  if (duration.inHours > 0) {
    return '${duration.inHours}h${duration.inMinutes % 60}m';
  }
  if (duration.inMinutes > 0) return '${duration.inMinutes}分钟';
  if (duration.inSeconds > 0) return '${duration.inSeconds}秒';
  return '不足1秒';
}

String _preciseDuration(int milliseconds) {
  if (milliseconds <= 0) return '0 秒';
  final duration = Duration(milliseconds: milliseconds);
  if (duration.inHours > 0) {
    return '${duration.inHours} 小时 ${duration.inMinutes % 60} 分钟';
  }
  if (duration.inMinutes > 0) {
    final sec = duration.inSeconds % 60;
    return sec == 0
        ? '${duration.inMinutes} 分钟'
        : '${duration.inMinutes}分${sec.toString().padLeft(2, '0')}秒';
  }
  if (duration.inSeconds > 0) return '${duration.inSeconds} 秒';
  return '不足 1 秒';
}

String _duration(int milliseconds) {
  if (milliseconds <= 0) return '0 秒';
  final duration = Duration(milliseconds: milliseconds);
  if (duration.inHours > 0) {
    return '${duration.inHours} 小时 ${duration.inMinutes % 60} 分钟';
  }
  if (duration.inMinutes > 0) return '${duration.inMinutes} 分钟';
  if (duration.inSeconds > 0) return '${duration.inSeconds} 秒';
  return '不足 1 秒';
}
