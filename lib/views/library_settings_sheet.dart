import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models/library_backup.dart';
import '../models/app_settings.dart';
import '../services/database_service.dart';
import '../services/playback_cache_service.dart';
import '../services/player_service.dart';
import '../services/widget_service.dart';
import 'annual_report_page.dart';
import 'listening_report_page.dart';
import 'reorder_downloads_page.dart';

class LibrarySettingsSheet extends StatefulWidget {
  const LibrarySettingsSheet({super.key});

  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF131A29),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => const LibrarySettingsSheet(),
  );

  @override
  State<LibrarySettingsSheet> createState() => _LibrarySettingsSheetState();
}

class _LibrarySettingsSheetState extends State<LibrarySettingsSheet>
    with WidgetsBindingObserver {
  final _cache = PlaybackCacheService.instance;
  final _db = DatabaseService();
  final _widgetService = WidgetService();
  PlaybackCacheStatus? _status;
  Map<String, bool>? _keepAlive;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _loadKeepAlive();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadKeepAlive();
    }
  }

  Future<void> _loadKeepAlive() async {
    final ka = await _widgetService.getKeepAliveStatus();
    if (mounted) {
      setState(() => _keepAlive = ka);
    }
  }

  Future<void> _load() async {
    try {
      final status = await _cache.status();
      if (mounted) {
        setState(() {
          _status = status;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = '读取缓存失败：$error');
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = '操作未完成：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _export() async {
    final json = await _db.exportLibraryBackup();
    final date = DateTime.now().toIso8601String().replaceAll(
      RegExp(r'[:.]'),
      '-',
    );
    final saved = await FilePicker.saveFile(
      dialogTitle: '保存 DMusic 音乐库备份',
      fileName: 'DMusic-library-$date.json',
      bytes: Uint8List.fromList(utf8.encode(json)),
      mimeType: 'application/json',
    );
    if (saved != null) _message('备份已保存到所选位置');
  }

  Future<void> _import() async {
    final selected = await FilePicker.pickFile(
      dialogTitle: '选择 DMusic 备份文件',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (selected == null) return;
    if ((await selected.length() ?? 0) > 20 * 1024 * 1024) {
      throw const FormatException('备份文件超过 20MB');
    }
    final backup = LibraryBackup.decode(
      utf8.decode(await selected.readAsBytes()),
    );
    await _db.init();
    final preview = _db.previewLibraryBackup(backup);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161E2E),
        title: const Text('恢复预览', style: TextStyle(color: Colors.white)),
        content: Text(
          '新增收藏 ${preview.newFavorites} 首\n新增歌单 ${preview.newPlaylists} 个\n合并歌单 ${preview.mergedPlaylists} 个\n新增歌单歌曲 ${preview.newPlaylistSongs} 首\n\n相同歌单 ID 会追加缺少的歌曲，保留现有名称和顺序。相同来源与 ID 的歌曲自动去重。音频文件需另行下载。',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认合并恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _db.importLibraryBackup(backup);
    _message('音乐库恢复完成');
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161E2E),
        title: const Text('清理播放缓存', style: TextStyle(color: Colors.white)),
        content: const Text(
          '清理当前未使用的播放缓存。正在播放的缓存和已下载的音乐会保留。',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _cache.clearUnused();
    await _load();
    _message('未使用的播放缓存已清理');
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    const mb = 1024 * 1024;
    final capacities = <int>{
      256 * mb,
      512 * mb,
      1024 * mb,
      2048 * mb,
      if (status != null) status.maxBytes,
    }.toList()..sort();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .85,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '音乐库设置',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white54,
                      ),
                    ),
                  ],
                ),
                if (_busy) const LinearProgressIndicator(minHeight: 2),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  visualDensity: const VisualDensity(vertical: -1),
                  leading: Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFF6366F1).withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.graphic_eq_rounded,
                      color: Color(0xFF818CF8),
                      size: 20,
                    ),
                  ),
                  title: const Text(
                    '听歌报告',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: Colors.white38,
                  ),
                  onTap: _busy
                      ? null
                      : () {
                          final navigator = Navigator.of(context);
                          unawaited(PlayerService().flushListeningStats());
                          navigator.push(
                            MaterialPageRoute<void>(
                              builder: (_) => const ListeningReportPage(),
                            ),
                          );
                        },
                ),
                if (AppSettings.isAnnualReportWindow())
                  StreamBuilder<AppSettings>(
                    stream: DatabaseService().appSettingsStream,
                    initialData: DatabaseService().appSettings,
                    builder: (context, snap) {
                      final settings = snap.data ?? DatabaseService().appSettings;
                      final targetYear = AppSettings.annualReportTargetYear()!;
                      final showNew = settings.shouldShowAnnualReportNewBadge();
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        visualDensity: const VisualDensity(vertical: -1),
                        leading: Container(
                          width: 36,
                          height: 36,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: const Color(0xFFC084FC).withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.auto_stories_rounded,
                            color: Color(0xFFC084FC),
                            size: 20,
                          ),
                        ),
                        title: Row(
                          children: [
                            const Text(
                              '年度听歌报告',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (showNew) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEF4444),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: const Text(
                                  'NEW',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: Colors.white38,
                        ),
                        onTap: _busy
                            ? null
                            : () {
                                final navigator = Navigator.of(context);
                                unawaited(PlayerService().flushListeningStats());
                                if (showNew) {
                                  unawaited(
                                    DatabaseService().saveAppSettings(
                                      settings.copyWith(
                                        lastSeenAnnualReportYear: targetYear,
                                      ),
                                    ),
                                  );
                                }
                                navigator.push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => AnnualReportPage(
                                      initialYear: targetYear,
                                    ),
                                  ),
                                );
                              },
                      );
                    },
                  ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  visualDensity: const VisualDensity(vertical: -1),
                  leading: Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFF14B8A6).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.swap_vert_rounded,
                      color: Color(0xFF2DD4BF),
                      size: 20,
                    ),
                  ),
                  title: const Text(
                    '自定义全部歌曲顺序',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: Colors.white38,
                  ),
                  onTap: _busy
                      ? null
                      : () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const ReorderDownloadsPage(),
                            ),
                          );
                        },
                ),
                const Divider(color: Colors.white12, height: 28),
                const Text(
                  '缓存与流量',
                  style: TextStyle(
                    color: Color(0xFF818CF8),
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                if (status == null && _error == null)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: CircularProgressIndicator(),
                  ),
                if (status != null) ...[
                  Text(
                    '播放缓存 ${(status.usedBytes / mb).toStringAsFixed(1)} MB / ${(status.maxBytes / mb).toStringAsFixed(0)} MB',
                    style: const TextStyle(color: Colors.white70),
                  ),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '缓存上限',
                          style: TextStyle(color: Colors.white70),
                        ),
                      ),
                      DropdownButton<int>(
                        value: status.maxBytes,
                        dropdownColor: const Color(0xFF1E293B),
                        style: const TextStyle(color: Colors.white),
                        items: capacities
                            .map(
                              (bytes) => DropdownMenuItem(
                                value: bytes,
                                child: Text('${bytes ~/ mb} MB'),
                              ),
                            )
                            .toList(),
                        onChanged: _busy
                            ? null
                            : (value) {
                                if (value != null) {
                                  _run(() async {
                                    await _cache.setMaxBytes(value);
                                    await _load();
                                  });
                                }
                              },
                      ),
                    ],
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      '仅 Wi-Fi 预加载下一首',
                      style: TextStyle(color: Colors.white, fontSize: 14),
                    ),
                    subtitle: const Text(
                      '移动网络仍可正常播放当前歌曲',
                      style: TextStyle(color: Colors.white38, fontSize: 12),
                    ),
                    value: status.wifiOnlyPreload,
                    onChanged: _busy
                        ? null
                        : (value) => _run(() async {
                            await _cache.setWifiOnlyPreload(value);
                            await _load();
                          }),
                  ),
                  TextButton.icon(
                    onPressed: _busy ? null : () => _run(_clear),
                    icon: const Icon(
                      Icons.cleaning_services_outlined,
                      size: 18,
                    ),
                    label: const Text('清理未使用缓存'),
                  ),
                ],
                const Divider(color: Colors.white12, height: 28),
                const Text(
                  '备份与恢复',
                  style: TextStyle(
                    color: Color(0xFF818CF8),
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  '保存歌单顺序与收藏。备份不包含音频、设备路径或临时播放链接。',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _run(_export),
                      icon: const Icon(Icons.save_alt_rounded, size: 18),
                      label: const Text('导出 JSON 备份'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _run(_import),
                      icon: const Icon(Icons.restore_rounded, size: 18),
                      label: const Text('从备份恢复'),
                    ),
                  ],
                ),
                const Divider(color: Colors.white12, height: 28),
                const Text(
                  '后台播控与通知权限',
                  style: TextStyle(
                    color: Color(0xFF818CF8),
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  '开启通知权限并允许后台高耗电运行，可防止锁屏或暂停后系统播控卡片被回收。',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Icon(
                            (_keepAlive?['notificationsEnabled'] ?? false)
                                ? Icons.notifications_active_rounded
                                : Icons.notifications_off_rounded,
                            size: 18,
                            color: (_keepAlive?['notificationsEnabled'] ?? false)
                                ? const Color(0xFF34D399)
                                : const Color(0xFFF59E0B),
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              '媒体通知权限',
                              style: TextStyle(color: Colors.white, fontSize: 13),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: ((_keepAlive?['notificationsEnabled'] ?? false)
                                      ? const Color(0xFF10B981)
                                      : const Color(0xFFF59E0B))
                                  .withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              _keepAlive == null
                                  ? '检测中'
                                  : ((_keepAlive!['notificationsEnabled'] ?? false) ? '已开启' : '未开启'),
                              style: TextStyle(
                                color: (_keepAlive?['notificationsEnabled'] ?? false)
                                    ? const Color(0xFF34D399)
                                    : const Color(0xFFFBBF24),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          TextButton(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => _widgetService.openNotificationSettings(),
                            child: const Text('去设置', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                      const Divider(color: Colors.white10, height: 16),
                      Row(
                        children: [
                          Icon(
                            (_keepAlive?['ignoringBatteryOptimizations'] ?? false)
                                ? Icons.battery_saver_rounded
                                : Icons.battery_alert_rounded,
                            size: 18,
                            color: (_keepAlive?['ignoringBatteryOptimizations'] ?? false)
                                ? const Color(0xFF34D399)
                                : const Color(0xFFF59E0B),
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              '后台电池无限制',
                              style: TextStyle(color: Colors.white, fontSize: 13),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: ((_keepAlive?['ignoringBatteryOptimizations'] ?? false)
                                      ? const Color(0xFF10B981)
                                      : const Color(0xFFF59E0B))
                                  .withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              _keepAlive == null
                                  ? '检测中'
                                  : ((_keepAlive!['ignoringBatteryOptimizations'] ?? false) ? '已允许' : '受限制'),
                              style: TextStyle(
                                color: (_keepAlive?['ignoringBatteryOptimizations'] ?? false)
                                    ? const Color(0xFF34D399)
                                    : const Color(0xFFFBBF24),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          TextButton(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => _widgetService.openBatteryOptimizationSettings(),
                            child: const Text('去设置', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _error!,
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12,
                          ),
                        ),
                        if (status == null)
                          TextButton(
                            onPressed: _busy ? null : _load,
                            child: const Text('重试读取缓存'),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
