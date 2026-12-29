import 'package:dmusic_app/services/music_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MusicApi.scoreLyricCandidate', () {
    test('prefers original over AI cover and 0.8x versions', () {
      final original = MusicApi.scoreLyricCandidate(
        targetName: '云与海',
        targetArtist: '阿YueYue',
        candidateName: '云与海',
        candidateArtist: '阿YueYue',
      );
      final aiCover = MusicApi.scoreLyricCandidate(
        targetName: '云与海',
        targetArtist: '阿YueYue',
        candidateName: '【AI cover阿YueYue】云与海',
        candidateArtist: '开心囍Lvup',
      );
      expect(original, greaterThan(aiCover));
      expect(original, greaterThan(150));

      final normal = MusicApi.scoreLyricCandidate(
        targetName: '把回忆拼好给你',
        targetArtist: 'cici_',
        candidateName: '把回忆拼好给你',
        candidateArtist: '王贰浪',
      );
      final sped = MusicApi.scoreLyricCandidate(
        targetName: '把回忆拼好给你',
        targetArtist: 'cici_',
        candidateName: '把回忆拼好给你 (0.8x版)',
        candidateArtist: 'cici_',
      );
      expect(normal, greaterThan(0));
      expect(sped, lessThan(180));
    });

    test('rejects unrelated song titles completely', () {
      final unrelated = MusicApi.scoreLyricCandidate(
        targetName: '嚣张',
        targetArtist: 'en (王翊恩)',
        candidateName: '那么爱你也没用方辰（原版）',
        candidateArtist: '沈幼楚',
      );
      expect(unrelated, lessThan(0));
    });
  });
}