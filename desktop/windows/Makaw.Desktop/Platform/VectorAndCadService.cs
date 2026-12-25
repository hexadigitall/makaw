using System.Globalization;
using System.IO.Compression;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Pure-.NET Vector &amp; CAD suite:
/// DXF writer &amp; atomic Save, Visio (.vsdx/.vsdm) OPC XML-to-SVG, HPGL Plotter (.plt) to SVG,
/// Windows GDI+ (.wmf/.emf) rasterizer, and Adobe Illustrator (.ai) PDF-compatibility detector.
/// </summary>
internal static class VectorAndCadService
{
    private const long MaxVisioEntryBytes = 12L * 1024 * 1024;

    // ==================== 1. DXF & SVG WRITER / SAVER ====================

    internal static string SerializeDxf(DxfDrawing drawing)
    {
        var sb = new StringBuilder();
        sb.AppendLine("0").AppendLine("SECTION");
        sb.AppendLine("2").AppendLine("ENTITIES");

        foreach (var entity in drawing.Entities)
        {
            var layer = string.IsNullOrWhiteSpace(entity.Layer) ? "0" : entity.Layer;
            switch (entity)
            {
                case DxfLine l:
                    sb.AppendLine("0").AppendLine("LINE");
                    sb.AppendLine("8").AppendLine(layer);
                    sb.AppendLine("10").AppendLine(l.X1.ToString("0.####", CultureInfo.InvariantCulture));
                    sb.AppendLine("20").AppendLine(l.Y1.ToString("0.####", CultureInfo.InvariantCulture));
                    sb.AppendLine("11").AppendLine(l.X2.ToString("0.####", CultureInfo.InvariantCulture));
                    sb.AppendLine("21").AppendLine(l.Y2.ToString("0.####", CultureInfo.InvariantCulture));
                    break;
                case DxfCircle c:
                    sb.AppendLine("0").AppendLine("CIRCLE");
                    sb.AppendLine("8").AppendLine(layer);
                    sb.AppendLine("10").AppendLine(c.Cx.ToString("0.####", CultureInfo.InvariantCulture));
                    sb.AppendLine("20").AppendLine(c.Cy.ToString("0.####", CultureInfo.InvariantCulture));
                    sb.AppendLine("40").AppendLine(c.Radius.ToString("0.####", CultureInfo.InvariantCulture));
                    break;
                case DxfArc a:
                    sb.AppendLine("0").AppendLine("ARC");
                    sb.AppendLine("8").AppendLine(layer);
                    sb.AppendLine("10").AppendLine(a.Cx.ToString("0.####", CultureInfo.InvariantCulture));
                    sb.AppendLine("20").AppendLine(a.Cy.ToString("0.####", CultureInfo.InvariantCulture));
                    sb.AppendLine("40").AppendLine(a.Radius.ToString("0.####", CultureInfo.InvariantCulture));
                    sb.AppendLine("50").AppendLine(a.StartDeg.ToString("0.####", CultureInfo.InvariantCulture));
                    sb.AppendLine("51").AppendLine(a.EndDeg.ToString("0.####", CultureInfo.InvariantCulture));
                    break;
                case DxfPolyline pl:
                    sb.AppendLine("0").AppendLine("LWPOLYLINE");
                    sb.AppendLine("8").AppendLine(layer);
                    sb.AppendLine("70").AppendLine(pl.Closed ? "1" : "0");
                    foreach (var (px, py) in pl.Points)
                    {
                        sb.AppendLine("10").AppendLine(px.ToString("0.####", CultureInfo.InvariantCulture));
                        sb.AppendLine("20").AppendLine(py.ToString("0.####", CultureInfo.InvariantCulture));
                    }
                    break;
                case DxfTextLabel t:
                    sb.AppendLine("0").AppendLine("TEXT");
                    sb.AppendLine("8").AppendLine(layer);
                    sb.AppendLine("10").AppendLine(t.X.ToString("0.####", CultureInfo.InvariantCulture));
                    sb.AppendLine("20").AppendLine(t.Y.ToString("0.####", CultureInfo.InvariantCulture));
                    sb.AppendLine("40").AppendLine(t.Height.ToString("0.####", CultureInfo.InvariantCulture));
                    sb.AppendLine("1").AppendLine(t.Text ?? "");
                    break;
            }
        }

        sb.AppendLine("0").AppendLine("ENDSEC");
        sb.AppendLine("0").AppendLine("EOF");
        return sb.ToString();
    }

