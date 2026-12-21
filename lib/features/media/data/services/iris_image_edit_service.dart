import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Pure-Dart image operations backing the Iris editor (crop/rotate/flip/
/// adjust/filters and solid-background removal). All operations return new
/// images; inputs are never mutated. The editor keeps originals untouched
/// until an explicit overwrite, mirroring the Windows lossless-copy model.
class IrisImageEditService {
  IrisImageEditService._();

  static img.Image? decode(Uint8List bytes) => img.decodeImage(bytes);

  static Uint8List encodePng(img.Image image) => img.encodePng(image);

  static Uint8List encodeJpg(img.Image image, {int quality = 92}) =>
      img.encodeJpg(image, quality: quality);

  static img.Image rotate90(img.Image src) => img.copyRotate(src, angle: 90);

  static img.Image flipHorizontal(img.Image src) => img.flipHorizontal(src);

  static img.Image flipVertical(img.Image src) => img.flipVertical(src);

  static img.Image crop(img.Image src, int x, int y, int width, int height) =>
      img.copyCrop(src, x: x, y: y, width: width, height: height);

  /// [brightness]/[contrast]/[saturation] are sliders in −1.0…1.0 where 0 is
  /// neutral; mapped onto `adjustColor` factors (1.0 = unmodified).
  static img.Image adjust(
    img.Image src, {
    double brightness = 0,
    double contrast = 0,
    double saturation = 0,
  }) {
    double factor(double v) => (1.0 + v).clamp(0.0, 2.0).toDouble();
    return img.adjustColor(
      src,
      brightness: factor(brightness),
      contrast: factor(contrast).clamp(0.0, 2.0),
      saturation: factor(saturation).clamp(0.0, 2.0),
    );
  }

  static img.Image grayscale(img.Image src) => img.grayscale(src);

  static img.Image sepia(img.Image src) => img.sepia(src);

  static img.Image invert(img.Image src) => img.invert(src);

  /// True when any sampled pixel carries partial/full transparency.
  static bool hasAlpha(img.Image image) {
    if (image.numChannels < 4) return false;
    final step = image.width * image.height > 400000 ? 97 : 1;
    for (var y = 0; y < image.height; y += step) {
      for (var x = 0; x < image.width; x += step) {
        if (image.getPixel(x, y).a.toInt() < 255) return true;
      }
    }
    return false;
  }

  /// Removes a solid background by flood-filling transparency inward from
  /// the image borders. Background colors are sampled from the four
  /// corners; a pixel floods only when its squared RGB distance to the
  /// nearest corner color is within 3·[tolerance]², so enclosed subjects
  /// on solid backdrops survive intact. This is chroma-key removal, not
  /// AI matting — busy-photo backgrounds stay (see AN-PARITY-BGREMOVE).
  static img.Image removeSolidBackground(
    img.Image src, {
    int tolerance = 32,
  }) {
    final w = src.width;
    final h = src.height;
    final out = img.Image(width: w, height: h, numChannels: 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final p = src.getPixel(x, y);
        out.setPixelRgba(
            x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), p.a.toInt());
      }
    }
    if (w < 3 || h < 3) return out;

    int pack(int x, int y) {
      final p = out.getPixel(x, y);
      return (p.r.toInt() << 16) | (p.g.toInt() << 8) | p.b.toInt();
    }

    final targets = <int>{
      pack(0, 0),
      pack(w - 1, 0),
      pack(0, h - 1),
      pack(w - 1, h - 1),
    };
    final tol2 = 3 * tolerance * tolerance;

    bool matches(int x, int y) {
      final c = pack(x, y);
      final r = (c >> 16) & 255;
      final g = (c >> 8) & 255;
      final b = c & 255;
      for (final t in targets) {
        final dr = r - ((t >> 16) & 255);
        final dg = g - ((t >> 8) & 255);
        final db = b - (t & 255);
        if (dr * dr + dg * dg + db * db <= tol2) return true;
      }
      return false;
    }

    final visited = Uint8List(w * h);
    final queue = <int>[];

    void seed(int x, int y) {
      final idx = y * w + x;
      if (visited[idx] == 1) return;
      visited[idx] = 1;
      if (matches(x, y)) queue.add(idx);
    }

    for (var x = 0; x < w; x++) {
      seed(x, 0);
      seed(x, h - 1);
    }
    for (var y = 0; y < h; y++) {
      seed(0, y);
      seed(w - 1, y);
    }

    while (queue.isNotEmpty) {
      final idx = queue.removeLast();
      final x = idx % w;
      final y = idx ~/ w;
      final p = out.getPixel(x, y);
      out.setPixelRgba(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), 0);
      void visit(int nx, int ny) {
        if (nx < 0 || ny < 0 || nx >= w || ny >= h) return;
        final nidx = ny * w + nx;
        if (visited[nidx] == 1) return;
        visited[nidx] = 1;
        if (matches(nx, ny)) queue.add(nidx);
      }

      visit(x - 1, y);
      visit(x + 1, y);
      visit(x, y - 1);
      visit(x, y + 1);
    }
    return out;
  }
}

/// Visual filters offered by the Iris editor.
enum IrisFilter { none, mono, sepia, invert }

extension IrisFilterX on IrisFilter {
  String get label => switch (this) {
        IrisFilter.none => 'Original',
        IrisFilter.mono => 'Mono',
        IrisFilter.sepia => 'Sepia',
        IrisFilter.invert => 'Invert',
      };

  img.Image apply(img.Image src) => switch (this) {
        IrisFilter.none => src,
        IrisFilter.mono => IrisImageEditService.grayscale(src),
        IrisFilter.sepia => IrisImageEditService.sepia(src),
        IrisFilter.invert => IrisImageEditService.invert(src),
      };
}
