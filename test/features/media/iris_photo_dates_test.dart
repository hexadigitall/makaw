import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/media/data/services/image_viewer_service.dart';

void main() {
  group('parsePhotoDateFromFilename', () {
    test('parses camera filenames', () {
      expect(
        parsePhotoDateFromFilename('IMG_20261223_165858.jpg'),
        DateTime(2026, 12, 23, 16, 58, 58),
      );
      expect(
        parsePhotoDateFromFilename('VID_20261111_200309.mp4'),
        DateTime(2026, 11, 11, 20, 3, 9),
      );
    });

    test('parses dashed screenshot dates', () {
      expect(
        parsePhotoDateFromFilename('Screenshot_2026-09-14-08-30-00.png'),
        DateTime(2026, 9, 14),
      );
    });

    test('rejects invalid components', () {
      expect(parsePhotoDateFromFilename('IMG_20261340_999999.jpg'), isNull);
      expect(parsePhotoDateFromFilename('random-name.jpg'), isNull);
    });
  });

  group('resolvePhotoDate', () {
    final now = DateTime(2026, 12, 27, 12);

    test('prefers EXIF, then filename, then mtime', () {
      final exif = DateTime(2026, 11, 5, 10, 30);
      final fname = DateTime(2026, 12, 1, 9);
      final mtime = DateTime(2026, 9, 14, 8);
      expect(
        resolvePhotoDate(
            exifDate: exif, filenameDate: fname, modified: mtime, now: now),
        exif,
      );
      expect(
        resolvePhotoDate(
            filenameDate: fname, modified: mtime, now: now),
        fname,
      );
      expect(
        resolvePhotoDate(modified: mtime, now: now),
        mtime,
      );
    });

    test('future-dated EXIF (2027) is rejected in favor of filename', () {
      final future = DateTime(2027, 2, 14, 10);
      final fname = DateTime(2026, 12, 20, 15);
      expect(
        resolvePhotoDate(
          exifDate: future,
          filenameDate: fname,
          modified: DateTime(2026, 9, 1),
          now: now,
        ),
        fname,
      );
    });

    test('future mtime clamps to now instead of a future group', () {
      expect(
        resolvePhotoDate(
          modified: DateTime(2027, 1, 31, 23, 59),
          now: now,
        ),
        now,
      );
    });

    test('near-now timestamps (within 48h) are kept', () {
      final soon = now.add(const Duration(hours: 24));
      expect(
        resolvePhotoDate(modified: soon, now: now),
        soon,
      );
    });
  });

  group('parseExifDateTimeOriginal', () {
    test('returns null for non-JPEG / garbage input', () {
      expect(parseExifDateTimeOriginal([0, 1, 2, 3]), isNull);
      expect(parseExifDateTimeOriginal([]), isNull);
      expect(
        parseExifDateTimeOriginal([0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 1, 2]),
        isNull,
      );
    });
  });
}