    internal static DxfDrawing SaveDxf(string path, string rawDxfContent)
    {
        var full = Path.GetFullPath(path);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This file path is excluded by Makaw’s privacy rules.");

        var parsed = DxfDrawingParser.Parse(rawDxfContent ?? "");
        WriteTextAtomic(full, rawDxfContent ?? "");
        return parsed;
    }

    internal static void SaveSvg(string path, string rawSvgContent)
    {
        var full = Path.GetFullPath(path);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This file path is excluded by Makaw’s privacy rules.");

        var doc = LoadXmlSafe(rawSvgContent ?? "");
        if (doc.Root is null || !doc.Root.Name.LocalName.Equals("svg", StringComparison.OrdinalIgnoreCase))
            throw new ReaderException("Valid SVG requires a root <svg> element.");

        WriteTextAtomic(full, rawSvgContent ?? "");
    }

    // ==================== 2. VISIO OPC (.vsdx / .vsdm) TO SVG ====================

    internal static string ReadVisioAsSvg(Stream stream)
    {
        using var zip = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
        var pageEntry = zip.Entries
            .Where(e => e.FullName.Contains("visio/pages/page", StringComparison.OrdinalIgnoreCase) &&
                        e.FullName.EndsWith(".xml", StringComparison.OrdinalIgnoreCase) &&
                        !e.FullName.EndsWith("pages.xml", StringComparison.OrdinalIgnoreCase))
            .OrderBy(e => e.FullName, NaturalSortComparer.Instance)
            .FirstOrDefault()
            ?? throw new ReaderException("No readable Visio page XML was found inside this .vsdx/.vsdm diagram.");

        if (pageEntry.Length > MaxVisioEntryBytes)
            throw new ReaderException("Visio page XML exceeds 12 MB safety limit.");

        using var s = pageEntry.Open();
        using var sr = new StreamReader(s, Encoding.UTF8, detectEncodingFromByteOrderMarks: true);
        var doc = LoadXmlSafe(sr.ReadToEnd());

        const double dpi = 96.0;
        var pageW = 11.0 * dpi;
        var pageH = 8.5 * dpi;
        var shapes = doc.Descendants().Where(e => e.Name.LocalName == "Shape").ToArray();

        var rects = new List<(double X, double Y, double W, double H, string Label, bool IsLine, double Bx, double By, double Ex, double Ey)>();
        double maxX = pageW, maxY = pageH;

        foreach (var sh in shapes)
        {
            double CellVal(string name, double fallback)
            {
                var cell = sh.Elements().FirstOrDefault(e => e.Name.LocalName == "Cell" && e.Attribute("N")?.Value == name);
                return double.TryParse(cell?.Attribute("V")?.Value, NumberStyles.Float, CultureInfo.InvariantCulture, out var v) ? v : fallback;
            }

            var pinX = CellVal("PinX", double.NaN);
            var pinY = CellVal("PinY", double.NaN);
            var width = Math.Abs(CellVal("Width", 1.5));
            var height = Math.Abs(CellVal("Height", 0.75));
            var beginX = CellVal("BeginX", double.NaN);
            var beginY = CellVal("BeginY", double.NaN);
            var endX = CellVal("EndX", double.NaN);
            var endY = CellVal("EndY", double.NaN);
            var text = Regex.Replace(sh.Elements().FirstOrDefault(e => e.Name.LocalName == "Text")?.Value ?? "", @"\s+", " ").Trim();

            if (!double.IsNaN(beginX) && !double.IsNaN(beginY) && !double.IsNaN(endX) && !double.IsNaN(endY))
            {
                var bx = beginX * dpi;
                var by = pageH - beginY * dpi;
                var ex = endX * dpi;
                var ey = pageH - endY * dpi;
                maxX = Math.Max(maxX, Math.Max(bx, ex) + 40);
                maxY = Math.Max(maxY, Math.Max(by, ey) + 40);
                rects.Add((0, 0, 0, 0, text, true, bx, by, ex, ey));
                continue;
            }

            if (double.IsNaN(pinX) || double.IsNaN(pinY)) continue;
            var wPx = Math.Max(width * dpi, 18);
            var hPx = Math.Max(height * dpi, 14);
            var left = pinX * dpi - wPx / 2.0;
            var top = pageH - (pinY * dpi + hPx / 2.0);
            maxX = Math.Max(maxX, left + wPx + 40);
            maxY = Math.Max(maxY, top + hPx + 40);
            rects.Add((left, top, wPx, hPx, text, false, 0, 0, 0, 0));
        }

        var sb = new StringBuilder();
        sb.AppendLine(CultureInfo.InvariantCulture,
            $"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {maxX:0.##} {maxY:0.##}\">");
        sb.AppendLine(CultureInfo.InvariantCulture,
            $"  <rect x=\"0\" y=\"0\" width=\"{maxX:0.##}\" height=\"{maxY:0.##}\" fill=\"#0F172A\" />");

        foreach (var item in rects)
        {
            if (item.IsLine)
            {
                sb.AppendLine(CultureInfo.InvariantCulture,
                    $"  <line x1=\"{item.Bx:0.##}\" y1=\"{item.By:0.##}\" x2=\"{item.Ex:0.##}\" y2=\"{item.Ey:0.##}\" stroke=\"#38BDF8\" stroke-width=\"2.2\" />");
                if (!string.IsNullOrEmpty(item.Label))
                {
                    var mx = (item.Bx + item.Ex) / 2.0;
                    var my = (item.By + item.Ey) / 2.0 - 6;
                    sb.AppendLine(CultureInfo.InvariantCulture,
                        $"  <text x=\"{mx:0.##}\" y=\"{my:0.##}\" font-size=\"12\" font-family=\"Segoe UI, sans-serif\" fill=\"#E2E8F0\" text-anchor=\"middle\">{WebUtility.HtmlEncode(item.Label)}</text>");
                }
            }
            else
            {
                sb.AppendLine(CultureInfo.InvariantCulture,
                    $"  <rect x=\"{item.X:0.##}\" y=\"{item.Y:0.##}\" width=\"{item.W:0.##}\" height=\"{item.H:0.##}\" rx=\"6\" fill=\"#1E293B\" stroke=\"#60A5FA\" stroke-width=\"1.8\" />");
                if (!string.IsNullOrEmpty(item.Label))
                {
                    var cx = item.X + item.W / 2.0;
                    var cy = item.Y + item.H / 2.0 + 4;
                    sb.AppendLine(CultureInfo.InvariantCulture,
                        $"  <text x=\"{cx:0.##}\" y=\"{cy:0.##}\" font-size=\"13\" font-family=\"Segoe UI, sans-serif\" fill=\"#F8FAFC\" text-anchor=\"middle\">{WebUtility.HtmlEncode(item.Label)}</text>");
                }
            }
        }

        sb.AppendLine("</svg>");
        return sb.ToString();
    }

