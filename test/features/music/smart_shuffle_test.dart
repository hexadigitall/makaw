import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/music/application/smart_shuffle.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/domain/entities/song_info.dart';
import 'package:shared_preferences/shared_preferences.dart';

SongInfo _song(
  int id, {
  String? artist,
  String? album,
  int durationMs = 200000,
}) {
  return SongInfo(
    id: id,
    title: 'Track $id',
    artist: artist ?? 'Artist $id',
    album: album ?? 'Album $id',
    filePath: '/music/track$id.mp3',
    duration: durationMs,
  );
}

List<SongInfo> _threeArtists() => [
      for (var i = 0; i < 6; i++) _song(i, artist: 'Alpha', album: 'A$i'),
      for (var i = 6; i < 12; i++) _song(i, artist: 'Beta', album: 'B$i'),
      for (var i = 12; i < 18; i++) _song(i, artist: 'Gamma', album: 'G$i'),
    ];

int _durClass(SongInfo s) {
  final sec = s.duration ~/ 1000;
  return sec < 120 ? 0 : (sec > 360 ? 2 : 1);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SmartShuffle.order', () {
    test('is deterministic for a seed and returns a permutation', () {
      final songs = _threeArtists();
      final a = SmartShuffle.order(songs, random: Random(42));
      final b = SmartShuffle.order(songs, random: Random(42));
      expect(a.map((s) => s.id).toList(), b.map((s) => s.id).toList());
      expect(a.map((s) => s.id).toSet(), songs.map((s) => s.id).toSet());
      expect(a.length, songs.length);
    });

    test('never repeats an artist within distance two when avoidable', () {
      final songs = _threeArtists();
      for (var seed = 1; seed <= 12; seed++) {
        final out = SmartShuffle.order(songs, random: Random(seed));
        for (var i = 0; i < out.length; i++) {
          for (var j = i + 1; j <= i + 2 && j < out.length; j++) {
            expect(
              out[j].artist,
              isNot(out[i].artist),
              reason: 'seed $seed positions $i,$j both ${out[i].artist}',
            );
          }
        }
      }
    });

    test('favorites land earlier on average', () {
      final songs = [for (var i = 0; i < 20; i++) _song(i)];
      final favs = {3, 14};
      var favSum = 0.0;
      var otherSum = 0.0;
      const trials = 20;
      for (var seed = 1; seed <= trials; seed++) {
        final out = SmartShuffle.order(
          songs,
          random: Random(seed),
          favoriteIds: favs,
        );
        for (var i = 0; i < out.length; i++) {
          if (favs.contains(out[i].id)) {
            favSum += i;
          } else {
            otherSum += i;
          }
        }
      }
      expect(favSum / (trials * favs.length),
          lessThan(otherSum / (trials * (songs.length - favs.length))));
    });

    test('recently played songs are demoted', () {
      final now = 1700000000000;
      final songs = [for (var i = 0; i < 20; i++) _song(i)];
      final lastPlayed = {
        songs[0].filePath: now - 10 * 60 * 1000,
      };
      var sum = 0;
      const trials = 20;
      for (var seed = 1; seed <= trials; seed++) {
        final out = SmartShuffle.order(
          songs,
          random: Random(seed),
          lastPlayedMs: lastPlayed,
          nowMs: now,
        );
        sum += out.indexWhere((s) => s.id == 0);
      }
      expect(sum / trials, greaterThan(8));
    });

    test('caps same-duration-class runs at two when avoidable', () {
      final songs = [
        for (var i = 0; i < 6; i++) _song(i, durationMs: 60000),
        for (var i = 6; i < 12; i++) _song(i, durationMs: 200000),
        for (var i = 12; i < 18; i++) _song(i, durationMs: 400000),
      ];
      for (var seed = 1; seed <= 8; seed++) {
        final out = SmartShuffle.order(songs, random: Random(seed));
        for (var i = 0; i + 2 < out.length; i++) {
          final c = _durClass(out[i]);
          expect(
            _durClass(out[i + 1]) == c && _durClass(out[i + 2]) == c,
            isFalse,
            reason: 'seed $seed run of class $c at $i',
          );
        }
      }
    });

    test('unknown artists never block each other; tiny queues are safe', () {
      final songs = [
        for (var i = 0; i < 6; i++) _song(i, artist: '', album: ''),
      ];
      final out = SmartShuffle.order(songs, random: Random(3));
      expect(out.map((s) => s.id).toSet(), songs.map((s) => s.id).toSet());

      expect(SmartShuffle.order(const [], random: Random(1)), isEmpty);
      final one = [_song(1)];
      expect(SmartShuffle.order(one, random: Random(1)).single.id, 1);
      final two = SmartShuffle.order([_song(1), _song(2)], random: Random(5));
      expect(two.map((s) => s.id).toSet(), {1, 2});
    });

    test('large queues fall back gracefully and stay permutations', () {
      final songs = [for (var i = 0; i < 3001; i++) _song(i)];
      final out = SmartShuffle.order(songs, random: Random(7));
      expect(out.length, 3001);
      expect(out.map((s) => s.id).toSet(), songs.map((s) => s.id).toSet());
    });
  });

  group('MusicPlayerService smart-shuffle default', () {
    test('defaults to smart shuffle and persists serial opt-out', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = MusicPlayerService()..debugSkipAudioPlayerPlayback = true;
      await svc.init();
      expect(svc.isShuffled, isTrue, reason: 'fresh installs smart-shuffle');

      SharedPreferences.setMockInitialValues({'music_shuffle_mode': 'serial'});
      final svc2 = MusicPlayerService()..debugSkipAudioPlayerPlayback = true;
      await svc2.init();
      expect(svc2.isShuffled, isFalse);
    });

    test('playShuffled smart-orders; toggle restores serial order', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = MusicPlayerService()..debugSkipAudioPlayerPlayback = true;
      await svc.init();
      final songs = _threeArtists();

      svc.playShuffled(songs);
      expect(svc.isShuffled, isTrue);
      expect(svc.queue.map((s) => s.id).toSet(), songs.map((s) => s.id).toSet());
      expect(svc.queue.length, songs.length);

      svc.toggleShuffle();
      expect(svc.isShuffled, isFalse);
      expect(
        svc.queue.map((s) => s.id).toList(),
        songs.map((s) => s.id).toList(),
        reason: 'serial restores the original list order',
      );

      svc.toggleShuffle();
      expect(svc.isShuffled, isTrue);
      expect(svc.queue.map((s) => s.id).toSet(), songs.map((s) => s.id).toSet());
    });

    test('playSong from a large list sets queue and current song (device regression guard)', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = MusicPlayerService()..debugSkipAudioPlayerPlayback = true;
      await svc.init();
      final songs = [for (var i = 0; i < 205; i++) _song(i)];

      svc.playSong(0, fromList: songs);
      expect(svc.hasQueue, isTrue);
      expect(svc.currentSong?.id, songs.first.id);
      expect(svc.queue.length, songs.length);

      // Cached songs whose ids all defaulted to 0 must not break playback.
      final zeroIdSongs = [
        for (var i = 0; i < 205; i++)
          SongInfo(
            id: 0,
            title: 'Track $i',
            artist: 'Artist $i',
            album: 'Album $i',
            filePath: '/music/track$i.mp3',
            duration: 200000,
          ),
      ];
      final svc2 = MusicPlayerService()..debugSkipAudioPlayerPlayback = true;
      await svc2.init();
      svc2.playSong(0, fromList: zeroIdSongs);
      expect(svc2.hasQueue, isTrue);
      expect(svc2.currentSong, isNotNull);
    });
  });
}
