import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:makaw/features/media/data/services/iris_image_edit_service.dart';
import 'package:makaw/features/media/data/services/iris_ocr_service.dart';
import 'package:makaw/features/media/presentation/pages/iris_editor_page.dart';

img.Image _solid(int w, int h, int r, int g, int b, [int a = 255]) {
  final im = img.Image(width: w, height: h, numChannels: 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      im.setPixelRgba(x, y, r, g, b, a);
    }
  }
  return im;
}

({int r, int g, int b, int a}) _px(img.Image i, int x, int y) {
  final p = i.getPixel(x, y);
  return (r: p.r.toInt(), g: p.g.toInt(), b: p.b.toInt(), a: p.a.toInt());
}

img.Image _bgFixture() {
  final im = _solid(8, 8, 255, 255, 255);
  // Light-gray ring (distant from white by ~35 per channel-sum metric).
  for (var y = 2; y <= 5; y++) {
    for (var x = 2; x <= 5; x++) {
      im.setPixelRgba(x, y, 235, 235, 235, 255);
    }
  }
  // Red subject center.
  for (var y = 3; y <= 4; y++) {
    for (var x = 3; x <= 4; x++) {
      im.setPixelRgba(x, y, 255, 0, 0, 255);
    }
  }
  return im;
}

void main() {
  group('IrisImageEditService transforms', () {
    test('rotate90 swaps dimensions', () {
      final out = IrisImageEditService.rotate90(_solid(4, 2, 10, 20, 30));
      expect(out.width, 2);
      expect(out.height, 4);
    });

    test('flipHorizontal mirrors pixel order', () {
      final im = _solid(2, 1, 255, 0, 0);
      im.setPixelRgba(1, 0, 0, 0, 255, 255);
      final out = IrisImageEditService.flipHorizontal(im);
      expect(_px(out, 0, 0).b, 255);
      expect(_px(out, 1, 0).r, 255);
    });

    test('flipVertical mirrors pixel order', () {
      final im = _solid(1, 2, 255, 0, 0);
      im.setPixelRgba(0, 1, 0, 0, 255, 255);
      final out = IrisImageEditService.flipVertical(im);
      expect(_px(out, 0, 0).b, 255);
      expect(_px(out, 0, 1).r, 255);
    });

    test('crop extracts the requested region', () {
      final im = _solid(4, 4, 0, 0, 0);
      im.setPixelRgba(2, 2, 9, 99, 199, 255);
      final out = IrisImageEditService.crop(im, 1, 1, 2, 2);
      expect(out.width, 2);
      expect(out.height, 2);
      final p = _px(out, 1, 1);
      expect([p.r, p.g, p.b], [9, 99, 199]);
    });

    test('brightness slider lifts mid-gray; contrast -1 flattens to gray', () {
      final lifted = IrisImageEditService.adjust(
        _solid(2, 2, 100, 100, 100),
        brightness: 0.5,
      );
      expect(_px(lifted, 0, 0).r, greaterThan(120));

      final flat = IrisImageEditService.adjust(
        _solid(2, 2, 50, 150, 200),
        contrast: -1,
      );
      final p = _px(flat, 0, 0);
      final spread = [p.r, p.g, p.b].reduce((a, b) => a > b ? a : b) -
          [p.r, p.g, p.b].reduce((a, b) => a < b ? a : b);
      expect(spread, lessThanOrEqualTo(2));
    });

    test('grayscale equalizes channels; invert flips red to cyan-ish', () {
      final gray = IrisImageEditService.grayscale(_solid(1, 1, 200, 40, 90));
      final gp = _px(gray, 0, 0);
      expect(gp.r, gp.g);
      expect(gp.g, gp.b);

      final inv = IrisImageEditService.invert(_solid(1, 1, 255, 0, 0));
      final ip = _px(inv, 0, 0);
      expect(ip.r, lessThan(40));
      expect(ip.g, greaterThan(200));
      expect(ip.b, greaterThan(200));
    });

    test('PNG encode/decode round-trips pixels incl. alpha', () {
      final src = _solid(3, 2, 12, 34, 56, 128);
      final bytes = IrisImageEditService.encodePng(src);
      final back = IrisImageEditService.decode(bytes)!;
      expect(back.width, 3);
      expect(back.height, 2);
      final p = _px(back, 1, 1);
      expect([p.r, p.g, p.b, p.a], [12, 34, 56, 128]);
      expect(IrisImageEditService.hasAlpha(back), isTrue);
      expect(IrisImageEditService.hasAlpha(src), isTrue);
      expect(IrisImageEditService.hasAlpha(_solid(2, 2, 1, 2, 3)), isFalse);
    });
  });

  group('IrisImageEditService.removeSolidBackground', () {
    test('low tolerance keeps the near-white ring, clears corners', () {
      final out =
          IrisImageEditService.removeSolidBackground(_bgFixture(), tolerance: 8);
      expect(_px(out, 0, 0).a, 0);
      expect(_px(out, 7, 7).a, 0);
      expect(_px(out, 2, 2).a, 255);
      expect(_px(out, 3, 3).a, 255);
      expect(_px(out, 3, 3).r, 255);
    });

    test('high tolerance floods through the ring but spares the subject', () {
      final out = IrisImageEditService.removeSolidBackground(_bgFixture(),
          tolerance: 32);
      expect(_px(out, 0, 0).a, 0);
      expect(_px(out, 2, 2).a, 0);
      expect(_px(out, 3, 3).a, 255);
      expect(_px(out, 3, 3).r, 255);
      expect(IrisImageEditService.hasAlpha(out), isTrue);
    });

    test('fully enclosed subject never floods', () {
      final out =
          IrisImageEditService.removeSolidBackground(_bgFixture(), tolerance: 128);
      expect(_px(out, 3, 3).a, 255);
    });
  });

  group('IrisOcrService', () {
    test('delegates to the injected runner', () async {
      final svc = IrisOcrService(runner: (path) async => 'line one\nline two');
      expect(await svc.recognizeText('/does/not/matter.png'),
          'line one\nline two');
    });

    test('propagates runner failures', () async {
      final svc = IrisOcrService(runner: (path) async => throw StateError('boom'));
      await expectLater(svc.recognizeText('/x.png'), throwsStateError);
    });
  });

  group('IrisEditorPage', () {
    late Directory root;
    late File photo;

    setUp(() {
      root = Directory.systemTemp.createTempSync('makaw_iris_');
      final image = _solid(64, 32, 200, 60, 60);
      photo = File('${root.path}${Platform.pathSeparator}photo.png')
        ..writeAsBytesSync(IrisImageEditService.encodePng(image));
      addTearDown(() {
        for (var attempt = 0; attempt < 5; attempt++) {
          try {
            if (root.existsSync()) root.deleteSync(recursive: true);
            break;
          } catch (_) {
            sleep(const Duration(milliseconds: 100));
          }
        }
      });
    });

    testWidgets('rotate swaps dimensions and Save writes an _edited copy',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: IrisEditorPage(filePath: photo.path)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('64'), findsWidgets);

      await tester.tap(find.text('Rotate'));
      await tester.pumpAndSettle();
      expect(find.textContaining('32 × 64'), findsOneWidget);

      await tester.tap(find.byTooltip('Save edited copy'));
      await tester.pumpAndSettle();

      // Opaque edits encode as JPG (PNG only when transparency exists).
      final edited =
          File('${root.path}${Platform.pathSeparator}photo_edited.jpg');
      expect(edited.existsSync(), isTrue);
      expect(photo.existsSync(), isTrue);
      final decoded = IrisImageEditService.decode(edited.readAsBytesSync())!;
      expect(decoded.width, 32);
      expect(decoded.height, 64);
      expect(tester.takeException(), isNull);
    });

    testWidgets('OCR tool shows extracted text from the injected service',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: IrisEditorPage(
            filePath: photo.path,
            ocrService: IrisOcrService(runner: (path) async => 'Hello OCR'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Text'));
      await tester.pumpAndSettle();

      expect(find.text('Hello OCR'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
