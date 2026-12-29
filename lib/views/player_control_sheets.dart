import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/player_service.dart';

enum _SleepSelectionMode { minutes, afterSong, off }

/// 睡眠定时关闭面板（方案 A：快捷胶囊 + 内嵌小时/分钟双滚轮）
class SleepTimerSheet extends StatefulWidget {
  final PlayerService playerService;
  final VoidCallback? onChanged;

  const SleepTimerSheet({
    super.key,
    required this.playerService,
    this.onChanged,
  });

  @override
  State<SleepTimerSheet> createState() => _SleepTimerSheetState();
}

class _SleepTimerSheetState extends State<SleepTimerSheet> {
  static const int _maxHours = 3;
  static const int _maxMinutes = 59;
  static const double _wheelItemExtent = 38.0;

  late int _selectedHours;
  late int _selectedMinutes;
  late _SleepSelectionMode _mode;

  late FixedExtentScrollController _hourController;
  late FixedExtentScrollController _minController;
  bool _isSyncingWheels = false;

  @override
  void initState() {
    super.initState();
    final ps = widget.playerService;
    if (ps.sleepAfterCurrentSong) {
      _mode = _SleepSelectionMode.afterSong;
      _selectedHours = 0;
      _selectedMinutes = 30;
    } else if (ps.remainingSleepSeconds > 0) {
      final totalMins = (ps.remainingSleepSeconds / 60).ceil().clamp(1, 239);
      _mode = _SleepSelectionMode.minutes;
      _selectedHours = (totalMins ~/ 60).clamp(0, _maxHours);
      _selectedMinutes = totalMins % 60;
    } else {
      _mode = _SleepSelectionMode.minutes;
      _selectedHours = 0;
      _selectedMinutes = 30;
    }
    _hourController = FixedExtentScrollController(initialItem: _selectedHours);
    _minController = FixedExtentScrollController(initialItem: _selectedMinutes);
  }

  @override
  void dispose() {
    _hourController.dispose();
    _minController.dispose();
    super.dispose();
  }

  int get _totalMinutes => _selectedHours * 60 + _selectedMinutes;

  String _formatDurationText(int hours, int mins) {
    if (hours > 0 && mins > 0) return '$hours 小时 $mins 分';
    if (hours > 0) return '$hours 小时';
    return '$mins 分钟';
  }

  String _formatExpectedStopTime() {
    if (_mode == _SleepSelectionMode.afterSong) return '当前曲目结束后停止';
    if (_mode == _SleepSelectionMode.off || _totalMinutes <= 0) return '不自动停止';
    final end = DateTime.now().add(Duration(minutes: _totalMinutes));
    final hh = end.hour.toString().padLeft(2, '0');
    final mm = end.minute.toString().padLeft(2, '0');
    return '预计 $hh:$mm 停止';
  }

