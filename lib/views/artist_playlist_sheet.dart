import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/playlist.dart';
import '../models/song.dart';
import '../services/artist_playlist_planner.dart';
import '../services/database_service.dart';

const _sheetSurface = Color(0xFF131A29);
const _cardSurface = Color(0xFF192236);
const _primary = Color(0xFF6366F1);
const _accent = Color(0xFF818CF8);
const _cyan = Color(0xFF06B6D4);
const _cyanLight = Color(0xFF22D3EE);
const _emerald = Color(0xFF10B981);
const _emeraldLight = Color(0xFF34D399);
const _amber = Color(0xFFF59E0B);
const _amberLight = Color(0xFFFBBF24);

const _avatarGradients = <List<Color>>[
  [Color(0xFF6366F1), Color(0xFF06B6D4)],
  [Color(0xFF10B981), Color(0xFF0284C7)],
  [Color(0xFFF59E0B), Color(0xFFEF4444)],
  [Color(0xFF8B5CF6), Color(0xFFEC4899)],
  [Color(0xFF3B82F6), Color(0xFF6366F1)],
];

class ArtistPlaylistSheet extends StatefulWidget {
  const ArtistPlaylistSheet({
    super.key,
    this.database,
    this.isFileAvailable,
  });

  final DatabaseService? database;
  final bool Function(Song song)? isFileAvailable;

  static Future<ArtistApplySummary?> show(
    BuildContext context, {
    DatabaseService? database,
    bool Function(Song song)? isFileAvailable,
  }) => showModalBottomSheet<ArtistApplySummary>(
    context: context,
    isScrollControlled: true,
    backgroundColor: _sheetSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => ArtistPlaylistSheet(
      database: database,
      isFileAvailable: isFileAvailable,
    ),
  );

  @override
  State<ArtistPlaylistSheet> createState() => _ArtistPlaylistSheetState();
}

class _ArtistPlaylistSheetState extends State<ArtistPlaylistSheet> {
  static const String _newPlaylistToken = '__create_new__';

  late final DatabaseService _db = widget.database ?? DatabaseService();
  ArtistClassifyOptions _options = const ArtistClassifyOptions();
  late ArtistPlanningResult _result;

