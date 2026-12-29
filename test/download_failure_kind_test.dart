import 'package:dmusic_app/models/song.dart';
import 'package:dmusic_app/services/download_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DownloadTask task(String status) => DownloadTask(song: Song(id: '1', name: 'Song', artist: 'Artist', album: '', source: 'QQ音乐'), status: status);
  test('only network failures and interruptions qualify for safe batch retry', () {
    for (final status in ['下载失败：网络连接中断或不可用', '下载失败：请求超时', '未完成 (点击恢复)', '已暂停 (点击恢复)']) {
      expect(task(status).canResumeSafely, isTrue, reason: status);
    }
    for (final status in ['下载失败：返回内容为试听片段', '版权限制', '下载失败：未找到符合所选音质的完整音源', '本地文件缺失', '下载失败：未知错误', '已完成']) {
      expect(task(status).canResumeSafely, isFalse, reason: status);
    }
    expect(task('下载失败：实际音质未达到所选规格').failureKind, DownloadFailureKind.quality);
    expect(task('下载失败：已有文件音质不符或为试听片段').failureKind, DownloadFailureKind.local);
  });

  test('failure messages containing 重试 are not treated as active downloads', () {
    for (final status in [
      '下载失败：网络连接中断或不可用，请检查网络后重试 (点击换源)',
      '下载失败：网络连接或音频传输超时，请稍后重试 (点击换源)',
      '下载失败：下载或保存失败，请稍后重试 (点击换源)',
    ]) {
      expect(task(status).isActive, isFalse, reason: status);
    }
    for (final status in ['等待中', '下载中', '解析链接...', '切换全网备选源重试...']) {
      expect(task(status).isActive, isTrue, reason: status);
    }
  });

  test('network interruption failure is classified as failed, not interrupted', () {
    final t = task('下载失败：网络连接中断或不可用，请检查网络后重试 (点击换源)');
    expect(t.isFailed, isTrue);
    expect(t.isInterrupted, isFalse);
    expect(t.isActive, isFalse);
    expect(t.canResumeSafely, isTrue);

    final paused = task('已暂停 (点击恢复)');
    expect(paused.isFailed, isFalse);
    expect(paused.isInterrupted, isTrue);
    expect(paused.canResumeSafely, isTrue);

    final appInterrupted = task('未完成 (点击恢复)');
    expect(appInterrupted.isFailed, isFalse);
    expect(appInterrupted.isInterrupted, isTrue);
    expect(appInterrupted.canResumeSafely, isTrue);
  });
}