    // ==================== 3. HPGL PLOTTER (.plt) TO SVG ====================

    internal static string ReadHpglAsSvg(string content)
    {
        var polylines = new List<(string Color, List<(double X, double Y)> Points)>();
        var circles = new List<(string Color, double X, double Y, double R)>();
        var labels = new List<(string Color, double X, double Y, string Text)>();
        string[] penPalette = ["#38BDF8", "#34D399", "#FBBF24", "#F472B6", "#A78BFA", "#F87171"];
        var penColor = penPalette[0];

        double curX = 0, curY = 0;
        var penDown = false;
        List<(double X, double Y)>? activeStroke = null;
        double minX = double.PositiveInfinity, minY = double.PositiveInfinity;
        double maxX = double.NegativeInfinity, maxY = double.NegativeInfinity;

        void Track(double x, double y)
        {
            if (x < minX) minX = x;
            if (y < minY) minY = y;
            if (x > maxX) maxX = x;
            if (y > maxY) maxY = y;
        }

        foreach (var rawCmd in (content ?? "").Split(';'))
        {
            var cmd = rawCmd.Trim();
            if (cmd.Length < 2) continue;
            var op = cmd[..2].ToUpperInvariant();
            var arg = cmd[2..].Trim();

            switch (op)
            {
                case "IN":
                    penDown = false;
                    activeStroke = null;
                    break;
                case "SP":
                    if (int.TryParse(arg, NumberStyles.Integer, CultureInfo.InvariantCulture, out var penNum) && penNum >= 1)
                        penColor = penPalette[(penNum - 1) % penPalette.Length];
                    break;
                case "CI":
                    if (double.TryParse(arg.Split(',')[0], NumberStyles.Float, CultureInfo.InvariantCulture, out var r) && r > 0)
                    {
                        circles.Add((penColor, curX, curY, r));
                        Track(curX - r, curY - r);
                        Track(curX + r, curY + r);
                    }
                    break;
                case "LB":
                {
                    var text = arg.TrimEnd('\x03', '\r', '\n').Trim();
                    if (text.Length > 0)
                    {
                        labels.Add((penColor, curX, curY, text));
                        Track(curX, curY);
                    }
                    break;
                }
                case "PU" or "PD" or "PA" or "PR":
                {
                    if (op == "PU")
                    {
                        penDown = false;
                        activeStroke = null;
                    }
                    else if (op == "PD")
                    {
                        penDown = true;
                        activeStroke ??= new List<(double X, double Y)> { (curX, curY) };
                        Track(curX, curY);
                    }

                    var isRelative = op == "PR";
                    var nums = ParseCoordList(arg);
                    for (var i = 0; i + 1 < nums.Count; i += 2)
                    {
                        curX = isRelative ? curX + nums[i] : nums[i];
                        curY = isRelative ? curY + nums[i + 1] : nums[i + 1];
                        Track(curX, curY);
                        if (penDown)
                        {
                            if (activeStroke is null)
                            {
                                activeStroke = new List<(double X, double Y)> { (curX, curY) };
                                polylines.Add((penColor, activeStroke));
                            }
                            else
                            {
                                if (activeStroke.Count == 1 && !polylines.Any(p => ReferenceEquals(p.Points, activeStroke)))
                                    polylines.Add((penColor, activeStroke));
                                activeStroke.Add((curX, curY));
                            }
                        }
                    }
                    break;
                }
            }
        }

        if (double.IsInfinity(minX))
        {
            minX = 0; minY = 0; maxX = 800; maxY = 600;
        }

        var spanX = Math.Max(maxX - minX, 1);
        var spanY = Math.Max(maxY - minY, 1);
        const double width = 800, height = 600, pad = 40;
        var scale = Math.Min((width - pad * 2) / spanX, (height - pad * 2) / spanY);
        double MapX(double x) => pad + (x - minX) * scale;
        double MapY(double y) => height - pad - (y - minY) * scale;

        var sb = new StringBuilder();
        sb.AppendLine("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 800 600\">");
        sb.AppendLine("  <rect x=\"0\" y=\"0\" width=\"800\" height=\"600\" fill=\"#0F172A\" />");

        foreach (var (color, pts) in polylines)
        {
            if (pts.Count < 2) continue;
            var ptStr = string.Join(' ', pts.Select(p => $"{MapX(p.X):0.##},{MapY(p.Y):0.##}"));
            sb.AppendLine($"  <polyline points=\"{ptStr}\" fill=\"none\" stroke=\"{color}\" stroke-width=\"2\" stroke-linejoin=\"round\" />");
        }
        foreach (var (color, cx, cy, r) in circles)
        {
            sb.AppendLine(CultureInfo.InvariantCulture,
                $"  <circle cx=\"{MapX(cx):0.##}\" cy=\"{MapY(cy):0.##}\" r=\"{Math.Max(r * scale, 1.5):0.##}\" fill=\"none\" stroke=\"{color}\" stroke-width=\"2\" />");
        }
        foreach (var (color, lx, ly, text) in labels)
        {
            sb.AppendLine(CultureInfo.InvariantCulture,
                $"  <text x=\"{MapX(lx):0.##}\" y=\"{MapY(ly):0.##}\" font-size=\"13\" font-family=\"Cascadia Code, monospace\" fill=\"{color}\">{WebUtility.HtmlEncode(text)}</text>");
        }

        sb.AppendLine("</svg>");
        return sb.ToString();
    }

