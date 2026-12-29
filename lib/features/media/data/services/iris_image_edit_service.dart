import 'dart:math';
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
    // package:image filters mutate in place — clone so callers' captured
    // base/history images are never corrupted (non-mutation contract).
    return img.adjustColor(
      src.clone(),
      brightness: factor(brightness),
      contrast: factor(contrast).clamp(0.0, 2.0),
      saturation: factor(saturation).clamp(0.0, 2.0),
    );
  }

  /// Full Adjust-panel computation (brightness/contrast/saturation plus
  /// exposure/shadows/highlights/vibrance/tint) applied **once** from
  /// [src]. The editor previews live from a captured base image and commits
  /// through this single entry point, so slider values are never compounded
  /// across successive drags. All-zero values return an unmodified copy.
  static img.Image applyAdjustValues(
    img.Image src, {
    double brightness = 0,
    double contrast = 0,
    double saturation = 0,
    double exposure = 0,
    double shadows = 0,
    double highlights = 0,
    double vibrance = 0,
    double tint = 0,
    double warmth = 0,
    double clarity = 0,
    double texture = 0,
    double dehaze = 0,
    double blackPoint = 0,
    double whitePoint = 1,
    double gamma = 1,
  }) {
    var next = adjust(
      src,
      brightness: brightness,
      contrast: contrast,
      saturation: saturation,
    );
    if (exposure != 0 ||
        shadows != 0 ||
        highlights != 0 ||
        vibrance != 0 ||
        tint != 0 ||
        warmth != 0) {
      next = toneAdjust(
        next,
        exposureStops: exposure * 2,
        shadows: shadows,
        highlights: highlights,
        vibrance: vibrance,
        tint: tint,
        warmth: warmth,
      );
    }
    if (blackPoint != 0 || whitePoint != 1 || gamma != 1) {
      next = applyLevels(next,
          blackPoint: blackPoint, whitePoint: whitePoint, gamma: gamma);
    }
    if (dehaze != 0) {
      next = applyDehaze(next, dehaze);
    }
    if (clarity != 0) {
      final radius = (min(next.width, next.height) / 90).round().clamp(2, 24);
      next = _localContrast(next, radius, clarity * 0.9);
    }
    if (texture != 0) {
      final radius = (min(next.width, next.height) / 28).round().clamp(4, 60);
      next = _localContrast(next, radius, texture * 0.45);
    }
    return next;
  }

  /// Black/white-point + gamma tonal remap per channel.
  /// [blackPoint] in -0.4..0.4 (negative lifts shadows), [whitePoint] in
  /// 0.6..1.0 (lower compresses highlights), [gamma] 0.4..2.5.
  static img.Image applyLevels(
    img.Image src, {
    double blackPoint = 0,
    double whitePoint = 1,
    double gamma = 1,
  }) {
    final out = img.Image(
        width: src.width, height: src.height, numChannels: src.numChannels);
    final span = (whitePoint - blackPoint).clamp(0.05, 2.0);
    final g = gamma.clamp(0.1, 4.0);
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final p = src.getPixel(x, y);
        int map(num v) {
          final t = ((v / 255) - blackPoint) / span;
          final c = t.clamp(0.0, 1.0);
          return (pow(c, g) * 255).round().clamp(0, 255);
        }

        out.setPixelRgba(x, y, map(p.r), map(p.g), map(p.b), p.a.toInt());
      }
    }
    return out;
  }

  /// Atmospheric haze removal: estimates airlight from border means and
  /// inverts the veil. [amount] -1..1 (negative adds haze back).
  static img.Image applyDehaze(img.Image src, double amount) {
    if (amount == 0) return src;
    final beta = (amount > 0 ? amount * 0.55 : amount * 0.3).clamp(-0.4, 0.6);
    var sr = 0.0, sg = 0.0, sb = 0.0;
    var n = 0;
    void sample(int x, int y) {
      final p = src.getPixel(x, y);
      sr += p.r;
      sg += p.g;
      sb += p.b;
      n++;
    }

    final step = max(1, (src.width + src.height) ~/ 120);
    for (var x = 0; x < src.width; x += step) {
      sample(x, 0);
      sample(x, src.height - 1);
    }
    for (var y = 0; y < src.height; y += step) {
      sample(0, y);
      sample(src.width - 1, y);
    }
    if (n == 0) return src;
    final airR = sr / n, airG = sg / n, airB = sb / n;
    final out = img.Image(
        width: src.width, height: src.height, numChannels: src.numChannels);
    final denom = (1 - beta).clamp(0.2, 1.8);
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final p = src.getPixel(x, y);
        int deh(num v, double air) =>
            (((v - beta * air) / denom).round()).clamp(0, 255);
        out.setPixelRgba(
            x, y, deh(p.r, airR), deh(p.g, airG), deh(p.b, airB), p.a.toInt());
      }
    }
    return out;
  }

  static img.Image _localContrast(img.Image src, int radius, double amount) {
    if (amount == 0) return src;
    final blurred = _blurredCopy(src, radius);
    final out = img.Image(
        width: src.width, height: src.height, numChannels: src.numChannels);
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final p = src.getPixel(x, y);
        final bp = blurred.getPixel(x, y);
        int ch(num v, num bv) =>
            (v + (v - bv) * amount).round().clamp(0, 255);
        out.setPixelRgba(
            x, y, ch(p.r, bp.r), ch(p.g, bp.g), ch(p.b, bp.b), p.a.toInt());
      }
    }
    return out;
  }

  /// Per-channel (R, G, B, luma) histograms with [bins] buckets each.
  static List<List<int>> channelHistogram(img.Image src, {int bins = 64}) {
    final rH = List<int>.filled(bins, 0);
    final gH = List<int>.filled(bins, 0);
    final bH = List<int>.filled(bins, 0);
    final lH = List<int>.filled(bins, 0);
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final p = src.getPixel(x, y);
        final r = p.r.toInt().clamp(0, 255);
        final g = p.g.toInt().clamp(0, 255);
        final b = p.b.toInt().clamp(0, 255);
        rH[r * bins ~/ 256]++;
        gH[g * bins ~/ 256]++;
        bH[b * bins ~/ 256]++;
        final luma = (0.2126 * r + 0.7152 * g + 0.0722 * b).round().clamp(0, 255);
        lH[luma * bins ~/ 256]++;
      }
    }
    return [rH, gH, bH, lH];
  }

  // Clone first: package:image filters mutate their input in place.
  static img.Image grayscale(img.Image src) => img.grayscale(src.clone());

  static img.Image sepia(img.Image src) => img.sepia(src.clone());

  static img.Image invert(img.Image src) => img.invert(src.clone());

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
    double feather = 0,
    int edgeBias = 0,
    bool sampleEdges = false,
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

    final targets = <int>{};
    if (sampleEdges) {
      // Sample the whole border so gradients/vignettes (whose middle-edge
      // colors differ from every corner) still flood correctly.
      final step = ((w + h) / 48).ceil().clamp(1, 32);
      for (var x = 0; x < w; x += step) {
        targets.add(pack(x, 0));
        targets.add(pack(x, h - 1));
      }
      for (var y = 0; y < h; y += step) {
        targets.add(pack(0, y));
        targets.add(pack(w - 1, y));
      }
    } else {
      targets.addAll([
        pack(0, 0),
        pack(w - 1, 0),
        pack(0, h - 1),
        pack(w - 1, h - 1),
      ]);
    }
    final tol2 = 3 * tolerance * tolerance;

    int colorDist2(int x, int y) {
      final c = pack(x, y);
      final r = (c >> 16) & 255;
      final g = (c >> 8) & 255;
      final b = c & 255;
      var best = 1 << 62;
      for (final t in targets) {
        final dr = r - ((t >> 16) & 255);
        final dg = g - ((t >> 8) & 255);
        final db = b - (t & 255);
        final d = dr * dr + dg * dg + db * db;
        if (d < best) best = d;
      }
      return best;
    }

    bool matches(int x, int y) => colorDist2(x, y) <= tol2;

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

    final mask = Uint8List(w * h);
    while (queue.isNotEmpty) {
      final idx = queue.removeLast();
      mask[idx] = 1;
      final x = idx % w;
      final y = idx ~/ w;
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

    // Edge bias: positive erodes the mask (protects subject edges),
    // negative dilates it (eats into fringe/halo around the subject).
    var resultMask = mask;
    final biasSteps = edgeBias.abs();
    for (var s = 0; s < biasSteps; s++) {
      final next = Uint8List(w * h);
      final erode = edgeBias > 0;
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final idx = y * w + x;
          if (erode) {
            final keep = resultMask[idx] == 1 &&
                (x == 0 || resultMask[idx - 1] == 1) &&
                (x == w - 1 || resultMask[idx + 1] == 1) &&
                (y == 0 || resultMask[idx - w] == 1) &&
                (y == h - 1 || resultMask[idx + w] == 1);
            next[idx] = keep ? 1 : 0;
          } else {
            final grow = resultMask[idx] == 1 ||
                (x > 0 && resultMask[idx - 1] == 1) ||
                (x < w - 1 && resultMask[idx + 1] == 1) ||
                (y > 0 && resultMask[idx - w] == 1) ||
                (y < h - 1 && resultMask[idx + w] == 1);
            next[idx] = grow ? 1 : 0;
          }
        }
      }
      resultMask = next;
    }

    final feather01 = feather.clamp(0.0, 1.0);
    final innerTol = tolerance * (1 - feather01);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final idx = y * w + x;
        final p = out.getPixel(x, y);
        final inMask = resultMask[idx] == 1;
        final nearMask = !inMask &&
            ((x > 0 && resultMask[idx - 1] == 1) ||
                (x < w - 1 && resultMask[idx + 1] == 1) ||
                (y > 0 && resultMask[idx - w] == 1) ||
                (y < h - 1 && resultMask[idx + w] == 1));
        if (!inMask && !nearMask) continue;
        var alpha = p.a.toInt();
        if (inMask) {
          if (feather01 <= 0) {
            alpha = 0;
          } else {
            final dist = sqrt(colorDist2(x, y) / 3);
            final span = (tolerance - innerTol).clamp(0.001, 1000000.0);
            final t = ((dist - innerTol) / span).clamp(0.0, 1.0);
            alpha = (t * 255).round();
          }
        } else if (feather01 > 0 && colorDist2(x, y) <= tol2 * 2.25) {
          // One-pixel fringe just outside the mask (only when the pixel is
          // still backdrop-like): half-transparent so the cut edge
          // anti-aliases instead of stair-stepping. True subject pixels
          // (far from every backdrop color) stay fully opaque.
          alpha = (alpha * 0.5).round();
        }
        out.setPixelRgba(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), alpha);
      }
    }
    return out;
  }

  /// One-tap auto enhance: per-channel black/white stretch plus a mild
  /// saturation lift. Deterministic; safe on already-well-exposed photos.
  static img.Image autoEnhance(img.Image src) {
    final mins = [255, 255, 255];
    final maxs = [0, 0, 0];
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final p = src.getPixel(x, y);
        final channels = [p.r.toInt(), p.g.toInt(), p.b.toInt()];
        for (var c = 0; c < 3; c++) {
          if (channels[c] < mins[c]) mins[c] = channels[c];
          if (channels[c] > maxs[c]) maxs[c] = channels[c];
        }
      }
    }
    final out = img.Image(
        width: src.width, height: src.height, numChannels: src.numChannels);
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final p = src.getPixel(x, y);
        final values = [p.r.toDouble(), p.g.toDouble(), p.b.toDouble()];
        var sum = 0.0;
        for (var c = 0; c < 3; c++) {
          final range = (maxs[c] - mins[c]).clamp(1, 255);
          var v = (values[c] - mins[c]) * 255.0 / range;
          // Gentle S-curve toward the stretched value.
          v = v + (v - values[c]) * 0.25;
          values[c] = v.clamp(0.0, 255.0);
          sum += values[c];
        }
        final gray = sum / 3;
        for (var c = 0; c < 3; c++) {
          values[c] = (gray + (values[c] - gray) * 1.12).clamp(0.0, 255.0);
        }
        out.setPixelRgba(x, y, values[0].round(), values[1].round(),
            values[2].round(), p.a.toInt());
      }
    }
    return out;
  }

  /// Exposure/shadow/highlight/vibrance/tint tone adjustment.
  /// Sliders are in −1.0…1.0 (exposure in stops −2…2 via [exposureStops]).
  static img.Image toneAdjust(
    img.Image src, {
    double exposureStops = 0,
    double shadows = 0,
    double highlights = 0,
    double vibrance = 0,
    double tint = 0,
    double warmth = 0,
  }) {
    final out = img.Image(
        width: src.width, height: src.height, numChannels: src.numChannels);
    final exposureFactor = pow(2.0, exposureStops).toDouble();
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final p = src.getPixel(x, y);
        var r = p.r.toDouble() * exposureFactor;
        var g = p.g.toDouble() * exposureFactor;
        var b = p.b.toDouble() * exposureFactor;
        final lum = (0.2126 * r + 0.587 * g + 0.0722 * b) / 255.0;
        if (shadows != 0) {
          final lift = shadows * 36.0 * (1 - lum) * (1 - lum);
          r += lift;
          g += lift;
          b += lift;
        }
        if (highlights != 0) {
          final lum2 = (0.2126 * r + 0.587 * g + 0.0722 * b) / 255.0;
          final lift = highlights * 36.0 * lum2 * lum2;
          r += lift;
          g += lift;
          b += lift;
        }
        if (vibrance != 0) {
          final gray = (r + g + b) / 3;
          final spread = (max(max(r, g), b) - min(min(r, g), b)) / 255.0;
          final boost = 1.0 + vibrance * 0.9 * (1.0 - spread.clamp(0.0, 1.0));
          r = gray + (r - gray) * boost;
          g = gray + (g - gray) * boost;
          b = gray + (b - gray) * boost;
        }
        if (tint != 0) {
          r *= 1.0 + 0.10 * tint;
          b *= 1.0 - 0.10 * tint;
        }
        if (warmth != 0) {
          r *= 1.0 + 0.18 * warmth;
          b *= 1.0 - 0.18 * warmth;
        }
        out.setPixelRgba(
          x,
          y,
          r.round().clamp(0, 255),
          g.round().clamp(0, 255),
          b.round().clamp(0, 255),
          p.a.toInt(),
        );
      }
    }
    return out;
  }

  /// Gaussian blur on a copy, radius clamped to the image size
  /// (the separable kernel throws when radius exceeds the frame).
  static img.Image _blurredCopy(img.Image src, int radius) {
    final maxR = (min(src.width, src.height) / 2).floor().clamp(1, 1024);
    final r = radius.clamp(1, maxR);
    return img.gaussianBlur(img.Image.from(src), radius: r);
  }

  /// Unsharp-mask sharpening: src + amount·(src − gaussianBlur(src)).
  static img.Image sharpen(img.Image src, {double amount = 0.6}) {
    final blurred = _blurredCopy(src, 2);
    final out = img.Image(
        width: src.width, height: src.height, numChannels: src.numChannels);
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final p = src.getPixel(x, y);
        final bp = blurred.getPixel(x, y);
        int ch(num v, num bv) =>
            (v + (v - bv) * amount).round().clamp(0, 255);
        out.setPixelRgba(
            x, y, ch(p.r, bp.r), ch(p.g, bp.g), ch(p.b, bp.b), p.a.toInt());
      }
    }
    return out;
  }

  /// Radial darkening toward the corners ([strength] 0…1).
  static img.Image vignette(img.Image src, {double strength = 0.5}) {
    final out = img.Image(
        width: src.width, height: src.height, numChannels: src.numChannels);
    final cx = src.width / 2;
    final cy = src.height / 2;
    final maxDist = sqrt(cx * cx + cy * cy);
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final p = src.getPixel(x, y);
        final dx = (x - cx) / maxDist;
        final dy = (y - cy) / maxDist;
        final d = sqrt(dx * dx + dy * dy).clamp(0.0, 1.0);
        final t = ((d - 0.55) / 0.45).clamp(0.0, 1.0);
        final smooth = t * t * (3 - 2 * t);
        final factor = 1.0 - strength * 0.8 * smooth;
        out.setPixelRgba(
          x,
          y,
          (p.r * factor).round().clamp(0, 255),
          (p.g * factor).round().clamp(0, 255),
          (p.b * factor).round().clamp(0, 255),
          p.a.toInt(),
        );
      }
    }
    return out;
  }

  /// Deterministic film grain ([seed] fixes the pattern for tests).
  static img.Image grain(img.Image src, {int amount = 18, int seed = 42}) {
    final random = Random(seed);
    final out = img.Image(
        width: src.width, height: src.height, numChannels: src.numChannels);
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final p = src.getPixel(x, y);
        final delta = (random.nextDouble() * 2 - 1) * amount;
        int ch(num v) => (v + delta).round().clamp(0, 255);
        out.setPixelRgba(x, y, ch(p.r), ch(p.g), ch(p.b), p.a.toInt());
      }
    }
    return out;
  }

  /// Rotates by [degrees] (−45…45 typical) and center-crops back to the
  /// original aspect/dimensions so corners never invent content area.
  static img.Image straighten(img.Image src, double degrees) {
    if (degrees.abs() < 0.01) return src;
    final rotated = img.copyRotate(src, angle: degrees);
    final aspect = src.width / src.height;
    var cropW = min(rotated.width.toDouble(), rotated.height * aspect);
    var cropH = cropW / aspect;
    if (cropH > rotated.height) {
      cropH = rotated.height.toDouble();
      cropW = cropH * aspect;
    }
    final x = ((rotated.width - cropW) / 2).round().clamp(0, rotated.width - 1);
    final y =
        ((rotated.height - cropH) / 2).round().clamp(0, rotated.height - 1);
    final cropped = img.copyCrop(
      rotated,
      x: x,
      y: y,
      width: cropW.round().clamp(1, rotated.width - x),
      height: cropH.round().clamp(1, rotated.height - y),
    );
    if (cropped.width == src.width && cropped.height == src.height) {
      return cropped;
    }
    return img.copyResize(cropped, width: src.width, height: src.height);
  }

  /// Center-crops to the [ratioW]:[ratioH] aspect (e.g. 9:16, 4:5, 3:2).
  static img.Image cropToAspect(img.Image src, int ratioW, int ratioH) {
    final aspect = ratioW / ratioH;
    var w = src.width.toDouble();
    var h = src.height.toDouble();
    if (w / h > aspect) {
      w = h * aspect;
    } else {
      h = w / aspect;
    }
    final x = ((src.width - w) / 2).round().clamp(0, src.width - 1);
    final y = ((src.height - h) / 2).round().clamp(0, src.height - 1);
    return img.copyCrop(
      src,
      x: x,
      y: y,
      width: w.round().clamp(1, src.width - x),
      height: h.round().clamp(1, src.height - y),
    );
  }

  /// Downscales so the longest edge is at most [maxEdge] (no upscale).
  static img.Image resizeToMaxEdge(img.Image src, int maxEdge) {
    if (max(src.width, src.height) <= maxEdge) return src;
    if (src.width >= src.height) {
      return img.copyResize(src, width: maxEdge);
    }
    return img.copyResize(src, height: maxEdge);
  }

  /// Gaussian-blurs only [rect] (redaction), leaving the rest untouched.
  static img.Image blurRegion(
    img.Image src,
    int x,
    int y,
    int width,
    int height, {
    int radius = 12,
  }) {
    final blurred = _blurredCopy(src, radius);
    final out = img.Image(
        width: src.width, height: src.height, numChannels: src.numChannels);
    for (var j = 0; j < src.height; j++) {
      for (var i = 0; i < src.width; i++) {
        final inRect = i >= x && i < x + width && j >= y && j < y + height;
        final p = inRect ? blurred.getPixel(i, j) : src.getPixel(i, j);
        out.setPixelRgba(
            i, j, p.r.toInt(), p.g.toInt(), p.b.toInt(), p.a.toInt());
      }
    }
    return out;
  }

  /// Draws [text] bottom-right in white with a soft shadow.
  static img.Image watermark(img.Image src, String text) {
    final out = img.Image.from(src);
    final trimmed = text.trim();
    if (trimmed.isEmpty) return out;
    img.drawString(
      out,
      trimmed,
      font: img.arial24,
      x: out.width - 18,
      y: out.height - 44,
      rightJustify: true,
      color: img.ColorRgba8(0, 0, 0, 140),
    );
    img.drawString(
      out,
      trimmed,
      font: img.arial24,
      x: out.width - 20,
      y: out.height - 46,
      rightJustify: true,
      color: img.ColorRgba8(255, 255, 255, 205),
    );
    return out;
  }

  /// Composites an alpha-carrying image (typically after background
  /// removal) over a fill: transparent / solid white / studio dark /
  /// blurred self (portrait blur).
  static img.Image compositeBackground(
      img.Image src, IrisBgFill mode) {
    if (mode == IrisBgFill.transparent) return src;
    img.Image background;
    switch (mode) {
      case IrisBgFill.transparent:
        background = src;
      case IrisBgFill.solidWhite:
        background = img.Image(
            width: src.width, height: src.height, numChannels: 4);
        for (var y = 0; y < src.height; y++) {
          for (var x = 0; x < src.width; x++) {
            background.setPixelRgba(x, y, 255, 255, 255, 255);
          }
        }
      case IrisBgFill.studioDark:
        background = img.Image(
            width: src.width, height: src.height, numChannels: 4);
        for (var y = 0; y < src.height; y++) {
          for (var x = 0; x < src.width; x++) {
            background.setPixelRgba(x, y, 31, 36, 48, 255);
          }
        }
      case IrisBgFill.portraitBlur:
        if (!hasAlpha(src)) return src;
        background = _blurredCopy(src, 14);
    }
    final out = img.Image(
        width: src.width, height: src.height, numChannels: 4);
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final fg = src.getPixel(x, y);
        final bk = background.getPixel(x, y);
        final a = fg.a.toDouble() / 255.0;
        int blend(num f, num b) => (f * a + b * (1 - a)).round().clamp(0, 255);
        out.setPixelRgba(
          x,
          y,
          blend(fg.r, bk.r),
          blend(fg.g, bk.g),
          blend(fg.b, bk.b),
          255,
        );
      }
    }
    return out;
  }

  /// Named filter presets (Windows Iris Pro parity): warm/cool tone
  /// shaping built from the same primitives as the sliders.
  static img.Image applyPreset(img.Image src, IrisPreset preset) {
    return switch (preset) {
      IrisPreset.goldenHour =>
        toneAdjust(src, exposureStops: 0.35, vibrance: 0.3, tint: 0.6),
      IrisPreset.vivid => adjust(src, contrast: 0.12, saturation: 0.35),
      IrisPreset.fadedFilm =>
        toneAdjust(src, shadows: 0.55, vibrance: -0.25),
      IrisPreset.monoContrast => adjust(grayscale(src), contrast: 0.25),
      IrisPreset.coolTone =>
        toneAdjust(src, exposureStops: 0.1, tint: -0.6, vibrance: 0.1),
      IrisPreset.vintageSoft =>
        toneAdjust(sepia(src), shadows: 0.3, exposureStops: 0.15),
    };
  }
}

enum IrisBgFill { transparent, solidWhite, studioDark, portraitBlur }

extension IrisBgFillX on IrisBgFill {
  String get label => switch (this) {
        IrisBgFill.transparent => 'Cut-out',
        IrisBgFill.solidWhite => 'White',
        IrisBgFill.studioDark => 'Studio dark',
        IrisBgFill.portraitBlur => 'Portrait blur',
      };
}

enum IrisPreset {
  goldenHour,
  vivid,
  fadedFilm,
  monoContrast,
  coolTone,
  vintageSoft,
}

extension IrisPresetX on IrisPreset {
  String get label => switch (this) {
        IrisPreset.goldenHour => 'Golden Hour',
        IrisPreset.vivid => 'Vivid',
        IrisPreset.fadedFilm => 'Faded',
        IrisPreset.monoContrast => 'Mono',
        IrisPreset.coolTone => 'Cool',
        IrisPreset.vintageSoft => 'Vintage',
      };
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
