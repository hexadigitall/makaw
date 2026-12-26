using System.Text;
using System.Text.Json;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

// ---------- 1. Iris Non-Destructive Photo Studio Engine ----------

internal enum PhotoFilterPreset
{
    None,
    Vivid,
    WarmFilm,
    CoolSlate,
    Grayscale,
    Sepia,
    Noir,
    Invert,
    GoldenHour,
    CyberCyan,
    MatteVintage,
    EmeraldCinema,
    HighKey,
    MoodyFade,
}

internal enum PhotoCropPreset
{
    Original,
    Square1x1,
    Wide16x9,
    Classic4x3,
    Center80,
    Story9x16,
    Portrait4x5,
    Photo3x2,
}

internal enum PhotoBackgroundMode
{
    Off,
    TransparentCutout,
    SolidWhite,
    StudioDark,
    PortraitBlur,
}

internal enum PhotoAnnotationKind
{
    HighlightRect,
    OutlineBox,
    BlurRegion,
}

internal sealed record PhotoAnnotation(
    PhotoAnnotationKind Kind,
    double Left,
    double Top,
    double Width,
    double Height,
    byte R,
    byte G,
    byte B,
    byte A);

internal sealed record PhotoEditState(
    int RotationDegrees = 0,
    bool FlipHorizontal = false,
    bool FlipVertical = false,
    PhotoCropPreset Crop = PhotoCropPreset.Original,
    PhotoFilterPreset Filter = PhotoFilterPreset.None,
    double Brightness = 0,
    double Contrast = 0,
    double Saturation = 0,
    double Warmth = 0,
    PhotoAnnotation[]? Annotations = null,
    bool AutoEnhance = false,
    double Exposure = 0,
    double Highlights = 0,
    double Shadows = 0,
    double Tint = 0,
    double Vibrance = 0,
    double SkinSmooth = 0,
    double Sharpen = 0,
    double Vignette = 0,
    double Grain = 0,
    double StraightenDegrees = 0,
    PhotoBackgroundMode BackgroundMode = PhotoBackgroundMode.Off,
    double BackgroundTolerance = 34,
    int BackgroundFeather = 2,
    string WatermarkText = "")
{
    internal bool IsIdentity =>
        ((RotationDegrees % 360) + 360) % 360 == 0 &&
        !FlipHorizontal &&
        !FlipVertical &&
        Crop == PhotoCropPreset.Original &&
        Filter == PhotoFilterPreset.None &&
        Math.Abs(Brightness) < 0.1 &&
        Math.Abs(Contrast) < 0.1 &&
        Math.Abs(Saturation) < 0.1 &&
        Math.Abs(Warmth) < 0.1 &&
        !AutoEnhance &&
        Math.Abs(Exposure) < 0.1 &&
        Math.Abs(Highlights) < 0.1 &&
        Math.Abs(Shadows) < 0.1 &&
        Math.Abs(Tint) < 0.1 &&
        Math.Abs(Vibrance) < 0.1 &&
        SkinSmooth < 0.5 &&
        Sharpen < 0.5 &&
        Math.Abs(Vignette) < 0.5 &&
        Grain < 0.5 &&
        Math.Abs(StraightenDegrees) < 0.05 &&
        BackgroundMode == PhotoBackgroundMode.Off &&
        string.IsNullOrWhiteSpace(WatermarkText) &&
        (Annotations is null || Annotations.Length == 0);
}

internal sealed record PhotoPixelBuffer(int Width, int Height, byte[] Bgra32);

internal sealed class PhotoEditHistory
{
    private const int MaxEntries = 30;
    private readonly List<PhotoEditState> _undo = [];
    private readonly List<PhotoEditState> _redo = [];

    internal bool CanUndo => _undo.Count > 0;
    internal bool CanRedo => _redo.Count > 0;

    internal void Push(PhotoEditState previous)
    {
        _undo.Add(previous);
        if (_undo.Count > MaxEntries) _undo.RemoveAt(0);
        _redo.Clear();
    }

    internal PhotoEditState? Undo(PhotoEditState current)
    {
        if (_undo.Count == 0) return null;
        var prev = _undo[^1];
        _undo.RemoveAt(_undo.Count - 1);
        _redo.Add(current);
        return prev;
    }

    internal PhotoEditState? Redo(PhotoEditState current)
    {
        if (_redo.Count == 0) return null;
        var next = _redo[^1];
        _redo.RemoveAt(_redo.Count - 1);
        _undo.Add(current);
        return next;
    }

    internal void Clear()
    {
        _undo.Clear();
        _redo.Clear();
    }
}

internal static class PhotoEditorEngine
{
    internal static (int X, int Y, int Width, int Height) ComputeCropBounds(int srcW, int srcH, PhotoCropPreset preset)
    {
        if (srcW <= 0 || srcH <= 0) return (0, 0, 1, 1);

        int cw;
        int ch;
        switch (preset)
        {
            case PhotoCropPreset.Square1x1:
                cw = ch = Math.Min(srcW, srcH);
                break;
            case PhotoCropPreset.Wide16x9:
                if (srcW * 9 >= srcH * 16)
                {
                    ch = srcH;
                    cw = Math.Max(1, (int)Math.Round(srcH * 16.0 / 9.0));
                }
                else
                {
                    cw = srcW;
                    ch = Math.Max(1, (int)Math.Round(srcW * 9.0 / 16.0));
                }
                break;
            case PhotoCropPreset.Classic4x3:
                if (srcW * 3 >= srcH * 4)
                {
                    ch = srcH;
                    cw = Math.Max(1, (int)Math.Round(srcH * 4.0 / 3.0));
                }
                else
                {
                    cw = srcW;
                    ch = Math.Max(1, (int)Math.Round(srcW * 3.0 / 4.0));
                }
                break;
            case PhotoCropPreset.Center80:
                cw = Math.Max(1, (int)Math.Round(srcW * 0.8));
                ch = Math.Max(1, (int)Math.Round(srcH * 0.8));
                break;
            case PhotoCropPreset.Story9x16:
                if (srcW * 16 >= srcH * 9) { ch = srcH; cw = Math.Max(1, (int)Math.Round(srcH * 9.0 / 16.0)); }
                else { cw = srcW; ch = Math.Max(1, (int)Math.Round(srcW * 16.0 / 9.0)); }
                break;
            case PhotoCropPreset.Portrait4x5:
                if (srcW * 5 >= srcH * 4) { ch = srcH; cw = Math.Max(1, (int)Math.Round(srcH * 4.0 / 5.0)); }
                else { cw = srcW; ch = Math.Max(1, (int)Math.Round(srcW * 5.0 / 4.0)); }
                break;
            case PhotoCropPreset.Photo3x2:
                if (srcW * 2 >= srcH * 3) { ch = srcH; cw = Math.Max(1, (int)Math.Round(srcH * 3.0 / 2.0)); }
                else { cw = srcW; ch = Math.Max(1, (int)Math.Round(srcW * 2.0 / 3.0)); }
                break;
            default:
                return (0, 0, srcW, srcH);
        }

        cw = Math.Clamp(cw, 1, srcW);
        ch = Math.Clamp(ch, 1, srcH);
        var cx = Math.Max(0, (srcW - cw) / 2);
        var cy = Math.Max(0, (srcH - ch) / 2);
        return (cx, cy, cw, ch);
    }

