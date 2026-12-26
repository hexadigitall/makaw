import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/media/data/services/image_viewer_service.dart';
import 'package:makaw/features/media/presentation/pages/image_viewer_page.dart';

/// 1x1 transparent PNG.
const _png1x1 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=';

void main() {
  group('Iris standalone viewer (initialImagePath)', () {
    testWidgets(
        'opens the photo in the viewer without scanning the library',
        (tester) async {
      final dir = Directory.systemTemp.createTempSync('iris_standalone_');
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final photo = File('${dir.path}/standalone.png')
        ..writeAsBytesSync(base64Decode(_png1x1));
      // A second photo exists in the same folder: a gallery scan would
      // complete and see it. The standalone viewer must NOT scan.
      File('${dir.path}/other.png')
          .writeAsBytesSync(base64Decode(_png1x1));

      final svc = ImageViewerService()..debugScanRootsOverride = [dir.path];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            imageViewerServiceProvider.overrideWith((_) => svc),
          ],
          child: MaterialApp(
            theme: MakawTheme.materialDarkTheme,
            home: ImageViewerWidget(initialImagePath: photo.path),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Viewer landed on the requested photo...
      expect(find.text('standalone.png'), findsOneWidget);
      // ...and no background library scan was triggered behind it.
      expect(svc.hasCompletedScan, isFalse);
      expect(svc.isScanning, isFalse);
      expect(svc.allImages, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