    private static List<double> ParseCoordList(string arg)
    {
        var list = new List<double>();
        if (string.IsNullOrWhiteSpace(arg)) return list;
        foreach (var token in arg.Split([',', ' '], StringSplitOptions.RemoveEmptyEntries))
        {
            if (double.TryParse(token, NumberStyles.Float, CultureInfo.InvariantCulture, out var v))
                list.Add(v);
        }
        return list;
    }

    // ==================== 4. WINDOWS METAFILE (.wmf / .emf) GDI+ RASTERIZER ====================

    private static ulong _gdiplusToken;
    private static readonly object _gdiplusLock = new();
    private static readonly Guid PngEncoderClsid = new("557CF406-1A04-11D3-9A73-0000F81EF32E");

    private static bool EnsureGdiPlusStarted()
    {
        lock (_gdiplusLock)
        {
            if (_gdiplusToken != 0) return true;
            var input = new GdiplusStartupInput { GdiplusVersion = 1 };
            return GdiplusStartup(out _gdiplusToken, ref input, IntPtr.Zero) == 0 && _gdiplusToken != 0;
        }
    }

    internal static byte[]? TryRenderMetafileToPng(string path, out string summary)
    {
        var full = Path.GetFullPath(path);
        var ext = Path.GetExtension(full).ToUpperInvariant().TrimStart('.');
        summary = $"Windows Metafile ({ext})";

        if (FileExclusionFilter.ShouldExclude(full) || !File.Exists(full))
            return null;

        if (!EnsureGdiPlusStarted())
            return null;

        IntPtr metafile = IntPtr.Zero;
        IntPtr bitmap = IntPtr.Zero;
        IntPtr graphics = IntPtr.Zero;
        IntPtr stream = IntPtr.Zero;
        try
        {
            if (GdipCreateMetafileFromFile(full, out metafile) != 0 || metafile == IntPtr.Zero)
                return null;

            _ = GdipGetImageDimension(metafile, out var rawW, out var rawH);
            if (rawW <= 1 || rawH <= 1) { rawW = 800; rawH = 600; }

            var scale = Math.Min(1.0, 1200.0 / Math.Max(rawW, rawH));
            var outW = Math.Clamp((int)Math.Round(rawW * scale), 64, 1200);
            var outH = Math.Clamp((int)Math.Round(rawH * scale), 64, 1200);
            summary = $"Windows Metafile ({ext}) · {outW}×{outH} px";

            // PixelFormat32bppARGB = 0x26200A
            if (GdipCreateBitmapFromScan0(outW, outH, 0, 0x26200A, IntPtr.Zero, out bitmap) != 0 || bitmap == IntPtr.Zero)
                return null;
            if (GdipGetImageGraphicsContext(bitmap, out graphics) != 0 || graphics == IntPtr.Zero)
                return null;

            _ = GdipGraphicsClear(graphics, unchecked((int)0xFFFFFFFF));
            if (GdipDrawImageRectI(graphics, metafile, 0, 0, outW, outH) != 0)
                return null;

            if (CreateStreamOnHGlobal(IntPtr.Zero, true, out stream) != 0 || stream == IntPtr.Zero)
                return null;

            var clsid = PngEncoderClsid;
            if (GdipSaveImageToStream(bitmap, stream, ref clsid, IntPtr.Zero) != 0)
                return null;

            if (GetHGlobalFromStream(stream, out var hGlobal) != 0 || hGlobal == IntPtr.Zero)
                return null;

            var size = checked((int)GlobalSize(hGlobal));
            if (size <= 0 || size > 16 * 1024 * 1024) return null;
            var ptr = GlobalLock(hGlobal);
            if (ptr == IntPtr.Zero) return null;
            try
            {
                var bytes = new byte[size];
                Marshal.Copy(ptr, bytes, 0, size);
                return bytes;
            }
            finally
            {
                GlobalUnlock(hGlobal);
            }
        }
        finally
        {
            if (stream != IntPtr.Zero) Marshal.Release(stream);
            if (graphics != IntPtr.Zero) GdipDeleteGraphics(graphics);
            if (bitmap != IntPtr.Zero) GdipDisposeImage(bitmap);
            if (metafile != IntPtr.Zero) GdipDisposeImage(metafile);
        }
    }