  final Map<String, bool> _checked = {};
  final Map<String, String> _selectedTargets = {};
  final Set<String> _expandedArtists = {};
  late final TextEditingController _thresholdController;
  late final FocusNode _thresholdFocusNode;
  bool _rulesExpanded = true;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _thresholdController = TextEditingController(
      text: '${_options.minSongsPerArtist}',
    );
    _thresholdFocusNode = FocusNode()
      ..addListener(_handleThresholdFocusChange);
    _recompute(resetSelections: true);
  }

  @override
  void dispose() {
    _thresholdFocusNode.removeListener(_handleThresholdFocusChange);
    _thresholdFocusNode.dispose();
    _thresholdController.dispose();
    super.dispose();
  }

  void _handleThresholdFocusChange() {
    if (_thresholdFocusNode.hasFocus) return;
    final parsed = int.tryParse(_thresholdController.text.trim());
    if (parsed == null || parsed < 1) {
      final restored = '${_options.minSongsPerArtist}';
      _thresholdController.value = TextEditingValue(
        text: restored,
        selection: TextSelection.collapsed(offset: restored.length),
      );
    } else if (parsed != _options.minSongsPerArtist) {
      _setMinSongsThreshold(parsed);
    }
  }

  void _setMinSongsThreshold(int next, {bool syncText = true}) {
    final clamped = next.clamp(1, 999);
    if (syncText) {
      final text = '$clamped';
      _thresholdController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    if (clamped == _options.minSongsPerArtist) {
      setState(() {});
      return;
    }
    _updateOptions(_options.copyWith(minSongsPerArtist: clamped));
  }

  void _recompute({bool resetSelections = false}) {
    _result = ArtistPlaylistPlanner.plan(
      downloads: _db.downloads,
      existingPlaylists: _db.playlists,
      options: _options,
      isFileAvailable: widget.isFileAvailable,
    );
    if (resetSelections) {
      _checked.clear();
      _selectedTargets.clear();
    }
    final activeKeys = <String>{};
    for (final plan in _result.plans) {
      activeKeys.add(plan.artistKey);
      _checked.putIfAbsent(plan.artistKey, () => true);
      final currentTarget = _selectedTargets[plan.artistKey];
      final validTargetIds = plan.matchedPlaylists.map((p) => p.id).toSet();
      if (currentTarget == null ||
          (currentTarget != _newPlaylistToken &&
              !validTargetIds.contains(currentTarget))) {
        _selectedTargets[plan.artistKey] =
            plan.defaultTargetPlaylist?.id ?? _newPlaylistToken;
      }
    }
    _checked.removeWhere((k, _) => !activeKeys.contains(k));
    _selectedTargets.removeWhere((k, _) => !activeKeys.contains(k));
  }

  void _updateOptions(ArtistClassifyOptions next) {
    setState(() {
      _options = next;
      _recompute(resetSelections: true);
    });
  }

  CustomPlaylist? _resolvedTarget(ArtistPlaylistPlan plan) {
    final targetId = _selectedTargets[plan.artistKey];
    if (targetId == null || targetId == _newPlaylistToken) return null;
    for (final pl in plan.matchedPlaylists) {
      if (pl.id == targetId) return pl;
    }
    return null;
  }

  List<ArtistPlaylistApplyAction> _buildActions() {
    final actions = <ArtistPlaylistApplyAction>[];
    for (final plan in _result.plans) {
      if (_checked[plan.artistKey] != true) continue;
      final target = _resolvedTarget(plan);
      final toAdd = plan.resolveSongsToAdd(
        target,
        deduplicateCrossSource: _options.deduplicateCrossSource,
      );
      if (toAdd.isEmpty) continue;
      actions.add(
        ArtistPlaylistApplyAction(
          artistKey: plan.artistKey,
          playlistName: target?.name ?? plan.artistName,
          targetPlaylistId: target?.id,
          songs: toAdd,
        ),
      );
    }
    return actions;
  }

  Future<void> _confirmApply() async {
    final actions = _buildActions();
    if (actions.isEmpty || _applying) return;
    setState(() => _applying = true);
    try {
      final summary = await _db.applyArtistPlaylistPlans(actions);
      if (!mounted) return;
      Navigator.pop(context, summary);
    } catch (error) {
      if (!mounted) return;
      setState(() => _applying = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('归类写入失败：$error')),
      );
    }
  }

  String _skippedSummaryText() {
    final parts = <String>[];
    if (_result.skippedInPlaylistCount > 0) {
      parts.add('已在歌单 ${_result.skippedInPlaylistCount} 首');
    }
    if (_result.belowThresholdSongCount > 0) {
      parts.add('不足门槛 ${_result.belowThresholdSongCount} 首（${_result.belowThresholdArtistCount} 位）');
    }
    if (_result.deduplicatedCount > 0) {
      parts.add('跨源同曲去重 ${_result.deduplicatedCount} 首');
    }
    if (_result.skippedBilibiliCount > 0) {
      parts.add('B站UP主 ${_result.skippedBilibiliCount} 首');
    }
    if (_result.skippedInstrumentalCount > 0) {
      parts.add('纯伴奏 ${_result.skippedInstrumentalCount} 首');
    }
    if (_result.skippedGenericArtistCount > 0) {
      parts.add('群星/未知歌手 ${_result.skippedGenericArtistCount} 首');
    }
    if (_result.missingFilesCount > 0) {
      parts.add('缺失文件 ${_result.missingFilesCount} 首');
    }
    if (parts.isEmpty) return '';
    return '未纳入统计：${parts.join(' · ')}';
  }

  @override
  Widget build(BuildContext context) {
    final actions = _buildActions();
    final selectedGroups = actions.length;
    final totalToAdd = actions.fold<int>(0, (s, a) => s + a.songs.length);
    final newCount = actions.where((a) => a.targetPlaylistId == null).length;
    final updateCount = actions.length - newCount;
    final skippedText = _skippedSummaryText();
    final media = MediaQuery.of(context);
    final bottomInset = media.viewInsets.bottom;
    final availableHeight = math.max(240.0, media.size.height - bottomInset);
    final maxHeight = availableHeight * 0.88;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => _thresholdFocusNode.unfocus(),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          _primary.withValues(alpha: 0.28),
                          _cyan.withValues(alpha: 0.22),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.auto_awesome_mosaic_rounded,
                      color: _cyanLight,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '按歌手一键分类歌单',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '有效本地下载 ${_result.availableDownloads} 首 · 匹配 ${_result.plans.length} 位歌手',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: _applying ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: Colors.white54),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (!_result.unlocked) ...[
                Flexible(
                  child: SingleChildScrollView(child: _buildLockedState()),
                ),
              ] else ...[
                Flexible(
                  child: CustomScrollView(
                    shrinkWrap: true,
                    slivers: [
                      SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildRuleControls(),
                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                      if (_result.plans.isEmpty)
                        SliverToBoxAdapter(child: _buildEmptyPlans())
                      else ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    '预览将创建或补充的歌单',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                    ),
                                  ),
                                  onPressed: () {
                                    final allSelected =
                                        selectedGroups == _result.plans.length;
                                    setState(() {
                                      for (final plan in _result.plans) {
                                        _checked[plan.artistKey] = !allSelected;
                                      }
                                    });
                                  },
                                  child: Text(
                                    selectedGroups == _result.plans.length
                                        ? '全不选'
                                        : '全选',
                                    style: const TextStyle(
                                      color: _accent,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        SliverList.builder(
                          itemCount: _result.plans.length,
                          itemBuilder: (_, index) => Padding(
                            padding: EdgeInsets.only(
                              bottom: index == _result.plans.length - 1 ? 0 : 8,
                            ),
                            child: _buildPlanCard(_result.plans[index], index),
                          ),
                        ),
                      ],
                      if (skippedText.isNotEmpty)
                        SliverToBoxAdapter(
                          child: Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(top: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.03),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              skippedText,
                              style: const TextStyle(
                                color: Colors.white38,
                                fontSize: 11,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _primary,
                      disabledBackgroundColor: Colors.white10,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(double.infinity, 46),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: (selectedGroups == 0 || _applying)
                        ? null
                        : _confirmApply,
                    icon: _applying
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.playlist_add_check_rounded, size: 20),
                    label: Text(
                      selectedGroups == 0
                          ? '请选择至少 1 个歌手歌单'
                          : '确认归类（新建 $newCount · 补充 $updateCount · 共 $totalToAdd 首）',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
        ),
      ),
    );
  }

  Widget _buildLockedState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      margin: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _amber.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          const Icon(Icons.lock_outline_rounded, color: _amberLight, size: 36),
          const SizedBox(height: 10),
          const Text(
            '需已下载超过 5 首歌曲才能使用',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '当前有效本地已下载 ${_result.availableDownloads} 首，达到至少 ${ArtistPlaylistPlanner.minDownloadsRequired} 首后即可按歌手一键分类与增量整理。',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white60,
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRuleControls() {
    final activeRules = [
      _options.skipSongsInOtherPlaylists,
      _options.includeCoArtists,
      _options.excludeBilibili,
      _options.excludeInstrumentals,
      _options.deduplicateCrossSource,
    ].where((enabled) => enabled).length;
    final isFocused = _thresholdFocusNode.hasFocus;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '单歌手成单条件',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text.rich(
                      TextSpan(
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                          height: 1.3,
                        ),
                        children: [
                          const TextSpan(text: '歌手名下达到 '),
                          TextSpan(
                            text: '${_options.minSongsPerArtist}',
                            style: const TextStyle(
                              color: _cyanLight,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const TextSpan(text: ' 首才生成歌单'),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _buildThresholdCapsule(isFocused),
            ],
          ),
          const SizedBox(height: 10),
          Divider(color: Colors.white.withValues(alpha: 0.06), height: 1),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      '过滤与去重规则',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '已开 $activeRules/5',
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 10,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() => _rulesExpanded = !_rulesExpanded),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _rulesExpanded ? '收起' : '展开规则',
                          style: const TextStyle(
                            color: _accent,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          _rulesExpanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 16,
                          color: _accent,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_rulesExpanded) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _rulePill(
                    label: '跳过已入歌单',
                    selected: _options.skipSongsInOtherPlaylists,
                    activeColor: _emerald,
                    onTap: () => _updateOptions(
                      _options.copyWith(
                        skipSongsInOtherPlaylists:
                            !_options.skipSongsInOtherPlaylists,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _rulePill(
                    label: '合唱均收编',
                    selected: _options.includeCoArtists,
                    activeColor: _cyan,
                    onTap: () => _updateOptions(
                      _options.copyWith(
                        includeCoArtists: !_options.includeCoArtists,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _rulePill(
                    label: '排除B站UP主',
                    selected: _options.excludeBilibili,
                    activeColor: _primary,
                    onTap: () => _updateOptions(
                      _options.copyWith(
                        excludeBilibili: !_options.excludeBilibili,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _rulePill(
                    label: '排除纯伴奏',
                    selected: _options.excludeInstrumentals,
                    activeColor: _primary,
                    onTap: () => _updateOptions(
                      _options.copyWith(
                        excludeInstrumentals: !_options.excludeInstrumentals,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: _rulePill(
                label: '跨平台同曲只留最高音质',
                selected: _options.deduplicateCrossSource,
                activeColor: _emerald,
                onTap: () => _updateOptions(
                  _options.copyWith(
                    deduplicateCrossSource: !_options.deduplicateCrossSource,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildThresholdCapsule(bool isFocused) {
    final canDecrement = _options.minSongsPerArtist > 1;
    final canIncrement = _options.minSongsPerArtist < 999;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF0D1320), Color(0xFF090E18)],
            ),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: isFocused
                  ? _cyanLight.withValues(alpha: 0.72)
                  : _accent.withValues(alpha: 0.30),
              width: isFocused ? 1.3 : 1.0,
            ),
            boxShadow: [
              if (isFocused)
                BoxShadow(
                  color: _primary.withValues(alpha: 0.26),
                  blurRadius: 12,
                  spreadRadius: 1,
                )
              else
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.30),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _stepperButton(
                icon: Icons.remove_rounded,
                enabled: canDecrement,
                tooltip: '减少首数',
                onTap: () => _setMinSongsThreshold(
                  _options.minSongsPerArtist - 1,
                ),
              ),
              SizedBox(
                width: 40,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      key: const ValueKey('artist_threshold_input'),
                      controller: _thresholdController,
                      focusNode: _thresholdFocusNode,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(3),
                      ],
                      textAlign: TextAlign.center,
                      cursorColor: _cyanLight,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 2),
                        border: InputBorder.none,
                      ),
                      onChanged: (raw) {
                        final parsed = int.tryParse(raw.trim());
                        if (parsed != null && parsed >= 1) {
                          _setMinSongsThreshold(parsed, syncText: false);
                        }
                      },
                      onSubmitted: (_) => _thresholdFocusNode.unfocus(),
                    ),
                    Container(
                      width: 14,
                      height: 2,
                      margin: const EdgeInsets.only(top: 1),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            _accent.withValues(alpha: 0.65),
                            _cyanLight.withValues(alpha: 0.85),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ],
                ),
              ),
              _stepperButton(
                icon: Icons.add_rounded,
                enabled: canIncrement,
                tooltip: '增加首数',
                onTap: () => _setMinSongsThreshold(
                  _options.minSongsPerArtist + 1,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        const Text(
          '首',
          style: TextStyle(
            color: Colors.white60,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _stepperButton({
    required IconData icon,
    required bool enabled,
    required String tooltip,
    required VoidCallback onTap,
  }) => Material(
    color: Colors.transparent,
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: enabled ? onTap : null,
      child: Tooltip(
        message: tooltip,
        child: SizedBox(
          width: 28,
          height: 30,
          child: Icon(
            icon,
            size: 16,
            color: enabled ? Colors.white70 : Colors.white24,
          ),
        ),
      ),
    ),
  );

  Widget _rulePill({
    required String label,
    required bool selected,
    required Color activeColor,
    required VoidCallback onTap,
  }) => Material(
    color: Colors.transparent,
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        constraints: const BoxConstraints(minHeight: 34),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? activeColor.withValues(alpha: 0.22)
              : const Color(0xFF0E1420),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? activeColor.withValues(alpha: 0.72)
                : Colors.white.withValues(alpha: 0.08),
          ),
          boxShadow: [
            if (selected)
              BoxShadow(
                color: activeColor.withValues(alpha: 0.14),
                blurRadius: 10,
              ),
          ],
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? Colors.white : Colors.white.withValues(alpha: 0.45),
          ),
        ),
      ),
    ),
  );

  Widget _buildEmptyPlans() {
    final canLowerThreshold = _options.minSongsPerArtist > 3;
    final hasInPlaylistSkipped =
        _options.skipSongsInOtherPlaylists && _result.skippedInPlaylistCount > 0;
    return Center(
      child: SingleChildScrollView(
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _cardSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.filter_none_rounded, color: Colors.white24, size: 36),
              const SizedBox(height: 10),
              Text(
                '当前条件下暂无可新建或可补充的歌手歌单',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                hasInPlaylistSkipped
                    ? '已有 ${_result.skippedInPlaylistCount} 首已归入现有歌单，剩余未分类曲目暂无单歌手达到 ${_options.minSongsPerArtist} 首。'
                    : '曲目分布较分散，目前没有单歌手达到 ${_options.minSongsPerArtist} 首门槛。',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white54,
                  fontSize: 12,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (canLowerThreshold)
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _cyanLight,
                        side: BorderSide(color: _cyan.withValues(alpha: 0.5)),
                      ),
                      onPressed: () => _setMinSongsThreshold(3),
                      child: const Text('改为达到 3 首试试', style: TextStyle(fontSize: 12)),
                    ),
                  if (_options.minSongsPerArtist > 2)
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _accent,
                        side: BorderSide(color: _accent.withValues(alpha: 0.5)),
                      ),
                      onPressed: () => _setMinSongsThreshold(2),
                      child: const Text('改为达到 2 首', style: TextStyle(fontSize: 12)),
                    ),
                  if (hasInPlaylistSkipped)
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _emeraldLight,
                        side: BorderSide(color: _emerald.withValues(alpha: 0.5)),
                      ),
                      onPressed: () => _updateOptions(
                        _options.copyWith(skipSongsInOtherPlaylists: false),
                      ),
                      child: const Text('包含已入歌单曲目', style: TextStyle(fontSize: 12)),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPlanCard(ArtistPlaylistPlan plan, int index) {
    final checked = _checked[plan.artistKey] == true;
    final target = _resolvedTarget(plan);
    final songsToAdd = plan.resolveSongsToAdd(
      target,
      deduplicateCrossSource: _options.deduplicateCrossSource,
    );
    final expanded = _expandedArtists.contains(plan.artistKey);
    final colors = _avatarGradients[
        plan.artistName.hashCode.abs() % _avatarGradients.length];
    final initial = plan.artistName.trim().isEmpty
        ? '音'
        : String.fromCharCode(plan.artistName.trim().runes.first);

    return Container(
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: checked
              ? _accent.withValues(alpha: 0.35)
              : Colors.white.withValues(alpha: 0.05),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => _checked[plan.artistKey] = !checked),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 10, 10, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Checkbox(
                    value: checked,
                    activeColor: _primary,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: (v) => setState(
                      () => _checked[plan.artistKey] = v == true,
                    ),
                  ),
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: colors,
                      ),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      initial,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              plan.artistName,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: (target == null ? _emerald : _primary)
                                    .withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                target == null
                                    ? '新建 · ${songsToAdd.length} 首'
                                    : (songsToAdd.isEmpty
                                          ? '已全部包含'
                                          : '补充 +${songsToAdd.length} 首'),
                                style: TextStyle(
                                  color: target == null
                                      ? _emeraldLight
                                      : _accent,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (plan.hasAmbiguousTargets)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: _amber.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '已有 ${plan.matchedPlaylists.length} 个相关歌单',
                                  style: const TextStyle(
                                    color: _amberLight,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        if (plan.matchedPlaylists.isNotEmpty)
                          _buildTargetSelector(plan)
                        else
                          Text(
                            '将新建专属歌单 · 共 ${songsToAdd.length} 首',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11.5,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: expanded ? '收起歌曲明细' : '查看歌曲明细',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    onPressed: () {
                      setState(() {
                        if (expanded) {
                          _expandedArtists.remove(plan.artistKey);
                        } else {
                          _expandedArtists.add(plan.artistKey);
                        }
                      });
                    },
                    icon: Icon(
                      expanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: Colors.white54,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(color: Colors.white10, height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < math.min(songsToAdd.length, 15); i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2.5),
                      child: Row(
                        children: [
                          Text(
                            '${i + 1}.',
                            style: const TextStyle(
                              color: Colors.white38,
                              fontSize: 11.5,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              songsToAdd[i].name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: MediaQuery.sizeOf(context).width * 0.35,
                            ),
                            child: Text(
                              '${songsToAdd[i].displayQuality} · ${songsToAdd[i].source}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                color: Colors.white38,
                                fontSize: 10.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (songsToAdd.length > 15)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '… 以及其余 ${songsToAdd.length - 15} 首',
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 11,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTargetSelector(ArtistPlaylistPlan plan) {
    final currentId = _selectedTargets[plan.artistKey] ?? _newPlaylistToken;
    return Row(
      children: [
        const Text(
          '目标：',
          style: TextStyle(color: Colors.white54, fontSize: 11.5),
        ),
        Expanded(
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: currentId,
              isDense: true,
              isExpanded: true,
              dropdownColor: const Color(0xFF1E293B),
              style: const TextStyle(
                color: _cyanLight,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
              items: [
                DropdownMenuItem(
                  value: _newPlaylistToken,
                  child: Text(
                    '新建歌单「${plan.artistName}」',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                for (final pl in plan.matchedPlaylists)
                  DropdownMenuItem(
                    value: pl.id,
                    child: Text(
                      '合并入「${pl.name}」(已有 ${pl.songs.length} 首)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => _selectedTargets[plan.artistKey] = value);
              },
            ),
          ),
        ),
      ],
    );
  }
}
