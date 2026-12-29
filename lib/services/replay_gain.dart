import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Uses only explicit track ReplayGain tags; no loudness is inferred from size,
/// codec, catalog metadata or sample snippets. Never amplifies the signal.
class ReplayGain {
  final double gain;
  const ReplayGain._(this.gain);
  static const _limit = 256 * 1024;
  static final _cache =
      <String, ({int size, int modified, ReplayGain? value})>{};

  static Future<ReplayGain?> read(File file) async {
    RandomAccessFile? reader;
    try {
      final stat = await file.stat();
      final cached = _cache[file.path];
      if (cached != null &&
          cached.size == stat.size &&
          cached.modified == stat.modified.microsecondsSinceEpoch) {
        return cached.value;
      }
      reader = await file.open();
      final value = parse(await reader.read(min(stat.size, _limit)));
      _cache.remove(file.path);
      if (_cache.length >= 64) _cache.remove(_cache.keys.first);
      _cache[file.path] = (
        size: stat.size,
        modified: stat.modified.microsecondsSinceEpoch,
        value: value,
      );
      return value;
    } catch (_) {
      return null;
    } finally {
      await reader?.close();
    }
  }

  static String? _id3Text(List<int> payload) {
    if (payload.isEmpty) return null;
    switch (payload.first) {
      case 0:
        return latin1.decode(payload.sublist(1));
      case 3:
        return utf8.decode(payload.sublist(1));
      case 1:
      case 2:
        if (payload.length.isEven) return null;
        var cursor = 1;
        var littleEndian = false;
        if (payload.first == 1) {
          if (payload.length < 3) return null;
          final bom = (payload[1] << 8) | payload[2];
          if (bom != 0xfeff && bom != 0xfffe) return null;
          littleEndian = bom == 0xfffe;
          cursor += 2;
        }
        final units = <int>[];
        for (; cursor + 1 < payload.length; cursor += 2) {
          final a = payload[cursor];
          final b = payload[cursor + 1];
          final unit = littleEndian ? (b << 8) | a : (a << 8) | b;
          // The value can repeat the BOM after the description terminator.
          if (unit == 0xfeff) continue;
          units.add(unit);
        }
        return String.fromCharCodes(units);
      default:
        return null;
    }
  }

  static ReplayGain? parse(List<int> bytes) {
    if (bytes.length > _limit) return null;
    final tags = <String, String>{};
    int number(int at, int count, {bool little = false, bool sync = false}) {
      if (at < 0 || at + count > bytes.length) throw const FormatException();
      var n = 0;
      for (var i = 0; i < count; i++) {
        final b = bytes[at + (little ? count - i - 1 : i)];
        if (sync && b > 127) throw const FormatException();
        n = (n << (sync ? 7 : 8)) | b;
      }
      return n;
    }

    void tag(String key, String value) =>
        tags[key.toUpperCase().trim()] = value.trim();
    try {
      if (bytes.length >= 8 &&
          ascii.decode(bytes.take(4).toList(), allowInvalid: true) == 'fLaC') {
        var at = 4;
        while (at + 4 <= bytes.length) {
          final type = bytes[at] & 127;
          final last = bytes[at] & 128 != 0;
          final end = at + 4 + number(at + 1, 3);
          if (end > bytes.length) break;
          if (type == 4) {
            var cursor = at + 4;
            cursor += 4 + number(cursor, 4, little: true);
            final count = number(cursor, 4, little: true);
            cursor += 4;
            for (var i = 0; i < count; i++) {
              final size = number(cursor, 4, little: true);
              cursor += 4;
              if (cursor + size > end) throw const FormatException();
              final text = utf8.decode(bytes.sublist(cursor, cursor + size));
              final split = text.indexOf('=');
              if (split > 0) {
                tag(text.substring(0, split), text.substring(split + 1));
              }
              cursor += size;
            }
          }
          if (last) break;
          at = end;
        }
      } else if (bytes.length >= 10 &&
          String.fromCharCodes(bytes.take(3)) == 'ID3' &&
          (bytes[3] == 3 || bytes[3] == 4) &&
          bytes[5] == 0) {
        // Unsupported extended/unsynchronized frames are ignored rather than guessed.
        final end = 10 + number(6, 4, sync: true);
        var at = 10;
        while (at + 10 <= min(end, bytes.length)) {
          final id = String.fromCharCodes(bytes.sublist(at, at + 4));
          final size = number(at + 4, 4, sync: bytes[3] == 4);
          final next = at + 10 + size;
          if (size == 0 || next > min(end, bytes.length)) break;
          if (id == 'TXXX' && number(at + 8, 2) == 0) {
            final text = _id3Text(bytes.sublist(at + 10, next));
            if (text != null) {
              final split = text.indexOf('\u0000');
              if (split > 0) {
                tag(
                  text.substring(0, split),
                  text.substring(split + 1).replaceAll('\u0000', ''),
                );
              }
            }
          }
          at = next;
        }
      }
      final raw = tags['REPLAYGAIN_TRACK_GAIN'];
      if (raw == null) return null;
      final match = RegExp(
        r'^([+-]?(?:\d+(?:\.\d*)?|\.\d+))\s*(?:dB)?$',
        caseSensitive: false,
      ).firstMatch(raw);
      final db = match == null ? null : double.tryParse(match[1]!);
      if (db == null || !db.isFinite || db < -60 || db > 30) return null;
      var gain = min(1.0, pow(10, db / 20).toDouble());
      final peak = double.tryParse(tags['REPLAYGAIN_TRACK_PEAK'] ?? '');
      if (peak != null && peak.isFinite && peak > 1) gain = min(gain, 1 / peak);
      return ReplayGain._(gain);
    } catch (_) {
      return null;
    }
  }
}