    // ==================== 5. ADOBE ILLUSTRATOR (.ai) ROUTING ====================

    internal static bool IsPdfCompatibleAi(string path)
    {
        try
        {
            var full = Path.GetFullPath(path);
            if (FileExclusionFilter.ShouldExclude(full) || !File.Exists(full)) return false;
            Span<byte> header = stackalloc byte[64];
            using var fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            var n = fs.Read(header);
            return FolioFormatRegistry.LooksLikePdf(header[..n]);
        }
        catch
        {
            return false;
        }
    }

    internal static string ReadLegacyPostScriptSummary(string content)
    {
        var sb = new StringBuilder();
        foreach (var line in (content ?? "").Split('\n').Take(40))
        {
            var trimmed = line.Trim();
            if (trimmed.StartsWith("%%", StringComparison.Ordinal))
                sb.AppendLine(trimmed[2..]);
        }
        return sb.Length > 0 ? sb.ToString().Trim() : "PostScript / Adobe Illustrator vector source";
    }

    private static XDocument LoadXmlSafe(string xml)
    {
        using var sr = new StringReader(xml);
        using var reader = XmlReader.Create(sr, new XmlReaderSettings
        {
            DtdProcessing = DtdProcessing.Prohibit,
            XmlResolver = null,
            MaxCharactersFromEntities = 1024,
        });
        return XDocument.Load(reader, LoadOptions.None);
    }

