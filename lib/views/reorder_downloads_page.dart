import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/song.dart';
import '../services/database_service.dart';

class ReorderDownloadsPage extends StatefulWidget {
  const ReorderDownloadsPage({super.key});

  @override
  State<ReorderDownloadsPage> createState() => _ReorderDownloadsPageState();
}

class _ReorderDownloadsPageState extends State<ReorderDownloadsPage> {
  final _db = DatabaseService();
  late List<Song> _items;
  bool _hasChanges = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _items = List<Song>.from(_db.downloads);
  }

  void _onReorder(int oldIndex, int newIndex) {
    setState(() {
      if (oldIndex == newIndex) return;
      final moved = _items.removeAt(oldIndex);
      _items.insert(newIndex, moved);
      _hasChanges = true;
    });
    HapticFeedback.selectionClick();
  }

  void _pinToTop(int index) {
    if (index <= 0 || index >= _items.length) return;
    final song = _items[index];
    setState(() {
      _items.removeAt(index);
      _items.insert(0, song);
      _hasChanges = true;
    });
    HapticFeedback.lightImpact();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已将《${song.name}》置顶，点击右上角「保存」生效'),
        duration: const Duration(milliseconds: 1400),
      ),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _db.updateDownloadsOrder(_items);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('已保存全部歌曲顺序'),
          duration: Duration(milliseconds: 1500),
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存失败：$e')),
      );
    }
  }

  Future<bool> _confirmDiscardIfNeeded() async {
    if (!_hasChanges || _saving) return true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A2234),
        title: const Text('放弃排序修改？', style: TextStyle(color: Colors.white)),
        content: const Text(
          '当前调整的顺序尚未保存，确定直接退出吗？',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('继续编辑', style: TextStyle(color: Colors.white70)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF6366F1),
            ),
            child: const Text('放弃修改'),
          ),
        ],
      ),
    );
    return discard == true;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_hasChanges || _saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (await _confirmDiscardIfNeeded() && mounted) {
          navigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0A0E17),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F1524),
          elevation: 0,
          leading: IconButton(
            tooltip: '返回',
            icon: const Icon(Icons.close_rounded, color: Colors.white70),
            onPressed: () async {
              final navigator = Navigator.of(context);
              if (await _confirmDiscardIfNeeded() && mounted) {
                navigator.pop();
              }
            },
          ),
          title: Text(
            '自定义顺序 (${_items.length})',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(
                child: FilledButton(
                  onPressed: (_saving || !_hasChanges) ? null : _save,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF6366F1),
                    disabledBackgroundColor: Colors.white12,
                    foregroundColor: Colors.white,
                    disabledForegroundColor: Colors.white38,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 34),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          '保存',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
            ),
          ],
        ),
        body: _items.isEmpty
            ? const Center(
                child: Text(
                  '暂无可排序的本地歌曲',
                  style: TextStyle(color: Colors.white54, fontSize: 14),
                ),
              )
            : ReorderableListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                      buildDefaultDragHandles: false,
                      itemCount: _items.length,
                      onReorderItem: _onReorder,
                      proxyDecorator: (child, index, animation) {
                        return Material(
                          color: Colors.transparent,
                          elevation: 8,
                          shadowColor: Colors.black54,
                          child: child,
                        );
                      },
                      itemBuilder: (context, index) {
                        final song = _items[index];
                        final quality = Song.cleanQuality(song.quality);
                        return Container(
                          key: ValueKey(song.key),
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF141B2D),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.06),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 28,
                                  child: Text(
                                    '${index + 1}',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: index < 3
                                          ? const Color(0xFF818CF8)
                                          : Colors.white38,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        song.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Row(
                                        children: [
                                          if (quality.isNotEmpty) ...[
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 1,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: const Color(
                                                  0xFF14B8A6,
                                                ).withValues(alpha: 0.16),
                                                borderRadius:
                                                    BorderRadius.circular(5),
                                              ),
                                              child: Text(
                                                quality,
                                                style: const TextStyle(
                                                  color: Color(0xFF2DD4BF),
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                          ],
                                          Expanded(
                                            child: Text(
                                              song.artist,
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
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: '置顶',
                                  onPressed: index == 0
                                      ? null
                                      : () => _pinToTop(index),
                                  icon: Icon(
                                    Icons.vertical_align_top_rounded,
                                    size: 19,
                                    color: index == 0
                                        ? Colors.white12
                                        : Colors.white54,
                                  ),
                                ),
                                ReorderableDragStartListener(
                                  index: index,
                                  child: Container(
                                    width: 36,
                                    height: 36,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: const Color(
                                        0xFF6366F1,
                                      ).withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(
                                      Icons.drag_handle_rounded,
                                      size: 20,
                                      color: Color(0xFFA5B4FC),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                },
              ),
      ),
    );
  }
}