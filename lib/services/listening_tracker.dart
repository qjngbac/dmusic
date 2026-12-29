import 'dart:async';
import 'dart:math';

import 'listening_stats_service.dart';

typedef _Track = ({
  String key,
  String title,
  String artist,
  String album,
  String coverUrl,
  String? playlistId,
  String playlistName,
});
typedef _ListeningInput = ({
  ListeningSource source,
  String quality,
  String requestedQuality,
});
typedef _SampleKey = ({
  DateTime day,
  int? hour,
  String song,
  String? playlistId,
  String? sessionId,
  ListeningSource source,
  String quality,
  String requestedQuality,
});

/// Converts continuous playback progress into wall-clock listening time.
class ListeningTracker {
  ListeningTracker({
    required int Function() generation,
    required Future<void> Function(List<ListeningSample>, int) append,
    DateTime Function()? clock,
    Duration Function()? elapsed,
  }) : _generation = generation,
       // The injected writer is a public constructor argument.
       // ignore: prefer_initializing_formals
       _append = append,
       _clock = clock ?? DateTime.now,
       _elapsed = elapsed ?? _startClock(),
       _observedGeneration = generation();

  final int Function() _generation;
  final Future<void> Function(List<ListeningSample>, int) _append;
  final DateTime Function() _clock;
  final Duration Function() _elapsed;
  final _pending = <_SampleKey, ListeningSample>{};
  Future<void>? _writing;
  int _observedGeneration;
  _Track? _track;
  int _heardMs = 0;
  int _lastDurationMs = 0;
  bool _counted = false;
  bool _ended = false;
  bool _hadSeek = false;
  bool _singleRepeatPending = false;
  _ListeningInput? _lastHeardInput;
  Duration? _lastHeardEnd;
  String? _sessionId;
  int _sessionSequence = 0;
  Duration _lastWrite = Duration.zero;
  ({Duration position, Duration elapsed, double rate, _ListeningInput input})?
  _previous;

  static Duration Function() _startClock() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  void begin(
    String key,
    String title,
    String artist, {
    bool continuing = false,
    String album = '',
    String coverUrl = '',
    String? playlistId,
    String playlistName = '',
    bool startedMidTrack = false,
    bool singleRepeat = false,
  }) {
    _syncGeneration();
    breakProgress();
    if (!continuing || _track?.key != key) {
      _heardMs = 0;
      _lastDurationMs = 0;
      _counted = false;
      _ended = startedMidTrack;
      _hadSeek = false;
      _singleRepeatPending = singleRepeat;
      _lastHeardInput = null;
    }
    _track = (
      key: key,
      title: title,
      artist: artist,
      album: album,
      coverUrl: coverUrl.trim().isNotEmpty
          ? coverUrl.trim()
          : (_track?.key == key ? _track!.coverUrl : ''),
      playlistId: playlistId,
      playlistName: playlistName,
    );
  }

  void breakProgress() => _previous = null;

  void markUserSeek() {
    _hadSeek = true;
    breakProgress();
  }

  void abandonPlayback() {
    _ended = true;
    _singleRepeatPending = false;
    breakProgress();
  }

  bool markNaturalCompletion() => _recordEnd(natural: true);

  void markManualSkip() => _recordEnd(natural: false);

  bool _recordEnd({required bool natural}) {
    _syncGeneration();
    if (_ended) return false;
    abandonPlayback();
    final track = _track;
    final input = _lastHeardInput;
    if (track == null || input == null) return false;
    if (natural) {
      // Allow minor adjustments or backward seeks as long as >= 70% of the
      // track was actually listened to continuously.
      if (_hadSeek &&
          (_lastDurationMs <= 0 || _heardMs < (_lastDurationMs * 0.7).round())) {
        return false;
      }
    } else if (_heardMs >= 10000) {
      return false;
    }

    _addSample(
      _clock().toLocal(),
      track,
      input,
      completedPlays: natural ? 1 : 0,
      quickSkips: natural ? 0 : 1,
    );
    unawaited(flush());
    return true;
  }

  void _syncGeneration() {
    final generation = _generation();
    if (generation == _observedGeneration) return;
    _observedGeneration = generation;
    _pending.clear();
    _heardMs = 0;
    _lastDurationMs = 0;
    _counted = false;
    _ended = true;
    _hadSeek = false;
    _singleRepeatPending = false;
    _lastHeardInput = null;
    _lastHeardEnd = null;
    _sessionId = null;
    breakProgress();
  }