  String _formatCountdown(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  void _selectQuickMinutes(int q) {
    HapticFeedback.selectionClick();
    if (q == -1) {
      setState(() => _mode = _SleepSelectionMode.afterSong);
      return;
    }
    if (q == 0) {
      setState(() => _mode = _SleepSelectionMode.off);
      return;
    }
    final h = (q ~/ 60).clamp(0, _maxHours);
    final m = q % 60;
    setState(() {
      _mode = _SleepSelectionMode.minutes;
      _selectedHours = h;
      _selectedMinutes = m;
    });
    _animateWheelsTo(h, m);
  }

  void _animateWheelsTo(int h, int m) {
    _isSyncingWheels = true;
    final futures = <Future<void>>[];
    if (_hourController.hasClients) {
      futures.add(_hourController.animateToItem(h, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic));
    }
    if (_minController.hasClients) {
      futures.add(_minController.animateToItem(m, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic));
    }
    Future.wait(futures).whenComplete(() => _isSyncingWheels = false);
  }

  void _applyAndClose() {
    final ps = widget.playerService;
    String toast;
    if (_mode == _SleepSelectionMode.afterSong) {
      ps.setSleepTimer(afterCurrentSong: true);
      toast = '已开启定时：播完当前歌曲后停止';
    } else if (_mode == _SleepSelectionMode.off || _totalMinutes <= 0) {
      ps.cancelSleepTimer();
      toast = '已取消定时关闭';
    } else {
      ps.setSleepTimer(minutes: _totalMinutes);
      toast = '已开启定时：${_formatDurationText(_selectedHours, _selectedMinutes)}';
    }
    widget.onChanged?.call();
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(toast), duration: const Duration(seconds: 1)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = _totalMinutes;
    final selectedLabel = switch (_mode) {
      _SleepSelectionMode.afterSong => '播完当前歌曲',
      _SleepSelectionMode.off => '不开启',
      _SleepSelectionMode.minutes => total > 0 ? _formatDurationText(_selectedHours, _selectedMinutes) : '不开启',
    };
    final ctaLabel = switch (_mode) {
      _SleepSelectionMode.afterSong => '开启定时（播完当前歌曲）',
      _SleepSelectionMode.off => '关闭定时',
      _SleepSelectionMode.minutes => total > 0 ? '开启定时（${_formatDurationText(_selectedHours, _selectedMinutes)}）' : '关闭定时',
    };
    const quickOptions = [
      (15, '15 分钟'),
      (30, '30 分钟'),
      (45, '45 分钟'),
      (60, '60 分钟'),
      (-1, '播完当前'),
      (0, '不开启'),
    ];

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            StreamBuilder<int>(
              stream: widget.playerService.sleepTimerStream,
              initialData: widget.playerService.sleepAfterCurrentSong ? -1 : widget.playerService.remainingSleepSeconds,
              builder: (context, snap) {
                final val = snap.data ?? 0;
                if (val == 0) return const SizedBox.shrink();
                final text = val < 0 ? '定时关闭：播完当前歌曲后停止' : '定时关闭：${_formatCountdown(val)} 后停止';
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF6366F1).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF818CF8).withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.timer_outlined, size: 16, color: Color(0xFFA5B4FC)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          text,
                          style: const TextStyle(color: Color(0xFFE0E7FF), fontSize: 12.5, fontFeatures: [FontFeature.tabularFigures()]),
                        ),
                      ),
                      GestureDetector(
                        onTap: () {
                          widget.playerService.cancelSleepTimer();
                          widget.onChanged?.call();
                          Navigator.pop(context);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已取消定时关闭'), duration: Duration(seconds: 1)),
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: Colors.redAccent.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(8)),
                          child: const Text('取消', style: TextStyle(color: Colors.redAccent, fontSize: 12, fontWeight: FontWeight.w500)),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('睡眠定时关闭', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                Text(
                  _formatExpectedStopTime(),
                  style: const TextStyle(color: Color(0xFFA5B4FC), fontSize: 12.5, fontFeatures: [FontFeature.tabularFigures()]),
                ),
              ],
            ),
            const SizedBox(height: 14),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.75,
              children: quickOptions.map((item) {
                final q = item.$1;
                final label = item.$2;
                final isSelected = (_mode == _SleepSelectionMode.afterSong && q == -1) ||
                    (_mode == _SleepSelectionMode.off && q == 0) ||
                    (_mode == _SleepSelectionMode.minutes && q == total);
                return InkWell(
                  onTap: () => _selectQuickMinutes(q),
                  borderRadius: BorderRadius.circular(12),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isSelected ? const Color(0xFF6E6BFF) : Colors.white.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: isSelected ? const Color(0xFF9A93FF) : Colors.white.withValues(alpha: 0.08)),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(color: isSelected ? Colors.white : Colors.white70, fontSize: 13, fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('自定义时长', style: TextStyle(color: Colors.white70, fontSize: 13)),
                Text(
                  selectedLabel,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              height: 132,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  IgnorePointer(
                    child: Container(
                      height: _wheelItemExtent,
                      margin: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF6E6BFF).withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF9A93FF).withValues(alpha: 0.38)),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: _buildWheel(
                          controller: _hourController,
                          count: _maxHours + 1,
                          selectedIndex: _selectedHours,
                          unit: '小时',
                          onSelected: (idx) {
                            if (_isSyncingWheels) return;
                            HapticFeedback.selectionClick();
                            setState(() {
                              _mode = _SleepSelectionMode.minutes;
                              _selectedHours = idx;
                              if (_selectedHours == 0 && _selectedMinutes == 0) {
                                _selectedMinutes = 1;
                                if (_minController.hasClients) _minController.jumpToItem(1);
                              }
                            });
                          },
                        ),
                      ),
                      Expanded(
                        child: _buildWheel(
                          controller: _minController,
                          count: _maxMinutes + 1,
                          selectedIndex: _selectedMinutes,
                          unit: '分',
                          onSelected: (idx) {
                            if (_isSyncingWheels) return;
                            HapticFeedback.selectionClick();
                            setState(() {
                              _mode = _SleepSelectionMode.minutes;
                              _selectedMinutes = idx;
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: ElevatedButton(
                onPressed: _applyAndClose,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF6E6BFF),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                ),
                child: Text(ctaLabel, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWheel({
    required FixedExtentScrollController controller,
    required int count,
    required int selectedIndex,
    required String unit,
    required ValueChanged<int> onSelected,
  }) {
    return ListWheelScrollView.useDelegate(
      controller: controller,
      itemExtent: _wheelItemExtent,
      physics: const FixedExtentScrollPhysics(),
      perspective: 0.002,
      diameterRatio: 1.5,
      onSelectedItemChanged: onSelected,
      childDelegate: ListWheelChildBuilderDelegate(
        childCount: count,
        builder: (context, index) {
          final isSel = index == selectedIndex && _mode == _SleepSelectionMode.minutes;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => controller.animateToItem(index, duration: const Duration(milliseconds: 200), curve: Curves.easeOutCubic),
            child: Center(
              child: Text(
                '$index $unit',
                style: TextStyle(
                  color: isSel ? Colors.white : Colors.white38,
                  fontSize: isSel ? 16.5 : 14,
                  fontWeight: isSel ? FontWeight.w600 : FontWeight.normal,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
/// 播放倍速设置面板（夸克同款 0.5x ～ 3.0x 横向拨动刻度尺，步进 0.1x）
class PlaybackSpeedSheet extends StatefulWidget {
  final PlayerService playerService;
  final VoidCallback? onChanged;

  const PlaybackSpeedSheet({
    super.key,
    required this.playerService,
    this.onChanged,
  });

  @override
  State<PlaybackSpeedSheet> createState() => _PlaybackSpeedSheetState();
}

class _PlaybackSpeedSheetState extends State<PlaybackSpeedSheet> {
  static const int _minSteps = 5; // 0.5x
  static const int _maxSteps = 30; // 3.0x
  static const int _totalTicks = _maxSteps - _minSteps + 1; // 26 ticks
  static const double _tickSpacing = 22.0;
  static const List<double> _quickPresets = [0.8, 1.0, 1.2, 1.5, 2.0];

  late int _currentStep;
  late ScrollController _scrollController;
  bool _isAnimatingToPreset = false;

  @override
  void initState() {
    super.initState();
    final initialRate = widget.playerService.playbackRate.clamp(0.5, 3.0);
    _currentStep = (initialRate * 10).round().clamp(_minSteps, _maxSteps);
    _scrollController = ScrollController(
      initialScrollOffset: (_currentStep - _minSteps) * _tickSpacing,
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  double get _currentSpeed => _currentStep / 10.0;

  void _applyStep(int step, {bool haptic = true}) {
    final clamped = step.clamp(_minSteps, _maxSteps);
    if (clamped == _currentStep) return;
    if (haptic) HapticFeedback.selectionClick();
    setState(() => _currentStep = clamped);
    widget.playerService.setPlaybackRate(clamped / 10.0);
    widget.onChanged?.call();
  }

  void _animateToSpeed(double speed) {
    final targetStep = (speed * 10).round().clamp(_minSteps, _maxSteps);
    final targetOffset = (targetStep - _minSteps) * _tickSpacing;
    _applyStep(targetStep, haptic: true);
    if (_scrollController.hasClients) {
      _isAnimatingToPreset = true;
      _scrollController
          .animateTo(targetOffset, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic)
          .whenComplete(() => _isAnimatingToPreset = false);
    }
  }

  void _snapToNearestTick() {
    if (_isAnimatingToPreset || !_scrollController.hasClients) return;
    final rawIdx = (_scrollController.offset / _tickSpacing).round().clamp(0, _totalTicks - 1);
    final targetOffset = rawIdx * _tickSpacing;
    if ((_scrollController.offset - targetOffset).abs() > 0.5) {
      _scrollController.animateTo(targetOffset, duration: const Duration(milliseconds: 140), curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    const sheetBg = Color(0xFF131A29);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('播放倍速设置', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                GestureDetector(
                  onTap: () => _animateToSpeed(1.0),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(999)),
                    child: const Text('恢复 1.0x', style: TextStyle(color: Color(0xFFA5B4FC), fontSize: 12)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              '${_currentSpeed.toStringAsFixed(1)}x',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 38,
                fontWeight: FontWeight.bold,
                letterSpacing: -0.5,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final halfWidth = constraints.maxWidth / 2;
                return Container(
                  height: 76,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.03),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      NotificationListener<ScrollNotification>(
                        onNotification: (notification) {
                          if (!_isAnimatingToPreset) {
                            if (notification is ScrollUpdateNotification) {
                              final rawIdx = (_scrollController.offset / _tickSpacing).round().clamp(0, _totalTicks - 1);
                              _applyStep(_minSteps + rawIdx, haptic: true);
                            } else if (notification is ScrollEndNotification) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) _snapToNearestTick();
                              });
                            }
                          }
                          return false;
                        },
                        child: SingleChildScrollView(
                          controller: _scrollController,
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          padding: EdgeInsets.symmetric(horizontal: halfWidth),
                          child: SizedBox(
                            width: (_totalTicks - 1) * _tickSpacing,
                            height: 76,
                            child: CustomPaint(
                              painter: _SpeedRulerPainter(
                                minSteps: _minSteps,
                                totalTicks: _totalTicks,
                                tickSpacing: _tickSpacing,
                                activeStep: _currentStep,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: 44,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(gradient: LinearGradient(colors: [sheetBg, sheetBg.withValues(alpha: 0)])),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 0,
                        top: 0,
                        bottom: 0,
                        width: 44,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(gradient: LinearGradient(colors: [sheetBg.withValues(alpha: 0), sheetBg])),
                          ),
                        ),
                      ),
                      IgnorePointer(
                        child: Column(
                          children: [
                            const SizedBox(height: 3),
                            Container(
                              width: 7,
                              height: 7,
                              decoration: const BoxDecoration(
                                color: Color(0xFFA7A1FF),
                                shape: BoxShape.circle,
                                boxShadow: [BoxShadow(color: Color(0xCC8B84FF), blurRadius: 8)],
                              ),
                            ),
                            Container(
                              width: 3,
                              height: 38,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(99),
                                gradient: const LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Color(0xFF9A93FF), Color(0xFF6E6BFF)],
                                ),
                                boxShadow: const [BoxShadow(color: Color(0xBB736BFF), blurRadius: 10)],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
            Row(
              children: _quickPresets.map((speed) {
                final isCur = (_currentStep == (speed * 10).round());
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: InkWell(
                      onTap: () => _animateToSpeed(speed),
                      borderRadius: BorderRadius.circular(12),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isCur ? const Color(0xFF6E6BFF) : Colors.white.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: isCur ? const Color(0xFF9A93FF) : Colors.white.withValues(alpha: 0.08)),
                        ),
                        child: Text(
                          '${speed.toStringAsFixed(1)}x',
                          style: TextStyle(
                            color: isCur ? Colors.white : Colors.white70,
                            fontWeight: isCur ? FontWeight.bold : FontWeight.normal,
                            fontSize: 13,
                            fontFeatures: const [FontFeature.tabularFigures()],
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
      ),
    );
  }
}

class _SpeedRulerPainter extends CustomPainter {
  final int minSteps;
  final int totalTicks;
  final double tickSpacing;
  final int activeStep;

  _SpeedRulerPainter({
    required this.minSteps,
    required this.totalTicks,
    required this.tickSpacing,
    required this.activeStep,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final majorPaint = Paint()..color = Colors.white.withValues(alpha: 0.56)..strokeWidth = 2.2..strokeCap = StrokeCap.round;
    final minorPaint = Paint()..color = Colors.white.withValues(alpha: 0.24)..strokeWidth = 1.6..strokeCap = StrokeCap.round;
    final activePaint = Paint()..color = const Color(0xFF9B95FF)..strokeWidth = 2.4..strokeCap = StrokeCap.round;

    for (int i = 0; i < totalTicks; i++) {
      final step = minSteps + i;
      final isMajor = step % 5 == 0;
      final isActive = step == activeStep;
      final x = i * tickSpacing;
      canvas.drawLine(
        Offset(x, isMajor ? 14.0 : 21.0),
        Offset(x, isMajor ? 41.0 : 35.0),
        isActive ? activePaint : (isMajor ? majorPaint : minorPaint),
      );
      if (isMajor) {
        final tp = TextPainter(
          text: TextSpan(
            text: '${(step / 10.0).toStringAsFixed(1)}x',
            style: TextStyle(
              color: isActive ? const Color(0xFFC7C3FF) : Colors.white.withValues(alpha: 0.45),
              fontSize: 11,
              fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, 48.0));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SpeedRulerPainter oldDelegate) =>
      oldDelegate.activeStep != activeStep || oldDelegate.totalTicks != totalTicks;
}