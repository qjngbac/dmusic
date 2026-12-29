import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models/app_settings.dart';
import '../services/database_service.dart';

class ConverterSettingsSheet extends StatefulWidget {
  const ConverterSettingsSheet({super.key});

  static Future<AppSettings?> show(BuildContext context) {
    return showModalBottomSheet<AppSettings>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const ConverterSettingsSheet(),
    );
  }

  @override
  State<ConverterSettingsSheet> createState() => _ConverterSettingsSheetState();
}

class _ConverterSettingsSheetState extends State<ConverterSettingsSheet> {
  late AppSettings _settings;
  bool _pickingDir = false;

  @override
  void initState() {
    super.initState();
    _settings = DatabaseService().appSettings;
  }

  Future<void> _update(AppSettings next) async {
    setState(() => _settings = next);
    await DatabaseService().saveAppSettings(next);
  }

  Future<void> _pickOutputDirectory() async {
    if (_pickingDir) return;
    setState(() => _pickingDir = true);
    try {
      final selected = await FilePicker.getDirectoryPath(
        dialogTitle: '选择转码输出目录',
      );
      if (selected == null || selected.trim().isEmpty) return;

      final dir = Directory(selected.trim());
      var writable = true;
      try {
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        final probe = File(
          '${dir.path}/.dmusic_write_probe_${DateTime.now().millisecondsSinceEpoch}',
        );
        await probe.writeAsString('ok');
        await probe.delete();
      } catch (_) {
        writable = false;
      }

      if (!writable) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('该目录受系统写入限制，请选择 Music / Download 等可写目录'),
            backgroundColor: Colors.orangeAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      await _update(_settings.copyWith(converterOutputDir: dir.path));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已设置输出目录：${dir.path}'),
          backgroundColor: const Color(0xFF06B6D4),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('选择目录失败：$e'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _pickingDir = false);
    }
  }