  void observe({
    required Duration position,
    required Duration duration,
    required double rate,
    required ListeningSource source,
    required String quality,
    String requestedQuality = '',
  }) {
    _syncGeneration();
    final track = _track;
    if (track == null || !rate.isFinite || rate <= 0) {
      breakProgress();
      return;
    }
    final elapsed = _elapsed();
    final input = (
      source: source,
      quality: quality,
      requestedQuality: requestedQuality,
    );
    final previous = _previous;
    _previous = (
      position: position,
      elapsed: elapsed,
      rate: rate,
      input: input,
    );
    if (previous == null || previous.rate != rate || previous.input != input) {
      return;
    }

    final elapsedMs = (elapsed - previous.elapsed).inMilliseconds;
    final deltaMs = (position - previous.position).inMilliseconds;
    // A missed long interval or a discontinuous position is not evidence of
    // continuous playback; the new position becomes the next baseline.
    if (elapsedMs <= 0 || elapsedMs > 5000 || deltaMs <= 0) return;
    final expected = elapsedMs * rate;
    if ((deltaMs - expected).abs() > max(160, expected * .35)) return;
    final heard = min(elapsedMs, (deltaMs / rate).round());
    if (heard <= 0) return;

    final durationMs = duration.inMilliseconds;
    if (durationMs > 0) _lastDurationMs = durationMs;
    final threshold = durationMs > 0
        ? min(30000, max(1, durationMs ~/ 2))
        : 30000;
    final repeatThreshold = min(10000, threshold);
    final end = DateTime.fromMillisecondsSinceEpoch(
      _clock().millisecondsSinceEpoch,
    );
    var cursor = end.subtract(Duration(milliseconds: heard));
    final lastHeardEnd = _lastHeardEnd;
    if (lastHeardEnd == null ||
        elapsed - Duration(milliseconds: heard) - lastHeardEnd >
            const Duration(minutes: 10)) {
      _sessionId = '${cursor.millisecondsSinceEpoch}-${++_sessionSequence}';
    }
    _lastHeardEnd = elapsed;
    _lastHeardInput = input;
    while (cursor.isBefore(end)) {
      final nextHour = cursor.add(
        Duration(
          milliseconds:
              3600000 -
              (cursor.minute * 60000 +
                  cursor.second * 1000 +
                  cursor.millisecond),
        ),
      );
      final stop = nextHour.isBefore(end) ? nextHour : end;
      final ms = stop.difference(cursor).inMilliseconds;
      _heardMs += ms;
      final counted = !_counted && _heardMs >= threshold;
      _counted |= counted;
      final commitRepeat =
          _singleRepeatPending && _heardMs >= repeatThreshold;
      if (commitRepeat) _singleRepeatPending = false;
      _addSample(
        cursor,
        track,
        input,
        listenedMs: ms,
        plays: counted ? 1 : 0,
        singleRepeats: commitRepeat ? 1 : 0,
      );
      cursor = stop;
    }
    if (elapsed - _lastWrite >= const Duration(seconds: 25)) {
      unawaited(flush());
    }
  }

  void _addSample(
    DateTime at,
    _Track track,
    _ListeningInput input, {
    int listenedMs = 0,
    int plays = 0,
    int completedPlays = 0,
    int quickSkips = 0,
    int singleRepeats = 0,
  }) => _accumulate(
    ListeningSample(
      at: at,
      songKey: track.key,
      title: track.title,
      artist: track.artist,
      album: track.album,
      coverUrl: track.coverUrl,
      playlistId: track.playlistId,
      playlistName: track.playlistName,
      listenedMs: listenedMs,
      plays: plays,
      hour: at.hour,
      sessionId: _sessionId,
      source: input.source,
      quality: input.quality,
      requestedQuality: input.requestedQuality,
      completedPlays: completedPlays,
      quickSkips: quickSkips,
      singleRepeats: singleRepeats,
    ),
  );

  void _accumulate(ListeningSample sample) {
    final at = sample.at;
    final key = (
      day: DateTime(at.year, at.month, at.day),
      hour: sample.hour,
      song: sample.songKey,
      playlistId: sample.playlistId,
      sessionId: sample.sessionId,
      source: sample.source,
      quality: sample.quality,
      requestedQuality: sample.requestedQuality,
    );
    final old = _pending[key];
    _pending[key] = old == null
        ? sample
        : ListeningSample(
            at: at.isBefore(old.at) ? at : old.at,
            songKey: sample.songKey,
            title: sample.title.isNotEmpty ? sample.title : old.title,
            artist: sample.artist.isNotEmpty ? sample.artist : old.artist,
            album: sample.album.isNotEmpty ? sample.album : old.album,
            coverUrl: sample.coverUrl.isNotEmpty ? sample.coverUrl : old.coverUrl,
            playlistId: sample.playlistId,
            playlistName: sample.playlistName,
            listenedMs: old.listenedMs + sample.listenedMs,
            plays: old.plays + sample.plays,
            hour: sample.hour,
            sessionId: sample.sessionId,
            source: sample.source,
            quality: sample.quality,
            requestedQuality: sample.requestedQuality,
            completedPlays: old.completedPlays + sample.completedPlays,
            quickSkips: old.quickSkips + sample.quickSkips,
            singleRepeats: old.singleRepeats + sample.singleRepeats,
          );
  }

  Future<void> flush() async {
    _syncGeneration();
    final active = _writing;
    if (active != null) await active;
    _syncGeneration();
    if (_pending.isEmpty) return;
    final existing = _writing;
    if (existing != null) return existing;
    final batch = _pending.values.toList();
    final generation = _observedGeneration;
    _pending.clear();
    _lastWrite = _elapsed();
    final write = _save(batch, generation);
    _writing = write;
    try {
      await write;
    } finally {
      if (identical(_writing, write)) _writing = null;
    }
  }

  Future<void> _save(List<ListeningSample> batch, int generation) async {
    try {
      await _append(batch, generation);
    } on FormatException {
      // Storage file is malformed until cleared; drop retrying stale batches
      // rather than growing memory indefinitely every flush interval.
    } catch (_) {
      // A transient report write failure must not affect playback or resurrect
      // cleared data.
      if (generation == _generation() && _pending.length < 500) {
        for (final sample in batch) {
          _accumulate(sample);
        }
      }
    }
  }
}