    internal static PhotoPixelBuffer ApplyEdits(PhotoPixelBuffer source, PhotoEditState state)
    {
        if (source.Width <= 0 || source.Height <= 0 || source.Bgra32.Length < source.Width * source.Height * 4)
            return new PhotoPixelBuffer(1, 1, new byte[4]);

        var (cx, cy, cw, ch) = ComputeCropBounds(source.Width, source.Height, state.Crop);
        var rot = ((state.RotationDegrees % 360) + 360) % 360;
        var swap = rot == 90 || rot == 270;
        var dstW = swap ? ch : cw;
        var dstH = swap ? cw : ch;
        var dst = new byte[dstW * dstH * 4];
        var src = source.Bgra32;
        var srcStride = source.Width * 4;

        var brightness = Math.Clamp(state.Brightness, -100, 100);
        var contrast = Math.Clamp(state.Contrast, -100, 100);
        var saturation = Math.Clamp(state.Saturation, -100, 100);
        var warmth = Math.Clamp(state.Warmth, -100, 100);
        var exposure = Math.Clamp(state.Exposure, -100, 100);
        var highlights = Math.Clamp(state.Highlights, -100, 100);
        var shadows = Math.Clamp(state.Shadows, -100, 100);
        var tint = Math.Clamp(state.Tint, -100, 100);
        var vibrance = Math.Clamp(state.Vibrance, -100, 100);
        var vignette = Math.Clamp(state.Vignette, -100, 100);
        var grain = Math.Clamp(state.Grain, 0, 100);

        switch (state.Filter)
        {
            case PhotoFilterPreset.Vivid:
                saturation = Math.Clamp(saturation + 32, -100, 100);
                contrast = Math.Clamp(contrast + 12, -100, 100);
                break;
            case PhotoFilterPreset.WarmFilm:
                warmth = Math.Clamp(warmth + 28, -100, 100);
                brightness = Math.Clamp(brightness + 4, -100, 100);
                contrast = Math.Clamp(contrast + 6, -100, 100);
                break;
            case PhotoFilterPreset.CoolSlate:
                warmth = Math.Clamp(warmth - 28, -100, 100);
                saturation = Math.Clamp(saturation - 18, -100, 100);
                break;
            case PhotoFilterPreset.Noir:
                contrast = Math.Clamp(contrast + 28, -100, 100);
                break;
            case PhotoFilterPreset.GoldenHour:
                warmth = Math.Clamp(warmth + 42, -100, 100);
                saturation = Math.Clamp(saturation + 18, -100, 100);
                highlights = Math.Clamp(highlights - 12, -100, 100);
                shadows = Math.Clamp(shadows + 14, -100, 100);
                break;
            case PhotoFilterPreset.CyberCyan:
                warmth = Math.Clamp(warmth - 34, -100, 100);
                tint = Math.Clamp(tint - 18, -100, 100);
                contrast = Math.Clamp(contrast + 18, -100, 100);
                vibrance = Math.Clamp(vibrance + 25, -100, 100);
                break;
            case PhotoFilterPreset.MatteVintage:
                contrast = Math.Clamp(contrast - 14, -100, 100);
                saturation = Math.Clamp(saturation - 22, -100, 100);
                shadows = Math.Clamp(shadows + 24, -100, 100);
                warmth = Math.Clamp(warmth + 14, -100, 100);
                break;
            case PhotoFilterPreset.EmeraldCinema:
                tint = Math.Clamp(tint - 22, -100, 100);
                contrast = Math.Clamp(contrast + 16, -100, 100);
                shadows = Math.Clamp(shadows - 10, -100, 100);
                vignette = Math.Clamp(vignette - 22, -100, 100);
                break;
            case PhotoFilterPreset.HighKey:
                exposure = Math.Clamp(exposure + 24, -100, 100);
                highlights = Math.Clamp(highlights + 22, -100, 100);
                shadows = Math.Clamp(shadows + 28, -100, 100);
                break;
            case PhotoFilterPreset.MoodyFade:
                exposure = Math.Clamp(exposure - 16, -100, 100);
                contrast = Math.Clamp(contrast + 18, -100, 100);
                saturation = Math.Clamp(saturation - 24, -100, 100);
                vignette = Math.Clamp(vignette - 35, -100, 100);
                break;
        }

        // Compute optional Auto Enhance statistics from source sample
        double autoLow = 0, autoScale = 1.0, wbGainR = 1.0, wbGainG = 1.0, wbGainB = 1.0;
        if (state.AutoEnhance)
        {
            ComputeAutoEnhanceParams(src, source.Width, source.Height, out autoLow, out autoScale, out wbGainR, out wbGainG, out wbGainB);
            vibrance = Math.Clamp(vibrance + 14, -100, 100);
        }

        var contrastScale = (100.0 + contrast) / 100.0;
        var satScale = (100.0 + saturation) / 100.0;
        var exposureMul = Math.Pow(2.0, exposure / 50.0);
        var brightOffset = brightness * 1.2;
        var warmShift = warmth * 0.45;
        var tintShift = tint * 0.35;
        var filter = state.Filter;
        var flipH = state.FlipHorizontal;
        var flipV = state.FlipVertical;
        var hasWarm = Math.Abs(warmShift) > 0.01;
        var hasTint = Math.Abs(tintShift) > 0.01;
        var hasExposure = Math.Abs(exposure) > 0.05;
        var hasHlSh = Math.Abs(highlights) > 0.1 || Math.Abs(shadows) > 0.1;
        var hasBright = Math.Abs(brightOffset) > 0.01;
        var hasContrast = Math.Abs(contrast) > 0.01;
        var hasSat = Math.Abs(saturation) > 0.01 && filter is not (PhotoFilterPreset.Grayscale or PhotoFilterPreset.Noir);
        var hasVib = Math.Abs(vibrance) > 0.1 && filter is not (PhotoFilterPreset.Grayscale or PhotoFilterPreset.Noir);
        var hasVig = Math.Abs(vignette) > 0.5;
        var hasGrain = grain > 0.5;
        var hasStraighten = Math.Abs(state.StraightenDegrees) >= 0.05;
        double cosS = 1.0, sinS = 0.0, invZoom = 1.0;
        if (hasStraighten)
        {
            var rad = Math.Clamp(state.StraightenDegrees, -45.0, 45.0) * Math.PI / 180.0;
            cosS = Math.Cos(rad);
            sinS = Math.Sin(rad);
            var absCos = Math.Abs(cosS);
            var absSin = Math.Abs(sinS);
            var aspect = dstW > 0 && dstH > 0 ? Math.Max(dstW / (double)dstH, dstH / (double)dstW) : 1.0;
            var zoom = absCos + absSin * aspect;
            invZoom = zoom > 1.0 ? 1.0 / zoom : 1.0;
        }
        var halfW = (dstW - 1) * 0.5;
        var halfH = (dstH - 1) * 0.5;
        var maxDistSq = Math.Max(1.0, halfW * halfW + halfH * halfH);
        var srcWidth = source.Width;
        var srcHeight = source.Height;

        void SampleCropLocal(double fx, double fy, out double ob, out double og, out double orr, out byte oa)
        {
            if (!hasStraighten)
            {
                var sx = Math.Clamp(cx + (int)fx, 0, srcWidth - 1);
                var sy = Math.Clamp(cy + (int)fy, 0, srcHeight - 1);
                var sIdx = sy * srcStride + sx * 4;
                oa = src[sIdx + 3];
                if (oa == 0) { ob = og = orr = 0; return; }
                ob = src[sIdx];
                og = src[sIdx + 1];
                orr = src[sIdx + 2];
                if (oa < 255) { var invA = 255.0 / oa; ob *= invA; og *= invA; orr *= invA; }
                return;
            }
            var x0 = Math.Clamp((int)Math.Floor(fx), 0, cw - 1);
            var y0 = Math.Clamp((int)Math.Floor(fy), 0, ch - 1);
            var x1 = Math.Clamp(x0 + 1, 0, cw - 1);
            var y1 = Math.Clamp(y0 + 1, 0, ch - 1);
            var tx = Math.Clamp(fx - x0, 0.0, 1.0);
            var ty = Math.Clamp(fy - y0, 0.0, 1.0);
            int p00 = (cy + y0) * srcStride + (cx + x0) * 4;
            int p10 = (cy + y0) * srcStride + (cx + x1) * 4;
            int p01 = (cy + y1) * srcStride + (cx + x0) * 4;
            int p11 = (cy + y1) * srcStride + (cx + x1) * 4;
            double w00 = (1 - tx) * (1 - ty), w10 = tx * (1 - ty), w01 = (1 - tx) * ty, w11 = tx * ty;
            var aF = src[p00 + 3] * w00 + src[p10 + 3] * w10 + src[p01 + 3] * w01 + src[p11 + 3] * w11;
            oa = ClampByte(aF);
            if (oa == 0) { ob = og = orr = 0; return; }
            ob = src[p00] * w00 + src[p10] * w10 + src[p01] * w01 + src[p11] * w11;
            og = src[p00 + 1] * w00 + src[p10 + 1] * w10 + src[p01 + 1] * w01 + src[p11 + 1] * w11;
            orr = src[p00 + 2] * w00 + src[p10 + 2] * w10 + src[p01 + 2] * w01 + src[p11 + 2] * w11;
            if (aF > 0.5 && aF < 254.5) { var invA = 255.0 / aF; ob *= invA; og *= invA; orr *= invA; }
        }

        void ProcessRow(int dy)
        {
            for (var dx = 0; dx < dstW; dx++)
            {
                double ox = dx;
                double oy = dy;
                if (hasStraighten)
                {
                    var u = (dx - halfW) * invZoom;
                    var v = (dy - halfH) * invZoom;
                    ox = u * cosS + v * sinS + halfW;
                    oy = -u * sinS + v * cosS + halfH;
                }

                // Inverse transform from oriented coordinates (ox, oy) -> crop-local (lx, ly)
                double lx = rot switch
                {
                    90 => oy,
                    180 => cw - 1 - ox,
                    270 => cw - 1 - oy,
                    _ => ox,
                };
                double ly = rot switch
                {
                    90 => ch - 1 - ox,
                    180 => ch - 1 - oy,
                    270 => ox,
                    _ => oy,
                };

                if (flipH) lx = cw - 1 - lx;
                if (flipV) ly = ch - 1 - ly;

                SampleCropLocal(lx, ly, out var b, out var g, out var r, out var a);
                var dIdx = (dy * dstW + dx) * 4;
                if (a == 0)
                {
                    dst[dIdx] = 0;
                    dst[dIdx + 1] = 0;
                    dst[dIdx + 2] = 0;
                    dst[dIdx + 3] = 0;
                    continue;
                }

                if (state.AutoEnhance)
                {
                    r = (r * wbGainR - autoLow) * autoScale;
                    g = (g * wbGainG - autoLow) * autoScale;
                    b = (b * wbGainB - autoLow) * autoScale;
                }

                switch (filter)
                {
                    case PhotoFilterPreset.Grayscale:
                    case PhotoFilterPreset.Noir:
                    {
                        var luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                        r = g = b = luma;
                        break;
                    }
                    case PhotoFilterPreset.Sepia:
                    {
                        var sr = 0.393 * r + 0.769 * g + 0.189 * b;
                        var sg = 0.349 * r + 0.686 * g + 0.168 * b;
                        var sb = 0.272 * r + 0.534 * g + 0.131 * b;
                        r = sr;
                        g = sg;
                        b = sb;
                        break;
                    }
                    case PhotoFilterPreset.Invert:
                        r = 255.0 - r;
                        g = 255.0 - g;
                        b = 255.0 - b;
                        break;
                }

                if (hasExposure)
                {
                    r *= exposureMul;
                    g *= exposureMul;
                    b *= exposureMul;
                }

                if (hasHlSh)
                {
                    var lum = Math.Clamp((0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0, 0.0, 1.0);
                    var shWeight = (1.0 - lum) * (1.0 - lum);
                    var hlWeight = lum * lum;
                    var delta = shadows * 0.65 * shWeight + highlights * 0.65 * hlWeight;
                    r += delta;
                    g += delta;
                    b += delta;
                }

                if (hasWarm)
                {
                    r += warmShift;
                    b -= warmShift;
                }

                if (hasTint)
                {
                    g -= tintShift;
                    r += tintShift * 0.45;
                    b += tintShift * 0.45;
                }

                if (hasBright)
                {
                    r += brightOffset;
                    g += brightOffset;
                    b += brightOffset;
                }

                if (hasContrast)
                {
                    r = (r - 128.0) * contrastScale + 128.0;
                    g = (g - 128.0) * contrastScale + 128.0;
                    b = (b - 128.0) * contrastScale + 128.0;
                }

                if (hasVib)
                {
                    var maxC = Math.Max(r, Math.Max(g, b));
                    var minC = Math.Min(r, Math.Min(g, b));
                    var curSat = maxC > 1.0 ? (maxC - minC) / maxC : 0.0;
                    // Dampen vibrance boost on already saturated regions & warm skin tones
                    var skinGuard = (r > g && g > b && (r - b) > 20) ? 0.55 : 1.0;
                    var vScale = 1.0 + (vibrance / 100.0) * (1.0 - curSat) * skinGuard;
                    var luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                    r = luma + (r - luma) * vScale;
                    g = luma + (g - luma) * vScale;
                    b = luma + (b - luma) * vScale;
                }

                if (hasSat)
                {
                    var luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                    r = luma + (r - luma) * satScale;
                    g = luma + (g - luma) * satScale;
                    b = luma + (b - luma) * satScale;
                }

                if (hasVig)
                {
                    var dxC = dx - halfW;
                    var dyC = dy - halfH;
                    var radNorm = (dxC * dxC + dyC * dyC) / maxDistSq;
                    var vigFactor = 1.0 + (vignette / 100.0) * 0.72 * radNorm * radNorm;
                    r *= vigFactor;
                    g *= vigFactor;
                    b *= vigFactor;
                }

                if (hasGrain)
                {
                    var h = unchecked((uint)(dx * 73856093 ^ dy * 19349663 ^ 83492791));
                    h = (h ^ (h >> 13)) * 1274126177u;
                    var noise = (((h >> 16) & 0xFF) / 255.0 - 0.5) * (grain * 0.42);
                    r += noise;
                    g += noise;
                    b += noise;
                }

                if (a < 255)
                {
                    var aScale = a / 255.0;
                    dst[dIdx] = Math.Min(a, ClampByte(Math.Clamp(b, 0.0, 255.0) * aScale));
                    dst[dIdx + 1] = Math.Min(a, ClampByte(Math.Clamp(g, 0.0, 255.0) * aScale));
                    dst[dIdx + 2] = Math.Min(a, ClampByte(Math.Clamp(r, 0.0, 255.0) * aScale));
                    dst[dIdx + 3] = a;
                }
                else
                {
                    dst[dIdx] = ClampByte(b);
                    dst[dIdx + 1] = ClampByte(g);
                    dst[dIdx + 2] = ClampByte(r);
                    dst[dIdx + 3] = 255;
                }
            }
        }

        if (dstW * dstH >= 65536)
        {
            Parallel.For(0, dstH, ProcessRow);
        }
        else
        {
            for (var dy = 0; dy < dstH; dy++) ProcessRow(dy);
        }

        if (state.SkinSmooth > 0.5 && dstW >= 5 && dstH >= 5)
        {
            ApplySkinSmoothing(dst, dstW, dstH, Math.Clamp(state.SkinSmooth / 100.0, 0.0, 1.0));
        }

        if (state.Sharpen > 0.5 && dstW >= 3 && dstH >= 3)
        {
            ApplyUnsharpMask(dst, dstW, dstH, Math.Clamp(state.Sharpen / 100.0, 0.0, 1.0));
        }

        if (state.BackgroundMode != PhotoBackgroundMode.Off && dstW >= 4 && dstH >= 4)
        {
            ApplyBackgroundEffect(dst, dstW, dstH, state.BackgroundMode, state.BackgroundTolerance, state.BackgroundFeather);
        }

        if (state.Annotations is { Length: > 0 } annotations)
        {
            DrawAnnotations(dst, dstW, dstH, annotations);
        }

        if (!string.IsNullOrWhiteSpace(state.WatermarkText))
        {
            DrawWatermark(dst, dstW, dstH, state.WatermarkText.Trim());
        }

        return new PhotoPixelBuffer(dstW, dstH, dst);
    }

    internal static PhotoPixelBuffer ResizeToMaxEdge(PhotoPixelBuffer src, int maxEdge)
    {
        if (maxEdge <= 0 || Math.Max(src.Width, src.Height) <= maxEdge) return src;
        var scale = maxEdge / (double)Math.Max(src.Width, src.Height);
        var nw = Math.Max(1, (int)Math.Round(src.Width * scale));
        var nh = Math.Max(1, (int)Math.Round(src.Height * scale));
        return ResizeBilinear(src, nw, nh);
    }

    internal static PhotoPixelBuffer Upscale2x(PhotoPixelBuffer source)
    {
        if (source.Width <= 0 || source.Height <= 0) return source;
        var maxEdge = Math.Max(source.Width, source.Height);
        var scale = Math.Min(2.0, 4096.0 / Math.Max(1, maxEdge));
        if (scale <= 1.0) return source;
        var nw = Math.Max(1, (int)Math.Round(source.Width * scale));
        var nh = Math.Max(1, (int)Math.Round(source.Height * scale));
        var upscaled = ResizeBilinear(source, nw, nh);
        var copy = (byte[])upscaled.Bgra32.Clone();
        ApplyUnsharpMask(copy, nw, nh, 0.25);
        return new PhotoPixelBuffer(nw, nh, copy);
    }

    internal static PhotoPixelBuffer MergeHdrFrames(IReadOnlyList<PhotoPixelBuffer> frames)
    {
        if (frames.Count == 0) return new PhotoPixelBuffer(1, 1, new byte[4]);
        if (frames.Count == 1) return frames[0];

        var w = frames[0].Width;
        var h = frames[0].Height;
        var aligned = new byte[frames.Count][];
        for (var i = 0; i < frames.Count; i++)
        {
            var f = frames[i];
            aligned[i] = f.Width == w && f.Height == h ? f.Bgra32 : ResizeBilinear(f, w, h).Bgra32;
        }

        var dst = new byte[w * h * 4];
        var stride = w * 4;
        Parallel.For(0, h, y =>
        {
            var row = y * stride;
            for (var x = 0; x < w; x++)
            {
                var p = row + x * 4;
                double sumB = 0, sumG = 0, sumR = 0, wTotal = 0;
                for (var f = 0; f < aligned.Length; f++)
                {
                    var buf = aligned[f];
                    double b = buf[p], g = buf[p + 1], r = buf[p + 2];
                    var l = (0.114 * b + 0.587 * g + 0.299 * r) / 255.0;
                    var wExp = Math.Exp(-((l - 0.5) * (l - 0.5)) / 0.08);
                    var maxC = Math.Max(r, Math.Max(g, b));
                    var minC = Math.Min(r, Math.Min(g, b));
                    var wSat = 0.2 + (maxC - minC) / 255.0;
                    var weight = Math.Max(0.001, wExp * wSat);
                    sumB += b * weight;
                    sumG += g * weight;
                    sumR += r * weight;
                    wTotal += weight;
                }
                dst[p] = ClampByte(sumB / wTotal);
                dst[p + 1] = ClampByte(sumG / wTotal);
                dst[p + 2] = ClampByte(sumR / wTotal);
                dst[p + 3] = 255;
            }
        });
        return new PhotoPixelBuffer(w, h, dst);
    }

    private static PhotoPixelBuffer ResizeBilinear(PhotoPixelBuffer src, int nw, int nh)
    {
        if (src.Width == nw && src.Height == nh) return src;
        var dst = new byte[nw * nh * 4];
        var xRatio = src.Width / (double)nw;
        var yRatio = src.Height / (double)nh;
        var srcStride = src.Width * 4;
        Parallel.For(0, nh, y =>
        {
            var sy = Math.Clamp(y * yRatio, 0, src.Height - 1);
            var y0 = (int)Math.Floor(sy);
            var y1 = Math.Min(src.Height - 1, y0 + 1);
            var ty = sy - y0;
            for (var x = 0; x < nw; x++)
            {
                var sx = Math.Clamp(x * xRatio, 0, src.Width - 1);
                var x0 = (int)Math.Floor(sx);
                var x1 = Math.Min(src.Width - 1, x0 + 1);
                var tx = sx - x0;
                int p00 = y0 * srcStride + x0 * 4, p10 = y0 * srcStride + x1 * 4;
                int p01 = y1 * srcStride + x0 * 4, p11 = y1 * srcStride + x1 * 4;
                double w00 = (1 - tx) * (1 - ty), w10 = tx * (1 - ty), w01 = (1 - tx) * ty, w11 = tx * ty;
                var d = (y * nw + x) * 4;
                dst[d] = ClampByte(src.Bgra32[p00] * w00 + src.Bgra32[p10] * w10 + src.Bgra32[p01] * w01 + src.Bgra32[p11] * w11);
                dst[d + 1] = ClampByte(src.Bgra32[p00 + 1] * w00 + src.Bgra32[p10 + 1] * w10 + src.Bgra32[p01 + 1] * w01 + src.Bgra32[p11 + 1] * w11);
                dst[d + 2] = ClampByte(src.Bgra32[p00 + 2] * w00 + src.Bgra32[p10 + 2] * w10 + src.Bgra32[p01 + 2] * w01 + src.Bgra32[p11 + 2] * w11);
                dst[d + 3] = ClampByte(src.Bgra32[p00 + 3] * w00 + src.Bgra32[p10 + 3] * w10 + src.Bgra32[p01 + 3] * w01 + src.Bgra32[p11 + 3] * w11);
            }
        });
        return new PhotoPixelBuffer(nw, nh, dst);
    }

    private static void ComputeAutoEnhanceParams(byte[] src, int w, int h, out double low, out double scale, out double gainR, out double gainG, out double gainB)
    {
        var hist = new int[256];
        long sumR = 0, sumG = 0, sumB = 0, count = 0;
        var step = Math.Max(1, (int)Math.Sqrt((w * h) / 48000.0));
        for (var y = 0; y < h; y += step)
        {
            var row = y * w * 4;
            for (var x = 0; x < w; x += step)
            {
                var i = row + x * 4;
                if (src[i + 3] < 16) continue;
                var lum = Math.Clamp((int)(0.2126 * src[i + 2] + 0.7152 * src[i + 1] + 0.0722 * src[i]), 0, 255);
                hist[lum]++;
                sumB += src[i];
                sumG += src[i + 1];
                sumR += src[i + 2];
                count++;
            }
        }
        if (count < 16)
        {
            low = 0; scale = 1.0; gainR = gainG = gainB = 1.0;
            return;
        }
        var loTarget = (int)(count * 0.01);
        var hiTarget = (int)(count * 0.99);
        int acc = 0, loBin = 0, hiBin = 255;
        for (var b = 0; b < 256; b++) { acc += hist[b]; if (acc >= loTarget) { loBin = b; break; } }
        acc = 0;
        for (var b = 255; b >= 0; b--) { acc += hist[b]; if (acc >= count - hiTarget) { hiBin = b; break; } }
        var span = Math.Max(48, hiBin - loBin);
        low = loBin * 0.65;
        scale = Math.Clamp(255.0 / (span + (255 - hiBin) * 0.35 + loBin * 0.35), 0.85, 1.45);
        var avgR = Math.Max(12.0, sumR / (double)count);
        var avgG = Math.Max(12.0, sumG / (double)count);
        var avgB = Math.Max(12.0, sumB / (double)count);
        var gray = (avgR + avgG + avgB) / 3.0;
        gainR = 0.5 + 0.5 * Math.Clamp(gray / avgR, 0.82, 1.22);
        gainG = 0.5 + 0.5 * Math.Clamp(gray / avgG, 0.82, 1.22);
        gainB = 0.5 + 0.5 * Math.Clamp(gray / avgB, 0.82, 1.22);
    }

    private static void ApplySkinSmoothing(byte[] bgra, int w, int h, double strength)
    {
        var copy = (byte[])bgra.Clone();
        var stride = w * 4;
        const int edgeThresholdSq = 28 * 28 * 3;
        Parallel.For(1, h - 1, y =>
        {
            var yMin = Math.Max(0, y - 2);
            var yMax = Math.Min(h - 1, y + 2);
            for (var x = 1; x < w - 1; x++)
            {
                var cIdx = y * stride + x * 4;
                if (copy[cIdx + 3] < 32) continue;
                int cb = copy[cIdx], cg = copy[cIdx + 1], cr = copy[cIdx + 2];
                // Boost blend slightly inside warm skin-tone range while keeping eyes/high-contrast edges sharp
                var isSkinTone = cr > 85 && cg > 40 && cb > 20 && cr > cg && (cr - Math.Min(cg, cb)) > 15;
                var localStrength = isSkinTone ? strength * 0.88 : strength * 0.45;
                int sumB = 0, sumG = 0, sumR = 0, wSum = 0;
                var xMin = Math.Max(0, x - 2);
                var xMax = Math.Min(w - 1, x + 2);
                for (var ny = yMin; ny <= yMax; ny++)
                {
                    var nRow = ny * stride;
                    for (var nx = xMin; nx <= xMax; nx++)
                    {
                        var nIdx = nRow + nx * 4;
                        int db = copy[nIdx] - cb, dg = copy[nIdx + 1] - cg, dr = copy[nIdx + 2] - cr;
                        if (db * db + dg * dg + dr * dr <= edgeThresholdSq)
                        {
                            sumB += copy[nIdx];
                            sumG += copy[nIdx + 1];
                            sumR += copy[nIdx + 2];
                            wSum++;
                        }
                    }
                }
                if (wSum > 1)
                {
                    var blurB = sumB / (double)wSum;
                    var blurG = sumG / (double)wSum;
                    var blurR = sumR / (double)wSum;
                    bgra[cIdx] = ClampByte(cb + (blurB - cb) * localStrength);
                    bgra[cIdx + 1] = ClampByte(cg + (blurG - cg) * localStrength);
                    bgra[cIdx + 2] = ClampByte(cr + (blurR - cr) * localStrength);
                }
            }
        });
    }

    private static void ApplyUnsharpMask(byte[] bgra, int w, int h, double strength)
    {
        var copy = (byte[])bgra.Clone();
        var stride = w * 4;
        var amount = strength * 1.45;
        Parallel.For(1, h - 1, y =>
        {
            for (var x = 1; x < w - 1; x++)
            {
                var c = y * stride + x * 4;
                if (copy[c + 3] < 32) continue;
                for (var ch = 0; ch < 3; ch++)
                {
                    var avg = (copy[c - stride - 4 + ch] + copy[c - stride + ch] + copy[c - stride + 4 + ch] +
                               copy[c - 4 + ch] + copy[c + ch] + copy[c + 4 + ch] +
                               copy[c + stride - 4 + ch] + copy[c + stride + ch] + copy[c + stride + 4 + ch]) / 9.0;
                    var sharpened = copy[c + ch] + amount * (copy[c + ch] - avg);
                    bgra[c + ch] = ClampByte(sharpened);
                }
            }
        });
    }

    private static void ApplyBackgroundEffect(byte[] bgra, int w, int h, PhotoBackgroundMode mode, double tolerance, int feather)
    {
        // Quantize border colors to find dominant backdrop seeds cleanly
        var borderRing = Math.Clamp(Math.Min(w, h) / 48, 2, 6);
        var buckets = new Dictionary<int, (long SumB, long SumG, long SumR, int Count)>();
        void SampleSeed(int x, int y)
        {
            var i = (y * w + x) * 4;
            if (bgra[i + 3] < 128) return;
            var key = ((bgra[i + 2] >> 4) << 8) | ((bgra[i + 1] >> 4) << 4) | (bgra[i] >> 4);
            buckets.TryGetValue(key, out var cur);
            buckets[key] = (cur.SumB + bgra[i], cur.SumG + bgra[i + 1], cur.SumR + bgra[i + 2], cur.Count + 1);
        }
        for (var y = 0; y < h; y++)
        {
            for (var x = 0; x < borderRing; x++) { SampleSeed(x, y); SampleSeed(w - 1 - x, y); }
        }
        for (var x = borderRing; x < w - borderRing; x++)
        {
            for (var y = 0; y < borderRing; y++) { SampleSeed(x, y); SampleSeed(x, h - 1 - y); }
        }
        if (buckets.Count == 0) return;

        var seeds = buckets.Values
            .OrderByDescending(v => v.Count)
            .Take(6)
            .Select(v => (B: (byte)(v.SumB / v.Count), G: (byte)(v.SumG / v.Count), R: (byte)(v.SumR / v.Count)))
            .ToArray();

        var maxDistSq = Math.Pow(Math.Clamp(tolerance, 8.0, 90.0) * 1.95, 2.0);
        var neighborStepSq = Math.Pow(Math.Clamp(tolerance, 8.0, 90.0) * 0.65, 2.0);

        bool MatchesSeed(int idx)
        {
            if (bgra[idx + 3] < 32) return true;
            int b = bgra[idx], g = bgra[idx + 1], r = bgra[idx + 2];
            foreach (var s in seeds)
            {
                double dr = r - s.R, dg = g - s.G, db = b - s.B;
                if (0.30 * dr * dr + 0.59 * dg * dg + 0.11 * db * db <= maxDistSq) return true;
            }
            return false;
        }

        // Border-seeded 4-connected BFS protects interior subject regions even if similar in color to the backdrop
        var totalPixels = w * h;
        var isBg = new bool[totalPixels];
        var queue = new int[totalPixels];
        int head = 0, tail = 0;
        void TryEnqueue(int p)
        {
            if (isBg[p]) return;
            if (MatchesSeed(p * 4))
            {
                isBg[p] = true;
                queue[tail++] = p;
            }
        }
        for (var x = 0; x < w; x++) { TryEnqueue(x); TryEnqueue((h - 1) * w + x); }
        for (var y = 1; y < h - 1; y++) { TryEnqueue(y * w); TryEnqueue(y * w + (w - 1)); }

        while (head < tail)
        {
            var p = queue[head++];
            int px = p % w, py = p / w;
            var pIdx = p * 4;
            void CheckNeighbor(int np)
            {
                if (isBg[np]) return;
                var nIdx = np * 4;
                if (MatchesSeed(nIdx))
                {
                    double dr = bgra[nIdx + 2] - bgra[pIdx + 2];
                    double dg = bgra[nIdx + 1] - bgra[pIdx + 1];
                    double db = bgra[nIdx] - bgra[pIdx];
                    if (0.30 * dr * dr + 0.59 * dg * dg + 0.11 * db * db <= neighborStepSq * 2.2)
                    {
                        isBg[np] = true;
                        queue[tail++] = np;
                    }
                }
            }
            if (px > 0) CheckNeighbor(p - 1);
            if (px < w - 1) CheckNeighbor(p + 1);
            if (py > 0) CheckNeighbor(p - w);
            if (py < h - 1) CheckNeighbor(p + w);
        }

        // Build feathered foreground alpha matte (0 = background, 255 = foreground)
        var matte = new byte[totalPixels];
        for (var i = 0; i < totalPixels; i++) matte[i] = isBg[i] ? (byte)0 : bgra[i * 4 + 3];
        var radius = Math.Clamp(feather, 0, 6);
        if (radius > 0)
        {
            var tmp = new byte[totalPixels];
            var win = radius * 2 + 1;
            Parallel.For(0, h, y =>
            {
                var row = y * w;
                for (var x = 0; x < w; x++)
                {
                    int acc = 0;
                    for (var k = -radius; k <= radius; k++) acc += matte[row + Math.Clamp(x + k, 0, w - 1)];
                    tmp[row + x] = (byte)(acc / win);
                }
            });
            Parallel.For(0, h, y =>
            {
                for (var x = 0; x < w; x++)
                {
                    int acc = 0;
                    for (var k = -radius; k <= radius; k++) acc += tmp[Math.Clamp(y + k, 0, h - 1) * w + x];
                    matte[y * w + x] = isBg[y * w + x] ? Math.Min((byte)(acc / win), (byte)160) : (byte)(acc / win);
                }
            });
        }

        if (mode == PhotoBackgroundMode.TransparentCutout)
        {
            Parallel.For(0, totalPixels, p =>
            {
                var i = p * 4;
                var ma = matte[p];
                if (ma == 0)
                {
                    bgra[i] = bgra[i + 1] = bgra[i + 2] = bgra[i + 3] = 0;
                    return;
                }
                var scale = ma / 255.0;
                bgra[i] = Math.Min(ma, ClampByte(bgra[i] * scale));
                bgra[i + 1] = Math.Min(ma, ClampByte(bgra[i + 1] * scale));
                bgra[i + 2] = Math.Min(ma, ClampByte(bgra[i + 2] * scale));
                bgra[i + 3] = ma;
            });
            return;
        }

        if (mode is PhotoBackgroundMode.SolidWhite or PhotoBackgroundMode.StudioDark)
        {
            var (fillB, fillG, fillR) = mode == PhotoBackgroundMode.SolidWhite
                ? ((byte)255, (byte)255, (byte)255)
                : ((byte)31, (byte)23, (byte)20);
            Parallel.For(0, totalPixels, p =>
            {
                var i = p * 4;
                var alpha = matte[p] / 255.0;
                var inv = 1.0 - alpha;
                bgra[i] = ClampByte(bgra[i] * alpha + fillB * inv);
                bgra[i + 1] = ClampByte(bgra[i + 1] * alpha + fillG * inv);
                bgra[i + 2] = ClampByte(bgra[i + 2] * alpha + fillR * inv);
                bgra[i + 3] = 255;
            });
            return;
        }

        // PortraitBlur bokeh backdrop
        var bokeh = BlurBgraCopy(bgra, w, h, radius: 7);
        Parallel.For(0, totalPixels, p =>
        {
            var i = p * 4;
            var alpha = matte[p] / 255.0;
            var inv = 1.0 - alpha;
            bgra[i] = ClampByte(bgra[i] * alpha + bokeh[i] * inv);
            bgra[i + 1] = ClampByte(bgra[i + 1] * alpha + bokeh[i + 1] * inv);
            bgra[i + 2] = ClampByte(bgra[i + 2] * alpha + bokeh[i + 2] * inv);
            bgra[i + 3] = 255;
        });
    }

    private static byte[] BlurBgraCopy(byte[] src, int w, int h, int radius)
    {
        var tmp = new byte[src.Length];
        var dst = new byte[src.Length];
        var win = radius * 2 + 1;
        Parallel.For(0, h, y =>
        {
            var row = y * w * 4;
            for (var x = 0; x < w; x++)
            {
                int b = 0, g = 0, r = 0;
                for (var k = -radius; k <= radius; k++)
                {
                    var s = row + Math.Clamp(x + k, 0, w - 1) * 4;
                    b += src[s]; g += src[s + 1]; r += src[s + 2];
                }
                var d = row + x * 4;
                tmp[d] = (byte)(b / win); tmp[d + 1] = (byte)(g / win); tmp[d + 2] = (byte)(r / win); tmp[d + 3] = src[d + 3];
            }
        });
        Parallel.For(0, h, y =>
        {
            for (var x = 0; x < w; x++)
            {
                int b = 0, g = 0, r = 0;
                for (var k = -radius; k <= radius; k++)
                {
                    var s = (Math.Clamp(y + k, 0, h - 1) * w + x) * 4;
                    b += tmp[s]; g += tmp[s + 1]; r += tmp[s + 2];
                }
                var d = (y * w + x) * 4;
                dst[d] = (byte)(b / win); dst[d + 1] = (byte)(g / win); dst[d + 2] = (byte)(r / win); dst[d + 3] = tmp[d + 3];
            }
        });
        return dst;
    }

    private static void DrawAnnotations(byte[] bgra, int width, int height, PhotoAnnotation[] annotations)
    {
        var thickness = Math.Clamp((int)Math.Round(Math.Min(width, height) * 0.012), 2, 6);
        foreach (var ann in annotations)
        {
            var x0 = Math.Clamp((int)Math.Round(ann.Left * width), 0, Math.Max(0, width - 1));
            var y0 = Math.Clamp((int)Math.Round(ann.Top * height), 0, Math.Max(0, height - 1));
            var x1 = Math.Clamp((int)Math.Round((ann.Left + ann.Width) * width), x0 + 1, width);
            var y1 = Math.Clamp((int)Math.Round((ann.Top + ann.Height) * height), y0 + 1, height);

            if (ann.Kind == PhotoAnnotationKind.HighlightRect)
            {
                var alpha = ann.A / 255.0;
                var inv = 1.0 - alpha;
                for (var y = y0; y < y1; y++)
                {
                    var rowBase = y * width * 4;
                    for (var x = x0; x < x1; x++)
                    {
                        var i = rowBase + x * 4;
                        bgra[i] = ClampByte(bgra[i] * inv + ann.B * alpha);
                        bgra[i + 1] = ClampByte(bgra[i + 1] * inv + ann.G * alpha);
                        bgra[i + 2] = ClampByte(bgra[i + 2] * inv + ann.R * alpha);
                    }
                }
            }
            else if (ann.Kind == PhotoAnnotationKind.OutlineBox)
            {
                for (var y = y0; y < y1; y++)
                {
                    var rowBase = y * width * 4;
                    var isTopBottom = y < y0 + thickness || y >= y1 - thickness;
                    for (var x = x0; x < x1; x++)
                    {
                        if (!isTopBottom && x >= x0 + thickness && x < x1 - thickness) continue;
                        var i = rowBase + x * 4;
                        bgra[i] = ann.B;
                        bgra[i + 1] = ann.G;
                        bgra[i + 2] = ann.R;
                        bgra[i + 3] = 255;
                    }
                }
            }
            else if (ann.Kind == PhotoAnnotationKind.BlurRegion)
            {
                var block = Math.Clamp(Math.Min(width, height) / 36, 8, 20);
                for (var by = y0; by < y1; by += block)
                {
                    var byEnd = Math.Min(y1, by + block);
                    for (var bx = x0; bx < x1; bx += block)
                    {
                        var bxEnd = Math.Min(x1, bx + block);
                        long sb = 0, sg = 0, sr = 0, cnt = 0;
                        for (var y = by; y < byEnd; y++)
                        {
                            var row = y * width * 4;
                            for (var x = bx; x < bxEnd; x++)
                            {
                                var idx = row + x * 4;
                                sb += bgra[idx]; sg += bgra[idx + 1]; sr += bgra[idx + 2]; cnt++;
                            }
                        }
                        if (cnt == 0) continue;
                        byte ab = (byte)(sb / cnt), ag = (byte)(sg / cnt), ar = (byte)(sr / cnt);
                        for (var y = by; y < byEnd; y++)
                        {
                            var row = y * width * 4;
                            for (var x = bx; x < bxEnd; x++)
                            {
                                var idx = row + x * 4;
                                bgra[idx] = ab; bgra[idx + 1] = ag; bgra[idx + 2] = ar;
                            }
                        }
                    }
                }
            }
        }
    }

    private static void DrawWatermark(byte[] bgra, int width, int height, string text)
    {
        var label = text.ToUpperInvariant();
        if (label.Length > 36) label = label[..36];
        var scale = Math.Clamp(width / 260, 1, 5);
        var glyphW = 5 * scale;
        var glyphGap = 2 * scale;
        var totalW = label.Length * (glyphW + glyphGap);
        var startX = Math.Max(8, width - totalW - Math.Max(10, scale * 6));
        var startY = Math.Max(8, height - 7 * scale - Math.Max(10, scale * 5));

        void BlitChar(int cx, int cy, byte[] rows, byte shade, double alpha)
        {
            var inv = 1.0 - alpha;
            for (var ry = 0; ry < 7; ry++)
            {
                var bits = rows[ry];
                for (var rx = 0; rx < 5; rx++)
                {
                    if ((bits & (1 << (4 - rx))) == 0) continue;
                    for (var sy = 0; sy < scale; sy++)
                    {
                        var py = cy + ry * scale + sy;
                        if (py < 0 || py >= height) continue;
                        for (var sx = 0; sx < scale; sx++)
                        {
                            var px = cx + rx * scale + sx;
                            if (px < 0 || px >= width) continue;
                            var idx = (py * width + px) * 4;
                            bgra[idx] = ClampByte(bgra[idx] * inv + shade * alpha);
                            bgra[idx + 1] = ClampByte(bgra[idx + 1] * inv + shade * alpha);
                            bgra[idx + 2] = ClampByte(bgra[idx + 2] * inv + shade * alpha);
                            if (bgra[idx + 3] < 220) bgra[idx + 3] = 220;
                        }
                    }
                }
            }
        }

        for (var c = 0; c < label.Length; c++)
        {
            var rows = Glyph5x7(label[c]);
            var x = startX + c * (glyphW + glyphGap);
            BlitChar(x + scale, startY + scale, rows, 0, 0.55);
            BlitChar(x, startY, rows, 255, 0.85);
        }
    }

    private static byte[] Glyph5x7(char ch) => ch switch
    {
        'A' => [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        'B' => [0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E],
        'C' => [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E],
        'D' => [0x1E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x1E],
        'E' => [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F],
        'F' => [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10],
        'G' => [0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F],
        'H' => [0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        'I' => [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E],
        'J' => [0x07, 0x02, 0x02, 0x02, 0x12, 0x12, 0x0C],
        'K' => [0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11],
        'L' => [0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F],
        'M' => [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11],
        'N' => [0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11],
        'O' => [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        'P' => [0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10],
        'Q' => [0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D],
        'R' => [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11],
        'S' => [0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E],
        'T' => [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04],
        'U' => [0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        'V' => [0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04],
        'W' => [0x11, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11],
        'X' => [0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11],
        'Y' => [0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04],
        'Z' => [0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F],
        '0' => [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E],
        '1' => [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E],
        '2' => [0x0E, 0x11, 0x01, 0x06, 0x08, 0x10, 0x1F],
        '3' => [0x1F, 0x02, 0x04, 0x06, 0x01, 0x11, 0x0E],
        '4' => [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02],
        '5' => [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E],
        '6' => [0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E],
        '7' => [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08],
        '8' => [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E],
        '9' => [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C],
        '.' => [0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C],
        '-' => [0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00],
        '©' => [0x0E, 0x11, 0x16, 0x14, 0x16, 0x11, 0x0E],
        ' ' => [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00],
        _ => [0x00, 0x00, 0x04, 0x00, 0x04, 0x00, 0x00],
    };

    internal static string BuildDefaultExportPath(string sourcePath, string extension = ".png")
    {
        var ext = extension.StartsWith('.') ? extension : "." + extension;
        var full = Path.GetFullPath(sourcePath);
        var dir = Path.GetDirectoryName(full) ?? "";
        var stem = Path.GetFileNameWithoutExtension(full);
        var candidate = Path.Combine(dir, $"{stem}-edited{ext}");
        var n = 2;
        while (File.Exists(candidate))
        {
            candidate = Path.Combine(dir, $"{stem}-edited-{n++}{ext}");
        }
        return candidate;
    }

    internal static void ValidateExportPath(string sourcePath, string outputPath)
    {
        if (string.IsNullOrWhiteSpace(outputPath))
            throw new ReaderException("Specify an output file path.");

        var fullOut = Path.GetFullPath(outputPath);
        if (FileExclusionFilter.ShouldExclude(fullOut))
            throw new ReaderException("Target filename is excluded by Makaw privacy rules.");

        if (!string.IsNullOrWhiteSpace(sourcePath) &&
            string.Equals(Path.GetFullPath(sourcePath), fullOut, StringComparison.OrdinalIgnoreCase))
        {
            throw new ReaderException("Save Copy must write to a new filename to keep your original photo untouched.");
        }
    }

    private static byte ClampByte(double value) =>
        value <= 0 ? (byte)0 : value >= 255 ? (byte)255 : (byte)Math.Round(value);
}

// ---------- 2. Echo 5-Band Hardware DSP Equalizer Service ----------

internal sealed class AudioEqualizerProfile
{
    public bool Enabled { get; set; }
    public string PresetName { get; set; } = "Flat";
    public double PreampDb { get; set; }
    public double[] BandGainsDb { get; set; } = [0, 0, 0, 0, 0];
    public double LoudnessBoostDb { get; set; }
    public string OutputProfile { get; set; } = "Default";
    public double CrossfadeSec { get; set; }
    public Dictionary<string, AudioEqualizerProfile>? DeviceProfiles { get; set; }

    internal AudioEqualizerProfile Clone() => new()
    {
        Enabled = Enabled,
        PresetName = PresetName,
        PreampDb = PreampDb,
        BandGainsDb = [.. (BandGainsDb?.Length == 5 ? BandGainsDb : [0, 0, 0, 0, 0])],
        LoudnessBoostDb = LoudnessBoostDb,
        OutputProfile = OutputProfile,
        CrossfadeSec = CrossfadeSec,
        DeviceProfiles = DeviceProfiles?.ToDictionary(p => p.Key, p => p.Value.Clone(), StringComparer.OrdinalIgnoreCase),
    };
}

internal static class AudioEqualizerService
{
    internal static readonly double[] StandardBandHz = [60.0, 230.0, 910.0, 3600.0, 14000.0];
    internal static readonly string[] BandLabels = ["60 Hz", "230 Hz", "910 Hz", "3.6 kHz", "14 kHz"];
    internal static readonly string[] OutputProfileNames = ["Default", "Speakers", "Headphones", "Bluetooth"];

    internal static readonly IReadOnlyDictionary<string, double[]> Presets =
        new Dictionary<string, double[]>(StringComparer.OrdinalIgnoreCase)
        {
            ["Flat"] = [0.0, 0.0, 0.0, 0.0, 0.0],
            ["Bass Boost"] = [6.5, 4.0, 0.5, 0.0, 1.0],
            ["Afrobeats"] = [5.5, 3.5, 1.0, 2.5, 4.0],
            ["Cinema"] = [4.5, 1.5, 2.5, 3.0, 2.0],
            ["Vocal Clarity"] = [-2.0, 1.0, 4.5, 3.5, 1.0],
            ["Acoustic"] = [2.5, 1.5, 1.0, 2.5, 2.0],
            ["Electronic"] = [5.0, 2.5, -1.0, 3.0, 4.5],
            ["Rock"] = [4.5, 2.0, -1.5, 3.0, 4.0],
            ["Classical"] = [3.0, 1.5, 0.0, 2.0, 3.5],
            ["Late Night"] = [-3.0, 2.0, 3.0, 1.0, -2.5],
        };

    internal static string StorePath(string profileDir) => Path.Combine(profileDir, "audio-eq.json");

    internal static double ClampBandDb(double db) =>
        double.IsNaN(db) || double.IsInfinity(db) ? 0.0 : Math.Clamp(Math.Round(db, 1), -12.0, 12.0);

    internal static double ClampPreampDb(double db) =>
        double.IsNaN(db) || double.IsInfinity(db) ? 0.0 : Math.Clamp(Math.Round(db, 1), -6.0, 6.0);

    internal static double ClampLoudnessDb(double db) =>
        double.IsNaN(db) || double.IsInfinity(db) ? 0.0 : Math.Clamp(Math.Round(db, 1), 0.0, 10.0);

    internal static double ClampCrossfadeSec(double sec) =>
        double.IsNaN(sec) || double.IsInfinity(sec) ? 0.0 : Math.Clamp(Math.Round(sec, 1), 0.0, 8.0);

    /// <summary>Converts dB (-12..+12 / preamp) to WinRT EqualizerBand.Gain linear factor in [0.126, 7.94].</summary>
    internal static double DbToLinearGain(double db) =>
        Math.Clamp(Math.Pow(10.0, ClampBandDb(db) / 20.0), 0.126, 7.94);

    internal static AudioEqualizerProfile Normalize(AudioEqualizerProfile? raw)
    {
        var result = new AudioEqualizerProfile();
        if (raw is null) return result;

        result.Enabled = raw.Enabled;
        result.PresetName = string.IsNullOrWhiteSpace(raw.PresetName) ? "Custom" : raw.PresetName.Trim();
        result.PreampDb = ClampPreampDb(raw.PreampDb);
        result.LoudnessBoostDb = ClampLoudnessDb(raw.LoudnessBoostDb);
        result.OutputProfile = string.IsNullOrWhiteSpace(raw.OutputProfile) ? "Default" : raw.OutputProfile.Trim();
        result.CrossfadeSec = ClampCrossfadeSec(raw.CrossfadeSec);
        if (raw.DeviceProfiles is not null)
        {
            result.DeviceProfiles = new Dictionary<string, AudioEqualizerProfile>(StringComparer.OrdinalIgnoreCase);
            foreach (var (k, v) in raw.DeviceProfiles)
            {
                if (!string.IsNullOrWhiteSpace(k) && v is not null)
                {
                    result.DeviceProfiles[k.Trim()] = new AudioEqualizerProfile
                    {
                        Enabled = v.Enabled,
                        PresetName = string.IsNullOrWhiteSpace(v.PresetName) ? "Custom" : v.PresetName.Trim(),
                        PreampDb = ClampPreampDb(v.PreampDb),
                        BandGainsDb = [.. Enumerable.Range(0, 5).Select(i => v.BandGainsDb is not null && i < v.BandGainsDb.Length ? ClampBandDb(v.BandGainsDb[i]) : 0.0)],
                        LoudnessBoostDb = ClampLoudnessDb(v.LoudnessBoostDb),
                        OutputProfile = k.Trim(),
                        CrossfadeSec = ClampCrossfadeSec(v.CrossfadeSec),
                    };
                }
            }
        }
        var gains = new double[5];
        for (var i = 0; i < 5; i++)
        {
            gains[i] = raw.BandGainsDb is not null && i < raw.BandGainsDb.Length
                ? ClampBandDb(raw.BandGainsDb[i])
                : 0.0;
        }
        result.BandGainsDb = gains;
        return result;
    }

    internal static AudioEqualizerProfile Load(string profileDir)
    {
        if (string.IsNullOrWhiteSpace(profileDir)) return new AudioEqualizerProfile();
        var path = StorePath(profileDir);
        if (!File.Exists(path)) return new AudioEqualizerProfile();
        try
        {
            var parsed = JsonSerializer.Deserialize<AudioEqualizerProfile>(File.ReadAllText(path, Encoding.UTF8));
            return Normalize(parsed);
        }
        catch
        {
            return new AudioEqualizerProfile();
        }
    }

    internal static void Save(string profileDir, AudioEqualizerProfile profile)
    {
        if (string.IsNullOrWhiteSpace(profileDir))
            throw new ReaderException("Profile directory is required to save equalizer settings.");

        var normalized = Normalize(profile);
        var path = StorePath(profileDir);
        if (FileExclusionFilter.ShouldExclude(path))
            throw new ReaderException("Equalizer path excluded by privacy policy.");

        Directory.CreateDirectory(profileDir);
        var tmp = Path.Combine(profileDir, $".makaw-eq-{Guid.NewGuid():N}.tmp");
        try
        {
            var json = JsonSerializer.Serialize(normalized, new JsonSerializerOptions { WriteIndented = true });
            File.WriteAllText(tmp, json, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
            File.Move(tmp, path, overwrite: true);
        }
        finally
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
        }
    }
}