  Future<void> _resetOutputDirectory() async {
    await _update(_settings.copyWith(clearConverterOutputDir: true));
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewPadding.bottom;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_settings);
        }
      },
      child: FractionallySizedBox(
        heightFactor: 0.88,
        child: Container(
          decoration: const BoxDecoration(
            color: Color(0xFF0A0D14),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(top: BorderSide(color: Color(0x3322D3EE), width: 1)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0xFF06B6D4).withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF22D3EE).withValues(alpha: 0.35)),
                      ),
                      child: const Icon(Icons.tune_rounded, color: Color(0xFF22D3EE), size: 20),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('转码设置', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold)),
                          SizedBox(height: 2),
                          Text('输出路径、命名与转码后规则', style: TextStyle(color: Colors.white54, fontSize: 12)),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white54),
                      onPressed: () => Navigator.of(context).pop(_settings),
                    ),
                  ],
                ),
              ),
              const Divider(color: Colors.white10, height: 1),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + bottomInset),
                  children: [
                    _sectionTitle('输出路径与命名'),
                    _card([
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text('输出文件夹', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                                ),
                                if (_settings.hasCustomConverterOutputDir)
                                  TextButton(
                                    onPressed: _resetOutputDirectory,
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: const Text('恢复默认', style: TextStyle(color: Colors.white54, fontSize: 12)),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0C111D),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: Colors.white12),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Padding(
                                    padding: EdgeInsets.only(top: 1),
                                    child: Icon(Icons.folder_outlined, color: Color(0xFF22D3EE), size: 18),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _settings.effectiveConverterOutputDirDisplay,
                                      style: const TextStyle(color: Colors.white70, fontSize: 12, fontFamily: 'monospace'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: _pickingDir ? null : _pickOutputDirectory,
                                icon: _pickingDir
                                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF22D3EE)))
                                    : const Icon(Icons.drive_folder_upload_rounded, size: 17, color: Color(0xFF22D3EE)),
                                label: Text(
                                  _pickingDir ? '正在打开目录选择器...' : '选择输出文件夹',
                                  style: const TextStyle(color: Color(0xFF22D3EE), fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(color: const Color(0xFF22D3EE).withValues(alpha: 0.45)),
                                  backgroundColor: const Color(0xFF06B6D4).withValues(alpha: 0.08),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(color: Colors.white10, height: 1),
                      _segmentedRow<String>(
                        title: '文件命名模板',
                        subtitle: '预览：${_settings.previewConvertedFileName()}',
                        value: _settings.converterNamePattern,
                        options: const [('orig', '原文件名'), ('title-artist', '歌名 - 歌手'), ('artist-title', '歌手 - 歌名')],
                        onChanged: (v) => _update(_settings.copyWith(converterNamePattern: v)),
                      ),
                      const Divider(color: Colors.white10, height: 1),
                      _segmentedRow<String>(
                        title: '同名文件冲突处理',
                        subtitle: '导出目录已存在同名文件时的策略',
                        value: _settings.converterConflictPolicy,
                        options: const [('rename', '自动加序号'), ('skip', '跳过'), ('overwrite', '覆盖原文件')],
                        onChanged: (v) => _update(_settings.copyWith(converterConflictPolicy: v)),
                      ),
                    ]),
                    const SizedBox(height: 18),
                    _sectionTitle('标签与歌词'),
                    _card([
                      _switchRow(
                        title: '保留元数据与内嵌封面',
                        subtitle: '尽量继承歌名、歌手、专辑等音频标签信息',
                        value: _settings.converterKeepMetadata,
                        onChanged: (v) => _update(_settings.copyWith(converterKeepMetadata: v)),
                      ),
                      const Divider(color: Colors.white10, height: 1),
                      _switchRow(
                        title: '同步复制同名 .lrc 歌词',
                        subtitle: '导出时若源文件同目录存在 .lrc，自动按新文件名复制',
                        value: _settings.converterCopyLyrics,
                        onChanged: (v) => _update(_settings.copyWith(converterCopyLyrics: v)),
                      ),
                    ]),
                    const SizedBox(height: 18),
                    _sectionTitle('转码后行为与性能'),
                    _card([
                      _switchRow(
                        title: '完成后自动加入本地曲库',
                        subtitle: '在“我的歌单 → 本地曲库”中可直接播放与管理',
                        value: _settings.converterAutoAddToLibrary,
                        onChanged: (v) => _update(_settings.copyWith(converterAutoAddToLibrary: v)),
                      ),
                      const Divider(color: Colors.white10, height: 1),
                      _switchRow(
                        title: '导出到输出文件夹',
                        subtitle: '同步保存一份到上方指定的目录，便于车载或第三方播放器读取',
                        value: _settings.converterExportToPublic,
                        onChanged: (v) => _update(_settings.copyWith(converterExportToPublic: v)),
                      ),
                      const Divider(color: Colors.white10, height: 1),
                      _switchRow(
                        title: '保留源文件',
                        subtitle: _settings.converterKeepSourceFile ? '转码后保留原始音频文件（推荐）' : '关闭后：仅在转码校验通过并落盘后删除源文件',
                        subtitleColor: _settings.converterKeepSourceFile ? Colors.white54 : const Color(0xFFFBBF24),
                        value: _settings.converterKeepSourceFile,
                        onChanged: (v) => _update(_settings.copyWith(converterKeepSourceFile: v)),
                      ),
                      const Divider(color: Colors.white10, height: 1),
                      _segmentedRow<int>(
                        title: '批量转码并发数',
                        subtitle: '多任务转码时的最大并行路数',
                        value: _settings.converterConcurrency,
                        options: const [(1, '1 路（省电）'), (2, '2 路（均衡）')],
                        onChanged: (v) => _update(_settings.copyWith(converterConcurrency: v)),
                      ),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(
          text,
          style: const TextStyle(color: Color(0xFF22D3EE), fontSize: 12.5, fontWeight: FontWeight.w600, letterSpacing: 0.3),
        ),
      );

  Widget _card(List<Widget> children) => Material(
        color: const Color(0xFF131A29),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Colors.white10),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      );

  Widget _segmentedRow<T>({
    required String title,
    required String subtitle,
    required T value,
    required List<(T, String)> options,
    required ValueChanged<T> onChanged,
  }) =>
      Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 11.5)),
            const SizedBox(height: 10),
            Row(
              children: options.map((opt) {
                final selected = opt.$1 == value;
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: GestureDetector(
                      onTap: () => onChanged(opt.$1),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                        decoration: BoxDecoration(
                          color: selected ? const Color(0xFF06B6D4) : const Color(0xFF0C111D),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: selected ? const Color(0xFF22D3EE) : Colors.white12),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            opt.$2,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: selected ? Colors.white : Colors.white70,
                              fontSize: 12,
                              fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      );

  Widget _switchRow({
    required String title,
    required String subtitle,
    Color subtitleColor = Colors.white54,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) =>
      SwitchListTile(
        value: value,
        onChanged: onChanged,
        activeThumbColor: const Color(0xFF22D3EE),
        activeTrackColor: const Color(0xFF06B6D4).withValues(alpha: 0.45),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        title: Text(title, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle, style: TextStyle(color: subtitleColor, fontSize: 11.5)),
      );
}
