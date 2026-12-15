import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/domain/entities/song_info.dart';
import 'package:makaw/features/music/presentation/pages/music_playlist_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('add-music picker can uncheck (remove) existing tracks and add new ones',
      (tester) async {
    final alpha = SongInfo(
      id: 1,
      title: 'Alpha Song',
      artist: 'Artist',
      album: 'Album',
      filePath: '/music/alpha.mp3',
      duration: 61000,
    );
    final beta = SongInfo(
      id: 2,
      title: 'Beta Song',
      artist: 'Artist',
      album: 'Album',
      filePath: '/music/beta.mp3',
      duration: 62000,
    );
    SharedPreferences.setMockInitialValues({
      'songList': jsonEncode([alpha.toJson(), beta.toJson()]),
    });

    final svc = MusicPlayerService()..debugSkipAudioPlayerPlayback = true;
    addTearDown(svc.dispose);
    await tester.runAsync(() async {
      await svc.loadCachedSongs();
    });
    expect(svc.allSongs.length, 2);
    svc.addToPlaylist('pump', alpha.id);
    expect(svc.getPlaylistSongIds('pump'), [alpha.id]);

    Future<void> pumpPage() async {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: MusicAddMusicPage(service: svc, playlistName: 'pump'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
    }

    await pumpPage();

    // Existing track starts checked and CAN be unchecked (previously greyed
    // out with onChanged: null).
    final alphaRow = find.ancestor(
      of: find.text('Alpha Song'),
      matching: find.byType(ListTile),
    );
    expect(alphaRow, findsOneWidget);
    await tester.tap(alphaRow);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Accept (check button) applies the removal.
    await tester.tap(find.widgetWithIcon(IconButton, Icons.check));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(svc.getPlaylistSongIds('pump'), isEmpty);

    // Re-open: removed track can be checked again and added back.
    await pumpPage();
    final alphaRow2 = find.ancestor(
      of: find.text('Alpha Song'),
      matching: find.byType(ListTile),
    );
    await tester.tap(alphaRow2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.widgetWithIcon(IconButton, Icons.check));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(svc.getPlaylistSongIds('pump'), [alpha.id]);
  });
}
