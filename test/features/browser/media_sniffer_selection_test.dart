import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/browser/domain/entities/media_item.dart';
import 'package:makaw/features/browser/presentation/pages/media_sniffer_page.dart';

void main() {
  testWidgets(
      'Media Sniffer selection bar offers labeled Download/Delete, select-all toggle and undoable exit',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final items = [
      MediaItem(url: 'https://cdn.example/movie.mp4', type: 'video', title: 'Movie Clip'),
      MediaItem(url: 'https://cdn.example/song.mp3', type: 'audio', title: 'Song Clip'),
    ];
    final downloaded = <String>[];
    final deleted = <String>[];
    final toasts = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        theme: MakawTheme.materialDarkTheme,
        home: Scaffold(
          body: MediaSnifferPage(
            items: items,
            onDownload: (item) => downloaded.add(item.url),
            onDownloadAll: (_) {},
            onClear: () {},
            onDelete: (item) => deleted.add(item.url),
            onRename: (item, name) {},
            showToast: toasts.add,
            onStitch: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();

    // Enter select mode through the header overflow -> Select All.
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select All'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.text('Deselect all'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    expect(find.byTooltip('Close selection'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    expect(downloaded, [
      'https://cdn.example/movie.mp4',
      'https://cdn.example/song.mp3',
    ]);
    expect(toasts.last, contains('2 items'));
    expect(find.text('Media Sniffer'), findsOneWidget);

    // Explicit Select enters with 0 selected and shows visible scope.
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(find.text('0 selected'), findsOneWidget);
    expect(find.text('of 2 found'), findsOneWidget);
    final downloadBtn = tester.widget<OutlinedButton>(
      find.ancestor(of: find.text('Download'), matching: find.byType(OutlinedButton)),
    );
    expect(downloadBtn.onPressed, isNull);

    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(deleted, ['https://cdn.example/movie.mp4']);
    expect(toasts.last, contains('Removed 1 item'));
    expect(find.text('Movie Clip'), findsNothing);
    expect(find.text('Song Clip'), findsOneWidget);

    // Select all then deselect all toggles within selection mode.
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select All'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Deselect all'), findsOneWidget);
    await tester.tap(find.text('Deselect all'));
    await tester.pumpAndSettle();
    expect(find.text('0 selected'), findsOneWidget);
    expect(find.text('Select all'), findsOneWidget);

    await tester.tap(find.byTooltip('Close selection'));
    await tester.pumpAndSettle();
    expect(find.text('Media Sniffer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
