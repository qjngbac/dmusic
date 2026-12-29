import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_settings.dart';
import '../services/database_service.dart';
import '../services/player_service.dart';

class AppSettingsSheet extends StatefulWidget {
  const AppSettingsSheet({super.key});

  static const String appVersionLabel = '1.2.35';
  static const String repoUrl = 'https://github.com/qjngbac/dmusic';

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AppSettingsSheet(),
    );
  }

  @override
  State<AppSettingsSheet> createState() => _AppSettingsSheetState();
}

class _AppSettingsSheetState extends State<AppSettingsSheet> {
  late AppSettings _settings;

  @override
  void initState() {
    super.initState();
    _settings = DatabaseService().appSettings;
  }

  Future<void> _update(AppSettings next) async {
    setState(() => _settings = next);
    await DatabaseService().saveAppSettings(next);
  }

  void _copyRepoUrl() {
    Clipboard.setData(const ClipboardData(text: AppSettingsSheet.repoUrl));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已复制项目地址'),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _showLicenseDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF131A29),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Row(
          children: [
            Icon(Icons.balance_rounded, color: Color(0xFF818CF8), size: 20),
            SizedBox(width: 8),
            Text(
              '开源许可与免责声明',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        content: const SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '开源协议：GNU General Public License v3.0 (GPL-3.0)',
                style: TextStyle(
                  color: Color(0xFFA5B4FC),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(height: 10),
              Text(
                'DMusic 是一款本地音频管理、在线检索与格式转换客户端，基于 Flutter 与 FFmpeg 构建。本软件仅供个人学习、技术交流与自有音频文件管理使用。\n\n'
                '• 请遵守当地法律法规及各内容平台版权条款，勿将本软件用于任何商业或侵权用途。\n'
                '• 音频格式转换与本地曲库扫描均在您的设备本地完成，不上传个人音频文件。',
                style: TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.55),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('我知道了', style: TextStyle(color: Color(0xFF818CF8))),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewPadding.bottom;
    return FractionallySizedBox(
      heightFactor: 0.88,
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF0A0D14),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: Color(0x26818CF8), width: 1)),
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
                      gradient: const LinearGradient(colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)]),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.settings_rounded, color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('应用设置', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold)),
                        SizedBox(height: 2),
                        Text('全局播放、下载与歌词偏好', style: TextStyle(color: Colors.white54, fontSize: 12)),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white54),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white10, height: 1),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + bottomInset),
                children: [
                  _sectionTitle('在线试听与流量'),
                  _card([
                    _segmentedRow<String>(
                      title: '默认试听音质',
                      subtitle: '在线播放未指定音质时的优先档位',
                      value: _settings.streamQuality,
                      options: const [('128k', '128k'), ('320k', '320k'), ('flac', 'FLAC')],
                      onChanged: (v) => _update(_settings.copyWith(streamQuality: v)),
                    ),
                    const Divider(color: Colors.white10, height: 1),
                    _switchRow(
                      title: '仅 Wi-Fi 下加载无损',
                      subtitle: '移动网络下自动回落至 320k 节省流量',
                      value: _settings.wifiOnlyLossless,
                      onChanged: (v) => _update(_settings.copyWith(wifiOnlyLossless: v)),
                    ),
                  ]),
                  const SizedBox(height: 18),
                  _sectionTitle('下载偏好'),
                  _card([
                    _segmentedRow<String>(
                      title: '默认下载音质',
                      subtitle: '一键下载时的默认目标档位',
                      value: _settings.downloadQuality,
                      options: const [('320k', '320k 极高'), ('flac', 'FLAC 无损')],
                      onChanged: (v) => _update(_settings.copyWith(downloadQuality: v)),
                    ),
                    const Divider(color: Colors.white10, height: 1),
                    _segmentedRow<int>(
                      title: '同时下载任务数',
                      subtitle: '控制并发下载数，兼顾速度与稳定性',
                      value: _settings.downloadConcurrency,
                      options: const [(1, '1 路'), (2, '2 路'), (3, '3 路')],
                      onChanged: (v) => _update(_settings.copyWith(downloadConcurrency: v)),
                    ),
                    const Divider(color: Colors.white10, height: 1),
                    _switchRow(
                      title: '下载歌曲时同步保存歌词',
                      subtitle: '自动拉取并写入同名 .lrc 歌词文件',
                      value: _settings.autoSaveLyricsOnDownload,
                      onChanged: (v) => _update(_settings.copyWith(autoSaveLyricsOnDownload: v)),
                    ),
                  ]),
                  const SizedBox(height: 18),
                  _sectionTitle('歌词显示'),
                  _card([
                    _segmentedRow<String>(
                      title: '歌词字号',
                      subtitle: '播放器歌词页实时生效',
                      value: _settings.lyricSize,
                      options: const [('sm', '小'), ('md', '标准'), ('lg', '大')],
                      onChanged: (v) => _update(_settings.copyWith(lyricSize: v)),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0C111D),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white10),
                        ),
                        child: Column(
                          children: [
                            Text(
                              '一杯敬朝阳 一杯敬月光',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: _settings.lyricActiveFontSize,
                              ),
                            ),
                            if (_settings.defaultShowTranslation) ...[
                              const SizedBox(height: 4),
                              Text(
                                'A toast to the morning sun, a toast to the moonlight',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white54,
                                  fontSize: _settings.lyricTranslationActiveFontSize,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const Divider(color: Colors.white10, height: 1),
                    _switchRow(
                      title: '默认显示双语翻译',
                      subtitle: '外语歌曲存在译文时自动展示双语歌词',
                      value: _settings.defaultShowTranslation,
                      onChanged: (v) async {
                        await _update(_settings.copyWith(defaultShowTranslation: v));
                        PlayerService().setShowTranslation(v);
                      },
                    ),
                  ]),
                  const SizedBox(height: 18),
                  _sectionTitle('关于 DMusic'),
                  _card([
                    _infoRow(
                      icon: Icons.verified_outlined,
                      title: '当前版本',
                      trailing: AppSettingsSheet.appVersionLabel,
                    ),
                    const Divider(color: Colors.white10, height: 1),
                    _infoRow(
                      icon: Icons.code_rounded,
                      title: '项目地址',
                      subtitle: AppSettingsSheet.repoUrl,
                      trailingIcon: Icons.copy_rounded,
                      onTap: _copyRepoUrl,
                    ),
                    const Divider(color: Colors.white10, height: 1),
                    _infoRow(
                      icon: Icons.balance_rounded,
                      title: '开源许可与免责声明',
                      trailing: 'GNU GPL-3.0',
                      trailingIcon: Icons.chevron_right_rounded,
                      onTap: _showLicenseDialog,
                    ),
                  ]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(
          text,
          style: const TextStyle(
            color: Color(0xFFA5B4FC),
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.3,
          ),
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
                          color: selected ? const Color(0xFF6366F1) : const Color(0xFF0C111D),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: selected ? const Color(0xFF818CF8) : Colors.white12),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            opt.$2,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: selected ? Colors.white : Colors.white70,
                              fontSize: 12.5,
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
    required bool value,
    required ValueChanged<bool> onChanged,
  }) =>
      SwitchListTile(
        value: value,
        onChanged: onChanged,
        activeThumbColor: const Color(0xFF818CF8),
        activeTrackColor: const Color(0xFF6366F1).withValues(alpha: 0.45),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        title: Text(title, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 11.5)),
      );

  Widget _infoRow({
    required IconData icon,
    required String title,
    String? subtitle,
    String? trailing,
    IconData? trailingIcon,
    VoidCallback? onTap,
  }) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Icon(icon, color: const Color(0xFF818CF8), size: 19),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 11.5)),
                    ],
                  ],
                ),
              ),
              if (trailing != null) Text(trailing, style: const TextStyle(color: Colors.white60, fontSize: 12)),
              if (trailingIcon != null) ...[
                const SizedBox(width: 6),
                Icon(trailingIcon, color: Colors.white38, size: 17),
              ],
            ],
          ),
        ),
      );
}
