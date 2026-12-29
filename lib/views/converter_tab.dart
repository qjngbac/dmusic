import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import '../models/song.dart';
import '../services/audio_converter_service.dart';
import '../services/database_service.dart';
import '../services/fallback_cover_service.dart';
import '../services/player_service.dart';
import 'converter_settings_sheet.dart';

class ConverterTab extends StatefulWidget {
  const ConverterTab({super.key});

  @override
  State<ConverterTab> createState() => ConverterTabState();
}

class ConverterTabState extends State<ConverterTab> {
  final AudioConverterService _converter = AudioConverterService();
  final DatabaseService _db = DatabaseService();
  final PlayerService _player = PlayerService();

  Song? _selectedSong;
  String _targetFormat = 'mp3';
  String _targetBitrate = '320k';
  int _sampleRate = 44100;
  bool _isConverting = false;
  bool _showAdvanced = false;

  final List<String> _formats = ['mp3', 'wav', 'flac', 'aac', 'm4a'];
  final List<String> _bitrates = ['320k', '256k', '192k', '128k', '64k'];

  Future<void> _openConverterSettings() async {
    await ConverterSettingsSheet.show(context);
    if (!mounted) return;
    setState(() {});
  }

  void selectSongForConversion(Song song) {
    if (!mounted) return;
    setState(() {
      _selectedSong = song;
    });
  }

  String get _activePresetId {
    if (_targetFormat == 'mp3' && _targetBitrate == '320k' && _sampleRate == 44100) {
      return 'mp3_320';
    }
    if (_targetFormat == 'flac' && _sampleRate == 48000) {
      return 'flac_lossless';
    }
    if (_targetFormat == 'm4a' && _targetBitrate == '256k' && _sampleRate == 44100) {
      return 'm4a_256';
    }
    return 'custom';
  }

  void _applyPreset(String presetId) {
    setState(() {
      switch (presetId) {
        case 'mp3_320':
          _targetFormat = 'mp3';
          _targetBitrate = '320k';
          _sampleRate = 44100;
          break;
        case 'flac_lossless':
          _targetFormat = 'flac';
          _targetBitrate = '320k';
          _sampleRate = 48000;
          break;
        case 'm4a_256':
          _targetFormat = 'm4a';
          _targetBitrate = '256k';
          _sampleRate = 44100;
          break;
      }
    });
  }

  String _buildSummaryText() {
    final isLossless = AudioConverterService.losslessFormats.contains(_targetFormat);
    final fmt = _targetFormat.toUpperCase();
    final br = isLossless ? '无损' : _targetBitrate;
    final sr = _sampleRate == 0 ? '保持原样' : (_sampleRate == 48000 ? '48.0 kHz' : '44.1 kHz');
    return '$fmt · $br · $sr';
  }

  Widget _buildRuleSummaryCard() {
    final s = _db.appSettings;
    final dirDisplay = s.effectiveConverterOutputDirDisplay;
    final dirSegments = dirDisplay.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).toList();
    final shortDir = dirSegments.length >= 2
        ? '/${dirSegments[dirSegments.length - 2]}/${dirSegments.last}'
        : dirDisplay;
    final nameLabel = switch (s.converterNamePattern) {
      'title-artist' => '歌名 - 歌手',
      'artist-title' => '歌手 - 歌名',
      _ => '原文件名',
    };
    final conflictLabel = switch (s.converterConflictPolicy) {
      'skip' => '同名跳过',
      'overwrite' => '同名覆盖',
      _ => '同名加序号',
    };
    final tags = <String>[
      if (s.converterExportToPublic) '目录：$shortDir' else '仅应用内保存',
      '命名：$nameLabel',
      if (s.converterAutoAddToLibrary) '自动入库' else '不入库',
      if (s.converterKeepSourceFile) '保留原文件' else '转后删原文件',
      if (s.converterExportToPublic) conflictLabel,
    ];

