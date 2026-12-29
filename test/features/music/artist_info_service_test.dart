import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/music/data/services/artist_info_service.dart';

void main() {
  group('ArtistInfoService parsers', () {
    test('parses Deezer artist hit', () {
      final info = ArtistInfoService.parseDeezerArtist({
        'name': 'Arijit Singh',
        'picture_xl': 'https://img.example/a.jpg',
        'nb_fan': 1234567,
        'link': 'https://deezer.com/artist/1',
      });
      expect(info, isNotNull);
      expect(info!.name, 'Arijit Singh');
      expect(info.pictureUrl, contains('img.example'));
      expect(info.fans, 1234567);
    });

    test('parses albums and top tracks', () {
      final albums = ArtistInfoService.parseDeezerAlbums({
        'data': [
          {
            'title': 'Album One',
            'cover_xl': 'https://img.example/c.jpg',
            'release_date': '2024-03-01',
            'link': 'https://deezer.com/album/1',
            'nb_tracks': 9,
          },
        ],
      });
      expect(albums.single.title, 'Album One');
      expect(albums.single.releaseDate, '2024-03-01');
      expect(albums.single.trackCount, 9);

      final tracks = ArtistInfoService.parseDeezerTopTracks({
        'data': [
          {
            'title': 'Hit Song',
            'preview': 'https://cdn.example/p.mp3',
            'link': 'https://deezer.com/track/1',
          },
        ],
      });
      expect(tracks.single.title, 'Hit Song');
      expect(tracks.single.previewUrl, contains('cdn.example'));
    });

    test('extracts Wikipedia intro text', () {
      final bio = ArtistInfoService.parseWikipediaIntro({
        'query': {
          'pages': {
            '123': {
              'title': 'Someone',
              'extract': 'Someone is a singer. Born in 1990.',
            },
          },
        },
      });
      expect(bio, contains('Someone is a singer'));
    });

    test('null/garbage inputs are safe', () {
      expect(ArtistInfoService.parseDeezerArtist(null), isNull);
      expect(ArtistInfoService.parseDeezerAlbums(null), isEmpty);
      expect(ArtistInfoService.parseWikipediaIntro(null), '');
    });
  });
}
