import 'dart:convert';
import 'dart:io';
import 'package:dmusic_app/services/replay_gain.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> taggedFlac(List<String> tags) {
  List<int> le(int n) => [
    n & 255,
    (n >> 8) & 255,
    (n >> 16) & 255,
    (n >> 24) & 255,
  ];
  final body = <int>[...le(0), ...le(tags.length)];
  for (final tag in tags) {
    final data = utf8.encode(tag);
    body.addAll([...le(data.length), ...data]);
  }
  return [
    ...'fLaC'.codeUnits,
    0x84,
    (body.length >> 16) & 255,
    (body.length >> 8) & 255,
    body.length & 255,
    ...body,
  ];
}

void main() {
  test('uses track ReplayGain, never album gain or invented loudness', () {
    expect(
      ReplayGain.parse(taggedFlac(['REPLAYGAIN_TRACK_GAIN=-6 dB']))?.gain,
      closeTo(0.501187, 0.00001),
    );
    expect(
      ReplayGain.parse(taggedFlac(['REPLAYGAIN_ALBUM_GAIN=-8 dB'])),
      isNull,
    );
    expect(
      ReplayGain.parse(taggedFlac(['REPLAYGAIN_TRACK_GAIN=NaN dB'])),
      isNull,
    );
    expect(
      ReplayGain.parse(taggedFlac(['REPLAYGAIN_TRACK_GAIN=-999 dB'])),
      isNull,
    );
  });
  test('never amplifies and limits tagged peak', () {
    expect(
      ReplayGain.parse(taggedFlac(['REPLAYGAIN_TRACK_GAIN=9 dB']))?.gain,
      1,
    );
    expect(
      ReplayGain.parse(
        taggedFlac(['REPLAYGAIN_TRACK_GAIN=0 dB', 'REPLAYGAIN_TRACK_PEAK=2']),
      )?.gain,
      0.5,
    );
  });
  test('reads ID3 TXXX track gain and rejects truncated metadata', () {
    final text = [
      0,
      ...'REPLAYGAIN_TRACK_GAIN'.codeUnits,
      0,
      ...'-6 dB'.codeUnits,
    ];
    final frame = [...'TXXX'.codeUnits, 0, 0, 0, text.length, 0, 0, ...text];
    final tag = [...'ID3'.codeUnits, 3, 0, 0, 0, 0, 0, frame.length, ...frame];
    expect(ReplayGain.parse(tag)?.gain, closeTo(0.501187, 0.00001));
    expect(ReplayGain.parse(tag.sublist(0, tag.length - 2)), isNull);
  });
  test('reads Unicode ID3 track gain in either byte order', () {
    for (final little in [true, false]) {
      final bom = little ? [0xff, 0xfe] : [0xfe, 0xff];
      List<int> utf16(String value) => [
        for (final unit in value.codeUnits)
          ...(little ? [unit, 0] : [0, unit]),
      ];
      final text = [1, ...bom, ...utf16('REPLAYGAIN_TRACK_GAIN'), 0, 0, ...bom, ...utf16('-6 dB')];
      final frame = [...'TXXX'.codeUnits, 0, 0, 0, text.length, 0, 0, ...text];
      final tag = [...'ID3'.codeUnits, 3, 0, 0, 0, 0, 0, frame.length, ...frame];
      expect(ReplayGain.parse(tag)?.gain, closeTo(0.501187, 0.00001));
    }
  });
  test(
    'bounded metadata cache invalidates when a local file changes',
    () async {
      final dir = await Directory.systemTemp.createTemp('replay-gain-');
      try {
        final file = File('${dir.path}/test.flac');
        await file.writeAsBytes(taggedFlac(['REPLAYGAIN_TRACK_GAIN=-6 dB']));
        expect((await ReplayGain.read(file))?.gain, closeTo(0.501187, 0.00001));
        await file.writeAsBytes(
          taggedFlac(['REPLAYGAIN_TRACK_GAIN=-12.00 dB']),
        );
        expect(
          (await ReplayGain.read(file))?.gain,
          closeTo(0.2511886, 0.00001),
        );
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
}