    return Material(
      color: const Color(0xFF06B6D4).withValues(alpha: 0.08),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(color: const Color(0xFF22D3EE).withValues(alpha: 0.28)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _openConverterSettings,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 11, 12, 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.folder_outlined, color: Color(0xFF22D3EE), size: 15),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      '当前输出规则',
                      style: TextStyle(
                        color: Color(0xFFCFFAFE),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Text(
                    '转码设置',
                    style: TextStyle(
                      color: Color(0xFF22D3EE),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: Color(0xFF22D3EE), size: 16),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: tags.map((tag) {
                  final warn = tag == '转后删原文件';
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: warn
                          ? const Color(0xFFF59E0B).withValues(alpha: 0.14)
                          : const Color(0xFF0C111D),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: warn
                            ? const Color(0xFFFBBF24).withValues(alpha: 0.4)
                            : Colors.white12,
                      ),
                    ),
                    child: Text(
                      tag,
                      style: TextStyle(
                        color: warn ? const Color(0xFFFBBF24) : const Color(0xFFCBD5E1),
                        fontSize: 11,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activePreset = _activePresetId;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0D14),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0D14),
        elevation: 0,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFF06B6D4).withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.transform_rounded, color: Color(0xFF22D3EE), size: 20),
            ),
            const SizedBox(width: 10),
            const Text(
              '音频格式转换',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: Tooltip(
                message: '转码设置',
                child: InkWell(
                  onTap: _openConverterSettings,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFF131A29),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFF22D3EE).withValues(alpha: 0.5),
                      ),
                    ),
                    child: const Icon(
                      Icons.settings_outlined,
                      color: Color(0xFF22D3EE),
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 140),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. 待转换文件卡片
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF131A29),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _selectedSong != null
                      ? const Color(0xFF6366F1).withValues(alpha: 0.35)
                      : Colors.white10,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: _selectedSong != null
                              ? SongCoverImage(song: _selectedSong!, fit: BoxFit.cover)
                              : Container(
                                  color: const Color(0xFF1E293B),
                                  child: const Icon(Icons.audio_file_rounded, color: Color(0xFF818CF8), size: 22),
                                ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _selectedSong != null ? _selectedSong!.name : '尚未选择源文件',
                              style: TextStyle(
                                color: _selectedSong != null ? Colors.white : Colors.white70,
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _selectedSong != null
                                  ? '${_selectedSong!.artist.isEmpty ? "本地音频" : _selectedSong!.artist} · ${_selectedSong!.quality}'
                                  : '支持导入 MP3 / FLAC / WAV / M4A 等音频',
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 11.5,
                                height: 1.35,
                              ),
                              maxLines: _selectedSong != null ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF34D399),
                            side: const BorderSide(color: Color(0x6610B981)),
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: const Icon(Icons.file_open_rounded, size: 15),
                          label: const Text('外部导入', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                          onPressed: _pickExternalFile,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1E293B),
                            foregroundColor: const Color(0xFFA5B4FC),
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: const Icon(Icons.library_music_rounded, size: 15),
                          label: const Text('从曲库选择', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                          onPressed: _showSongPicker,
                        ),
                      ),
                    ],
                  ),
                  if (_selectedSong?.localFilePath != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A0D14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: (_selectedSong!.source == '外部导入' ? const Color(0xFF10B981) : const Color(0xFF6366F1))
                                  .withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: Text(
                              _selectedSong!.source == '外部导入' ? '外部文件' : '软件曲库',
                              style: TextStyle(
                                color: _selectedSong!.source == '外部导入' ? const Color(0xFF34D399) : const Color(0xFF818CF8),
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _selectedSong!.localFilePath!,
                              style: const TextStyle(color: Colors.white38, fontSize: 10, fontFamily: 'monospace'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),

            // 2. 一键常用预设
            const Text('快捷转换预设', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _buildPresetCard(
                    title: '通用 MP3',
                    subtitle: '320k · 兼容车载',
                    icon: Icons.audiotrack_rounded,
                    accent: const Color(0xFF6366F1),
                    selected: activePreset == 'mp3_320',
                    onTap: () => _applyPreset('mp3_320'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildPresetCard(
                    title: '无损 FLAC',
                    subtitle: '母带 · 48kHz',
                    icon: Icons.high_quality_rounded,
                    accent: const Color(0xFFF59E0B),
                    selected: activePreset == 'flac_lossless',
                    onTap: () => _applyPreset('flac_lossless'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildPresetCard(
                    title: '高清 M4A',
                    subtitle: '256k · 省空间',
                    icon: Icons.graphic_eq_rounded,
                    accent: const Color(0xFF06B6D4),
                    selected: activePreset == 'm4a_256',
                    onTap: () => _applyPreset('m4a_256'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 3. 当前参数摘要 & 折叠高级设置
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF131A29),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white10),
              ),
              child: Column(
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => setState(() => _showAdvanced = !_showAdvanced),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(
                        children: [
                          const Icon(Icons.tune_rounded, color: Color(0xFF818CF8), size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '自定义编码参数',
                                  style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _buildSummaryText(),
                                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            _showAdvanced
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            color: Colors.white54,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_showAdvanced) ...[
                    const Divider(color: Colors.white10, height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('目标输出格式', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600, fontSize: 12.5)),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: _formats.map((fmt) {
                              final isSelected = _targetFormat == fmt;
                              return ChoiceChip(
                                label: Text(
                                  fmt.toUpperCase(),
                                  style: TextStyle(
                                    color: isSelected ? Colors.white : Colors.white70,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                  ),
                                ),
                                selected: isSelected,
                                selectedColor: const Color(0xFF6366F1),
                                backgroundColor: const Color(0xFF0A0D14),
                                onSelected: (v) {
                                  if (v) setState(() => _targetFormat = fmt);
                                },
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 14),
                          const Text('编码比特率', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600, fontSize: 12.5)),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: _bitrates.map((br) {
                              final isSelected = _targetBitrate == br;
                              final disabled = AudioConverterService.losslessFormats.contains(_targetFormat);
                              return ChoiceChip(
                                label: Text(
                                  br,
                                  style: TextStyle(
                                    color: disabled ? Colors.white24 : (isSelected ? Colors.white : Colors.white70),
                                    fontSize: 12,
                                  ),
                                ),
                                selected: isSelected,
                                selectedColor: const Color(0xFF06B6D4),
                                backgroundColor: const Color(0xFF0A0D14),
                                onSelected: (v) {
                                  if (v && !disabled) setState(() => _targetBitrate = br);
                                },
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 14),
                          const Text('声学采样率', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600, fontSize: 12.5)),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              _buildSampleRateChip(0, '保持原样'),
                              _buildSampleRateChip(44100, '44.1 kHz (标准CD)'),
                              _buildSampleRateChip(48000, '48.0 kHz (高保真)'),
                            ],
                          ),
                          const SizedBox(height: 4),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 3.5 当前输出规则摘要（点击直达右上角转码设置）
            _buildRuleSummaryCard(),
            const SizedBox(height: 16),

            // 4. 立即开始转换按钮
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF6366F1),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  elevation: 4,
                ),
                icon: _isConverting
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.flash_on_rounded, color: Colors.white),
                label: Text(
                  _isConverting ? '正在 FFmpeg 转码中...' : '立即开始转换',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                ),
                onPressed: _isConverting ? null : _startConvert,
              ),
            ),
            const SizedBox(height: 24),

            // 5. 转换任务与成果记录
            const Text('转换任务与成果记录', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 8),
            StreamBuilder<List<ConversionTask>>(
              stream: _converter.tasksStream,
              initialData: _converter.tasks,
              builder: (context, snapshot) {
                final tasks = snapshot.data ?? [];
                if (tasks.isEmpty) {
                  return Container(
                    padding: const EdgeInsets.all(20),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFF131A29).withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text('暂无转换记录，选择歌曲并点击上方按钮开始转换', style: TextStyle(color: Colors.white38, fontSize: 12)),
                  );
                }

                return Column(
                  children: tasks.map((t) => _buildConversionTaskCard(t)).toList(),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPresetCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color accent,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.16) : const Color(0xFF131A29),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? accent : Colors.white10,
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: selected ? accent : Colors.white54, size: 20),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 12.5,
                ),
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                subtitle,
                style: TextStyle(
                  color: selected ? Colors.white70 : Colors.white38,
                  fontSize: 10.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
  Widget _buildSampleRateChip(int rate, String label) {
    final isSelected = _sampleRate == rate;
    return ChoiceChip(
      label: Text(label, style: TextStyle(color: isSelected ? Colors.white : Colors.white70, fontSize: 11.5)),
      selected: isSelected,
      selectedColor: const Color(0xFF8B5CF6),
      backgroundColor: const Color(0xFF131A29),
      onSelected: (v) {
        if (v) setState(() => _sampleRate = rate);
      },
    );
  }

  Widget _buildConversionTaskCard(ConversionTask task) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF131A29),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  '${task.title} ➔ ${task.targetFormat.toUpperCase()} (${task.targetBitrate})',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: task.status == '已完成'
                      ? const Color(0x3310B981)
                      : const Color(0x336366F1),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  task.status,
                  style: TextStyle(
                    color: task.status == '已完成' ? const Color(0xFF34D399) : const Color(0xFF818CF8),
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          if (task.isInProgress) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: task.progress,
              backgroundColor: const Color(0xFF1E293B),
              valueColor: const AlwaysStoppedAnimation(Color(0xFF06B6D4)),
            ),
          ],
          if (task.errorMessage != null && task.errorMessage!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(task.errorMessage!, style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 11), maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
          if (task.isInProgress) ...[
            const SizedBox(height: 4),
            Align(alignment: Alignment.centerRight, child: TextButton.icon(icon: const Icon(Icons.stop_circle_outlined, size: 15, color: Color(0xFFFBBF24)), label: const Text('取消', style: TextStyle(color: Color(0xFFFBBF24), fontSize: 11.5)), onPressed: () => _converter.cancelTask(task))),
          ],
          if (task.outputPath != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '体积: ${(task.outputSizeBytes / 1024 / 1024).toStringAsFixed(1)} MB'
                    '${task.isSavedToLibrary ? " · 已存入曲库" : " · 未存入曲库"}'
                    '${task.exportedPublicPath != null ? " · 已导出外部" : ""}',
                    style: const TextStyle(color: Colors.white54, fontSize: 11),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                // 试听播放
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF22D3EE),
                    side: const BorderSide(color: Color(0x6622D3EE)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    minimumSize: const Size(0, 30),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  icon: const Icon(Icons.play_circle_fill, size: 14),
                  label: const Text('试听播放', style: TextStyle(fontSize: 11.5)),
                  onPressed: () {
                    final path = task.outputPath;
                    if (path == null || path.isEmpty || !File(path).existsSync()) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('转换文件不存在或已被移动')),
                      );
                      return;
                    }
                    final s = Song(
                      id: 'play_conv_${path.hashCode}',
                      name: '${task.title} [${task.targetFormat.toUpperCase()}]',
                      artist: task.artist.isEmpty ? '本地转换' : task.artist,
                      album: '本地转换',
                      source: '本地转换',
                      localFilePath: path,
                    );
                    _player.playSong(s);
                  },
                ),
                // 补存入曲库 (若尚未加入)
                if (!task.isSavedToLibrary)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF818CF8),
                      side: const BorderSide(color: Color(0x66818CF8)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      minimumSize: const Size(0, 30),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: const Icon(Icons.bookmark_add_rounded, size: 14),
                    label: const Text('存入曲库', style: TextStyle(fontSize: 11.5)),
                    onPressed: () async {
                      await _converter.saveTaskToAppLibrary(task);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('已将【${task.title}】存入已下载曲库')),
                        );
                      }
                    },
                  ),
                // 导出到外部公共存储
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF10B981),
                    side: const BorderSide(color: Color(0x6610B981)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    minimumSize: const Size(0, 30),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  icon: const Icon(Icons.drive_file_move_rounded, size: 14),
                  label: Text(task.exportedPublicPath != null ? '已导出外部' : '导出外部', style: const TextStyle(fontSize: 11.5)),
                  onPressed: () async {
                    final dest = await _converter.exportTaskToPublic(task);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(dest != null ? '已成功导出至: $dest' : '导出失败，请检查公共目录权限')),
                      );
                    }
                  },
                ),
                // 分享到其他应用
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white70,
                    side: const BorderSide(color: Colors.white24),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    minimumSize: const Size(0, 30),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  icon: const Icon(Icons.share_rounded, size: 14),
                  label: const Text('分享外部', style: TextStyle(fontSize: 11.5)),
                  onPressed: () {
                    final path = task.outputPath;
                    if (path != null && File(path).existsSync()) {
                      SharePlus.instance.share(ShareParams(
                        files: [XFile(path)],
                        text: '分享音频文件: ${task.title}.${task.targetFormat}',
                      ));
                    }
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  void _showSongPicker() {
    final list = _db.downloads;
    if (list.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('下载库中暂无歌曲，请先在搜索发现中下载一首歌曲')),
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF161E2E),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        String filterTag = '全部';
        return StatefulBuilder(
          builder: (context, setModalState) {
            var displayList = list;
            if (filterTag == '仅看FLAC无损') {
              displayList = list.where((s) => s.isLossless || s.quality.toLowerCase().contains('flac') || (s.localFilePath != null && s.localFilePath!.toLowerCase().endsWith('.flac'))).toList();
            } else if (filterTag == '仅看大文件 (>15MB)') {
              displayList = list.where((s) => s.estimatedSizeMB > 15).toList();
            }

            return Container(
              height: MediaQuery.of(context).size.height * 0.65,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('选择需要转换的音频文件', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                      Text('共 ${displayList.length} 首', style: const TextStyle(color: Colors.white38, fontSize: 12)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // 快速筛选标签
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ...['全部', '仅看FLAC无损', '仅看大文件 (>15MB)'].map((tag) {
                          final active = filterTag == tag;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(tag, style: TextStyle(color: active ? Colors.white : Colors.white70, fontSize: 11)),
                              selected: active,
                              selectedColor: const Color(0xFF6366F1),
                              backgroundColor: const Color(0xFF111827),
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              onSelected: (_) => setModalState(() => filterTag = tag),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: displayList.isEmpty
                        ? Center(
                            child: Text('没有符合【$filterTag】的已下载音频', style: const TextStyle(color: Colors.white38, fontSize: 13)),
                          )
                        : ListView.builder(
                            itemCount: displayList.length,
                            itemBuilder: (c, i) {
                              final s = displayList[i];
                              return ListTile(
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                leading: const Icon(Icons.audio_file_rounded, color: Color(0xFF6366F1)),
                                title: Text(s.name, style: const TextStyle(color: Colors.white, fontSize: 13)),
                                subtitle: Text('${s.artist} · ${s.quality} · ${s.estimatedSizeStr}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                                onTap: () {
                                  setState(() => _selectedSong = s);
                                  Navigator.pop(ctx);
                                },
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _pickExternalFile() async {
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['mp3', 'flac', 'wav', 'm4a', 'aac', 'ogg', 'opus', 'ape', 'wma'],
      );

      if (picked == null || picked.path == null) {
        return;
      }

      final file = File(picked.path!);
      final fileName = picked.name;
      final fileLength = await file.length();

      // 解析文件名作为歌名和歌手 (例如 "歌手 - 歌名.mp3" 或 "歌名.flac")
      String title = fileName;
      String artist = '外部导入';

      final dotIndex = fileName.lastIndexOf('.');
      final baseName = dotIndex > 0 ? fileName.substring(0, dotIndex) : fileName;
      final ext = dotIndex > 0 ? fileName.substring(dotIndex + 1).toUpperCase() : 'AUDIO';

      if (baseName.contains(' - ')) {
        final parts = baseName.split(' - ');
        artist = parts[0].trim();
        title = parts.sublist(1).join(' - ').trim();
      } else {
        title = baseName.trim();
      }

      final externalSong = Song(
        id: 'ext_${DateTime.now().millisecondsSinceEpoch}',
        name: title,
        artist: artist,
        album: '外部文件导入',
        source: '外部导入',
        quality: ext,
        durationSeconds: 0,
        localFilePath: file.path,
        fileSizeBytes: fileLength,
      );

      setState(() {
        _selectedSong = externalSong;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('已成功导入外部音频：$title ($ext)'),
            backgroundColor: const Color(0xFF10B981),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('挑选外部文件失败: $e'),
            backgroundColor: Colors.redAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _startConvert() async {
    if (_selectedSong == null || _selectedSong!.localFilePath == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('请先选择待转换的歌曲（支持外部导入或软件曲库）'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final srcFile = File(_selectedSong!.localFilePath!);
    final fileExists = await srcFile.exists();
    if (!mounted) return;
    if (!fileExists) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('源音频文件不存在或已移除'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _isConverting = true);

    try {
      final convSettings = _db.appSettings;
      final task = await _converter.convertAudio(
        sourceFile: srcFile,
        title: _selectedSong!.name,
        artist: _selectedSong!.artist,
        targetFormat: _targetFormat,
        targetBitrate: _targetBitrate,
        sampleRate: _sampleRate,
        saveToLibrary: convSettings.converterAutoAddToLibrary,
        exportToPublic: convSettings.converterExportToPublic,
        customOutputDir: convSettings.converterOutputDir,
        namePattern: convSettings.converterNamePattern,
        conflictPolicy: convSettings.converterConflictPolicy,
        keepMetadata: convSettings.converterKeepMetadata,
        copyLyrics: convSettings.converterCopyLyrics,
        deleteSourceAfterSuccess: !convSettings.converterKeepSourceFile,
      );

      if (mounted) {
        setState(() => _isConverting = false);
        final List<String> notices = [];
        if (convSettings.converterAutoAddToLibrary) notices.add('已存入软件曲库');
        if (convSettings.converterExportToPublic && task.exportedPublicPath != null) {
          notices.add('已导出到输出目录');
        }
        final msg = notices.isNotEmpty
            ? '转换成功！${notices.join('，')}'
            : '转换完成！已在临时目录生成 ${_targetFormat.toUpperCase()}';

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: const Color(0xFF10B981),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isConverting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('转换失败: $e'),
            backgroundColor: Colors.redAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }
}
