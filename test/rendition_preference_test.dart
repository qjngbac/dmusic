import 'dart:io';
import 'package:dmusic_app/models/song.dart';
import 'package:dmusic_app/services/rendition_preference_service.dart';
import 'package:flutter_test/flutter_test.dart';

Song track(String id, {String artist = 'Artist', String name = 'Track', int duration = 180}) => Song(
  id: id, name: name, artist: artist, album: 'Album', source: 'QQ音乐', durationSeconds: duration);

void main() {
  test('saved rendition survives reload and never collides with another performer', () async {
    final directory = await Directory.systemTemp.createTemp('dmusic-rendition-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/preferences.json');
    final preferences = RenditionPreferenceService(file: file);
    final live = track('live', name: 'Track (Live)');
    await preferences.setPreferred(live);
    final reloaded = RenditionPreferenceService(file: file);
    await reloaded.init();
    expect(reloaded.preferredFor(track('studio'))?.key, live.key);
    expect(reloaded.preferredFor(track('other', artist: 'Other Artist')), isNull);
    expect(reloaded.choose(track('studio'), [track('studio')]).key, live.key);
    expect(reloaded.choose(track('studio'), [track('studio')], allowOffList: false).id, 'studio');
  });

  test('automatic replacement for a pin requires recording evidence', () async {
    final directory = await Directory.systemTemp.createTemp('dmusic-rendition-');
    addTearDown(() => directory.delete(recursive: true));
    final preferences = RenditionPreferenceService(file: File('${directory.path}/p.json'));
    final live = track('live', name: 'Track (Live 2024)');
    await preferences.setPreferred(live);
    final studio = track('studio');
    final anotherLive = track('other', name: 'Track (Live 2023)');
    expect(preferences.choose(studio, [studio, anotherLive]).key, live.key);
    final sameLive = track('same', name: 'Track (Live 2024)');
    expect(preferences.choose(studio, [studio, sameLive]).key, sameLive.key);
  });
}