    private static void WriteTextAtomic(string fullPath, string content)
    {
        var dir = Path.GetDirectoryName(fullPath) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".tmp-{Path.GetFileName(fullPath)}-{Guid.NewGuid():N}");
        File.WriteAllText(tmp, content, new UTF8Encoding(false));
        File.Move(tmp, fullPath, overwrite: true);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct GdiplusStartupInput
    {
        public uint GdiplusVersion;
        public IntPtr DebugEventCallback;
        [MarshalAs(UnmanagedType.Bool)] public bool SuppressBackgroundThread;
        [MarshalAs(UnmanagedType.Bool)] public bool SuppressExternalCodecs;
    }

    [DllImport("gdiplus.dll")]
    private static extern int GdiplusStartup(out ulong token, ref GdiplusStartupInput input, IntPtr output);

    [DllImport("gdiplus.dll", CharSet = CharSet.Unicode)]
    private static extern int GdipCreateMetafileFromFile(string filename, out IntPtr metafile);

    [DllImport("gdiplus.dll")]
    private static extern int GdipGetImageDimension(IntPtr image, out float width, out float height);

    [DllImport("gdiplus.dll")]
    private static extern int GdipCreateBitmapFromScan0(int width, int height, int stride, int format, IntPtr scan0, out IntPtr bitmap);

    [DllImport("gdiplus.dll")]
    private static extern int GdipGetImageGraphicsContext(IntPtr image, out IntPtr graphics);

    [DllImport("gdiplus.dll")]
    private static extern int GdipGraphicsClear(IntPtr graphics, int argb);

    [DllImport("gdiplus.dll")]
    private static extern int GdipDrawImageRectI(IntPtr graphics, IntPtr image, int x, int y, int width, int height);

    [DllImport("gdiplus.dll")]
    private static extern int GdipSaveImageToStream(IntPtr image, IntPtr stream, ref Guid clsidEncoder, IntPtr encoderParams);

    [DllImport("gdiplus.dll")]
    private static extern int GdipDeleteGraphics(IntPtr graphics);

    [DllImport("gdiplus.dll")]
    private static extern int GdipDisposeImage(IntPtr image);

    [DllImport("ole32.dll")]
    private static extern int CreateStreamOnHGlobal(IntPtr hGlobal, [MarshalAs(UnmanagedType.Bool)] bool fDeleteOnRelease, out IntPtr ppstm);

    [DllImport("ole32.dll")]
    private static extern int GetHGlobalFromStream(IntPtr pstm, out IntPtr phglobal);

    [DllImport("kernel32.dll")]
    private static extern UIntPtr GlobalSize(IntPtr hMem);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GlobalLock(IntPtr hMem);

    [DllImport("kernel32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GlobalUnlock(IntPtr hMem);
}
