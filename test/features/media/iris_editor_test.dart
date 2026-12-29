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

    test('applyAdjustValues: neutral is identity; brightness applies once', () {
      final src = _solid(2, 2, 100, 100, 100);
      final neutral = IrisImageEditService.applyAdjustValues(src);
      expect(_px(neutral, 0, 0).r, 100);
      final once = IrisImageEditService.applyAdjustValues(src, brightness: 0.5);
      final twice = IrisImageEditService.applyAdjustValues(once, brightness: 0.5);
      // Single pass scales mid-gray 100 by 1.5 → 150; a second pass is
      // visibly higher. (Before the clone fix these were the same object,
      // which is exactly the compounding bug.)
      expect(_px(once, 0, 0).r, inInclusiveRange(130, 170));
      expect(_px(once, 0, 0).r, lessThan(_px(twice, 0, 0).r));
      // And the input was not mutated by the call.
      expect(_px(src, 0, 0).r, 100);
    });

    test('mutating package filters are cloned — inputs never change', () {
      final src = _solid(2, 2, 200, 60, 60);
      IrisImageEditService.grayscale(src);
      IrisImageEditService.sepia(src);
      IrisImageEditService.invert(src);
      IrisImageEditService.adjust(src, brightness: 0.5, contrast: 0.5);
      IrisImageEditService.applyPreset(src, IrisPreset.monoContrast);
      IrisImageEditService.applyPreset(src, IrisPreset.vintageSoft);
      final p = _px(src, 0, 0);
      expect([p.r, p.g, p.b], [200, 60, 60]);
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

    test('feather produces partial alpha on the cut edge', () {
      final out = IrisImageEditService.removeSolidBackground(
        _bgFixture(),
        tolerance: 32,
        feather: 1,
      );
      expect(_px(out, 0, 0).a, 0);
      final ringAlpha = _px(out, 2, 2).a;
      expect(ringAlpha, inInclusiveRange(1, 254));
      expect(_px(out, 3, 3).a, 255);
    });

    test('edge bias protects subject fringe without leaving an outer border', () {
      final unprotected = IrisImageEditService.removeSolidBackground(
        _bgFixture(),
        tolerance: 32,
      );
      expect(_px(unprotected, 2, 2).a, 0);
      final protected = IrisImageEditService.removeSolidBackground(
        _bgFixture(),
        tolerance: 32,
        edgeBias: 2,
      );
      expect(_px(protected, 2, 2).a, 255);
      expect(_px(protected, 0, 0).a, 0);
      expect(_px(protected, 3, 3).a, 255);
    });

    test('negative edge bias eats into subject halo', () {
      final baseline = IrisImageEditService.removeSolidBackground(
        _bgFixture(),
        tolerance: 32,
      );
      expect(_px(baseline, 3, 3).a, 255);
      final trimmed = IrisImageEditService.removeSolidBackground(
        _bgFixture(),
        tolerance: 32,
        edgeBias: -1,
      );
      expect(_px(trimmed, 3, 3).a, 0);
    });

    test('edge sampling clears gradient backdrops corners miss', () {
      final im = img.Image(width: 32, height: 16, numChannels: 4);
      for (var y = 0; y < 16; y++) {
        for (var x = 0; x < 32; x++) {
          final v = 255 - (x * 135 ~/ 31);
          im.setPixelRgba(x, y, v, v, v, 255);
        }
      }
      for (var y = 6; y <= 9; y++) {
        for (var x = 14; x <= 17; x++) {
          im.setPixelRgba(x, y, 255, 0, 0, 255);
        }
      }
      final cornersOnly = IrisImageEditService.removeSolidBackground(
        IrisImageEditService.decode(IrisImageEditService.encodePng(im))!,
        tolerance: 16,
      );
      expect(_px(cornersOnly, 8, 8).a, 255);
      final sampled = IrisImageEditService.removeSolidBackground(
        IrisImageEditService.decode(IrisImageEditService.encodePng(im))!,
        tolerance: 16,
        sampleEdges: true,
      );
      expect(_px(sampled, 0, 8).a, 0);
      expect(_px(sampled, 8, 8).a, 0);
      expect(_px(sampled, 15, 7).a, 255);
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

      await tester.ensureVisible(find.text('Text'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Text'));
      await tester.pumpAndSettle();

      expect(find.text('Hello OCR'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Adjust sliders commit once — values never compound across drags',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: IrisEditorPage(filePath: photo.path)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Adjust'));
      await tester.pumpAndSettle();
      final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
      expect(sliders.length, 15);
      // Drive Brightness then Contrast through the real onChanged path.
      sliders[0].onChanged?.call(0.5);
      await tester.pumpAndSettle();
      sliders[1].onChanged?.call(0.5);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Save edited copy'));
      await tester.pumpAndSettle();

      final edited =
          File('${root.path}${Platform.pathSeparator}photo_edited.jpg');
      expect(edited.existsSync(), isTrue);
      final decoded = IrisImageEditService.decode(edited.readAsBytesSync())!;
      final expected = IrisImageEditService.applyAdjustValues(
        _solid(64, 32, 200, 60, 60),
        brightness: 0.5,
        contrast: 0.5,
      );
      final er = _px(expected, 0, 0).r;
      final actual = _px(decoded, 0, 0).r;
      // Single application lands near the one-pass result; the old
      // compounding bug re-applied brightness on the second slider and
      // landed far from it. JPG tolerance ±10.
      expect((actual - er).abs(), lessThanOrEqualTo(10));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Filter deselect restores the exact pre-filter image',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: IrisEditorPage(filePath: photo.path)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Filter'));
      await tester.pumpAndSettle();
      // 'Mono' is also a preset label — target the filter ChoiceChip.
      await tester.tap(find.widgetWithText(ChoiceChip, 'Mono'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Mono'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Save edited copy'));
      await tester.pumpAndSettle();

      final edited =
          File('${root.path}${Platform.pathSeparator}photo_edited.jpg');
      expect(edited.existsSync(), isTrue);
      final decoded = IrisImageEditService.decode(edited.readAsBytesSync())!;
      final p = _px(decoded, 0, 0);
      // Original fixture is (200, 60, 60): red dominance restored.
      expect(p.r, greaterThan(p.g + 80));
      expect(tester.takeException(), isNull);
    });
  });

  group('Iris Pro operations', () {
    img.Image solid(int w, int h, int r, int g, int b) {
      final im = img.Image(width: w, height: h, numChannels: 4);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          im.setPixelRgba(x, y, r, g, b, 255);
        }
      }
      return im;
    }

    test('autoEnhance stretches a narrow dark range', () {
      final im = solid(16, 16, 50, 50, 50);
      im.setPixelRgba(0, 0, 40, 40, 40, 255);
      im.setPixelRgba(15, 15, 60, 60, 60, 255);
      final out = IrisImageEditService.autoEnhance(im);
      expect(_px(out, 0, 0).r, lessThanOrEqualTo(12));
      expect(_px(out, 15, 15).r, greaterThanOrEqualTo(240));
    });

    test('toneAdjust: exposure, shadows, vibrance and tint directionals', () {
      final gray = solid(4, 4, 100, 100, 100);
      final exposed = IrisImageEditService.toneAdjust(gray, exposureStops: 1);
      expect(_px(exposed, 0, 0).r, inInclusiveRange(185, 215));

      final half = solid(4, 4, 60, 60, 60);
      half.setPixelRgba(0, 0, 220, 220, 220, 255);
      final lifted =
          IrisImageEditService.toneAdjust(half, shadows: 1, highlights: 0);
      final darkLift = _px(lifted, 2, 2).r - 60;
      final brightLift = _px(lifted, 0, 0).r - 220;
      expect(darkLift, greaterThan(brightLift));

      final muted = IrisImageEditService.toneAdjust(
        solid(2, 2, 120, 100, 100),
        vibrance: 1,
      );
      final mp = _px(muted, 0, 0);
      expect(mp.r - mp.g, greaterThan(20));

      final warm = IrisImageEditService.toneAdjust(
        solid(2, 2, 120, 110, 130),
        tint: 1,
      );
      final wp = _px(warm, 0, 0);
      expect(wp.r - wp.b, greaterThan(120 - 130));
    });

    test('sharpen widens an edge step', () {
      final im = solid(16, 4, 100, 100, 100);
      for (var y = 0; y < 4; y++) {
        for (var x = 8; x < 16; x++) {
          im.setPixelRgba(x, y, 156, 156, 156, 255);
        }
      }
      final out = IrisImageEditService.sharpen(im, amount: 0.8);
      expect(_px(out, 7, 2).r, lessThan(100));
      expect(_px(out, 8, 2).r, greaterThan(156));
    });

    test('vignette darkens corners relative to center', () {
      final out = IrisImageEditService.vignette(solid(32, 32, 180, 180, 180),
          strength: 0.6);
      expect(_px(out, 0, 0).r, lessThan(_px(out, 16, 16).r - 20));
    });

    test('grain is deterministic per seed and non-zero', () {
      final src = solid(8, 8, 128, 128, 128);
      final a = IrisImageEditService.grain(src, amount: 20, seed: 7);
      final b = IrisImageEditService.grain(src, amount: 20, seed: 7);
      expect(_px(a, 3, 3).r, _px(b, 3, 3).r);
      var diffs = 0;
      for (var y = 0; y < 8; y++) {
        for (var x = 0; x < 8; x++) {
          if (_px(a, x, y).r != 128) diffs++;
        }
      }
      expect(diffs, greaterThan(40));
    });

    test('straighten preserves dimensions', () {
      final out = IrisImageEditService.straighten(solid(40, 20, 90, 90, 90), 10);
      expect(out.width, 40);
      expect(out.height, 20);
    });

    test('cropToAspect and resizeToMaxEdge produce exact sizes', () {
      final cropped =
          IrisImageEditService.cropToAspect(solid(100, 50, 1, 2, 3), 9, 16);
      expect(cropped.height, 50);
      expect((cropped.width / cropped.height), closeTo(9 / 16, 0.03));

      final resized =
          IrisImageEditService.resizeToMaxEdge(solid(100, 50, 1, 2, 3), 40);
      expect(resized.width, 40);
      expect(resized.height, 20);
    });

    test('composites: white fill and portrait blur keep the subject', () {
      final cut = IrisImageEditService.removeSolidBackground(_bgFixture(),
          tolerance: 8);
      final white = IrisImageEditService.compositeBackground(
          cut, IrisBgFill.solidWhite);
      expect(_px(white, 0, 0).a, 255);
      expect(_px(white, 0, 0).r, 255);
      expect(_px(white, 3, 3).r, 255);

      final blurred = IrisImageEditService.compositeBackground(
          cut, IrisBgFill.portraitBlur);
      expect(_px(blurred, 0, 0).a, 255);
      expect(_px(blurred, 3, 3).r, greaterThan(200));
      expect(_px(blurred, 3, 3).a, 255);
    });

    test('blurRegion softens only the region', () {
      final im = img.Image(width: 16, height: 16, numChannels: 4);
      for (var y = 0; y < 16; y++) {
        for (var x = 0; x < 16; x++) {
          final v = ((x ~/ 2) + (y ~/ 2)) % 2 == 0 ? 0 : 255;
          im.setPixelRgba(x, y, v, v, v, 255);
        }
      }
      final out = IrisImageEditService.blurRegion(im, 4, 4, 8, 8, radius: 6);
      final inside = _px(out, 8, 8).r;
      expect(inside, inInclusiveRange(70, 185));
      // Outside untouched: pure black corner cell stays black.
      expect(_px(out, 0, 0).r, 0);
    });

    test('watermark draws light text bottom-right', () {
      final out = IrisImageEditService.watermark(
          solid(120, 80, 20, 20, 20), 'TEST');
      var bright = 0;
      for (var y = 50; y < 80; y++) {
        for (var x = 60; x < 120; x++) {
          if (_px(out, x, y).r > 150) bright++;
        }
      }
      expect(bright, greaterThan(20));
    });

    test('presets shift pixels in the expected directions', () {
      final src = solid(4, 4, 120, 110, 130);
      final golden =
          IrisImageEditService.applyPreset(src, IrisPreset.goldenHour);
      final gp = _px(golden, 0, 0);
      expect(gp.r - gp.b, greaterThan(120 - 130));

      final mono =
          IrisImageEditService.applyPreset(src, IrisPreset.monoContrast);
      final mp = _px(mono, 0, 0);
      expect(mp.r, mp.g);
      expect(mp.g, mp.b);
    });
  });
}
