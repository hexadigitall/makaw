using System.Buffers.Binary;
using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace Makaw.Desktop.Domain;

internal enum DocPaperSize { Letter, A4, Legal }

internal enum DocOrientation { Portrait, Landscape }

internal enum DocScholarlyPreset { Standard, Apa7th, Mla9, Chicago, Ieee, UniversityCover }

internal sealed record DocPageLayout
{
    public DocPaperSize PaperSize { get; init; } = DocPaperSize.Letter;
    public DocOrientation Orientation { get; init; } = DocOrientation.Portrait;
    public double MarginTopIn { get; init; } = 1.0;
    public double MarginBottomIn { get; init; } = 1.0;
    public double MarginLeftIn { get; init; } = 1.0;
    public double MarginRightIn { get; init; } = 1.0;
    public int Columns { get; init; } = 1;
    public string DefaultFontFamily { get; init; } = "Calibri";
    public double DefaultFontSizePt { get; init; } = 11.0;
    public double LineSpacing { get; init; } = 1.15;
    public double SpaceBeforePt { get; init; } = 0.0;
    public double SpaceAfterPt { get; init; } = 8.0;
    public double FirstLineIndentIn { get; init; } = 0.0;
    public string DefaultAlignment { get; init; } = "left";
    public string HeaderText { get; init; } = "";
    public string FooterText { get; init; } = "";
    public bool ShowPageNumbers { get; init; } = false;
    public bool DifferentFirstPage { get; init; } = false;
    public DocScholarlyPreset Preset { get; init; } = DocScholarlyPreset.Standard;

    internal static DocPageLayout ForPreset(DocScholarlyPreset preset) => preset switch
    {
        DocScholarlyPreset.Apa7th => new DocPageLayout
        {
            Preset = DocScholarlyPreset.Apa7th,
            PaperSize = DocPaperSize.Letter,
            Orientation = DocOrientation.Portrait,
            MarginTopIn = 1.0,
            MarginBottomIn = 1.0,
            MarginLeftIn = 1.0,
            MarginRightIn = 1.0,
            Columns = 1,
            DefaultFontFamily = "Times New Roman",
            DefaultFontSizePt = 12.0,
            LineSpacing = 2.0,
            SpaceBeforePt = 0.0,
            SpaceAfterPt = 0.0,
            FirstLineIndentIn = 0.5,
            DefaultAlignment = "left",
            HeaderText = "",
            FooterText = "",
            ShowPageNumbers = true,
            DifferentFirstPage = false,
        },
        DocScholarlyPreset.UniversityCover => new DocPageLayout
        {
            Preset = DocScholarlyPreset.UniversityCover,
            PaperSize = DocPaperSize.Letter,
            Orientation = DocOrientation.Portrait,
            MarginTopIn = 1.0,
            MarginBottomIn = 1.0,
            MarginLeftIn = 1.0,
            MarginRightIn = 1.0,
            Columns = 1,
            DefaultFontFamily = "Times New Roman",
            DefaultFontSizePt = 12.0,
            LineSpacing = 1.5,
            SpaceBeforePt = 0.0,
            SpaceAfterPt = 6.0,
            FirstLineIndentIn = 0.0,
            DefaultAlignment = "left",
            HeaderText = "",
            FooterText = "",
            ShowPageNumbers = true,
            DifferentFirstPage = true,
        },
        DocScholarlyPreset.Mla9 => new DocPageLayout
        {
            Preset = DocScholarlyPreset.Mla9,
            PaperSize = DocPaperSize.Letter,
            Orientation = DocOrientation.Portrait,
            MarginTopIn = 1.0,
            MarginBottomIn = 1.0,
            MarginLeftIn = 1.0,
            MarginRightIn = 1.0,
            Columns = 1,
            DefaultFontFamily = "Times New Roman",
            DefaultFontSizePt = 12.0,
            LineSpacing = 2.0,
            SpaceBeforePt = 0.0,
            SpaceAfterPt = 0.0,
            FirstLineIndentIn = 0.5,
            DefaultAlignment = "left",
            HeaderText = "LastName",
            FooterText = "",
            ShowPageNumbers = true,
            DifferentFirstPage = false,
        },
        DocScholarlyPreset.Chicago => new DocPageLayout
        {
            Preset = DocScholarlyPreset.Chicago,
            PaperSize = DocPaperSize.Letter,
            Orientation = DocOrientation.Portrait,
            MarginTopIn = 1.0,
            MarginBottomIn = 1.0,
            MarginLeftIn = 1.0,
            MarginRightIn = 1.0,
            Columns = 1,
            DefaultFontFamily = "Times New Roman",
            DefaultFontSizePt = 12.0,
            LineSpacing = 2.0,
            SpaceBeforePt = 0.0,
            SpaceAfterPt = 0.0,
            FirstLineIndentIn = 0.5,
            DefaultAlignment = "left",
            HeaderText = "",
            FooterText = "",
            ShowPageNumbers = true,
            DifferentFirstPage = true,
        },
        DocScholarlyPreset.Ieee => new DocPageLayout
        {
            Preset = DocScholarlyPreset.Ieee,
            PaperSize = DocPaperSize.Letter,
            Orientation = DocOrientation.Portrait,
            MarginTopIn = 0.75,
            MarginBottomIn = 1.0,
            MarginLeftIn = 0.75,
            MarginRightIn = 0.75,
            Columns = 2,
            DefaultFontFamily = "Times New Roman",
            DefaultFontSizePt = 10.0,
            LineSpacing = 1.0,
            SpaceBeforePt = 0.0,
            SpaceAfterPt = 4.0,
            FirstLineIndentIn = 0.14,
            DefaultAlignment = "justify",
            HeaderText = "",
            FooterText = "",
            ShowPageNumbers = false,
            DifferentFirstPage = true,
        },
        _ => new DocPageLayout(),
    };

    internal (double WidthIn, double HeightIn) DimensionsInches()
    {
        var (w, h) = PaperSize switch
        {
            DocPaperSize.A4 => (8.27, 11.69),
            DocPaperSize.Legal => (8.5, 14.0),
            _ => (8.5, 11.0),
        };
        return Orientation == DocOrientation.Landscape ? (h, w) : (w, h);
    }

    internal int PageWidthTwips() => (int)Math.Round(DimensionsInches().WidthIn * 1440.0);
    internal int PageHeightTwips() => (int)Math.Round(DimensionsInches().HeightIn * 1440.0);

    internal double PrintableWidthInches()
    {
        var (w, _) = DimensionsInches();
        return Math.Max(2.0, w - Math.Clamp(MarginLeftIn, 0.25, 3.0) - Math.Clamp(MarginRightIn, 0.25, 3.0));
    }

    internal string ToCssPageRule()
    {
        var (w, h) = DimensionsInches();
        return string.Create(CultureInfo.InvariantCulture,
            $"@page {{ size: {w:0.##}in {h:0.##}in; margin: {Math.Clamp(MarginTopIn, 0.25, 3.0):0.##}in {Math.Clamp(MarginRightIn, 0.25, 3.0):0.##}in {Math.Clamp(MarginBottomIn, 0.25, 3.0):0.##}in {Math.Clamp(MarginLeftIn, 0.25, 3.0):0.##}in; }}");
    }

    internal string ToHelpSummary() => string.Create(CultureInfo.InvariantCulture,
        $"preset={Preset};paper={PaperSize};orient={Orientation};margins={MarginTopIn:0.##}/{MarginRightIn:0.##}/{MarginBottomIn:0.##}/{MarginLeftIn:0.##};spacing={LineSpacing:0.##};cols={Columns}");
}

internal static partial class FolioRichCodec
{
    private const string LayoutPrefix = "<!-- makaw-layout: ";
    private const string LayoutSuffix = " -->";

    private static readonly JsonSerializerOptions JsonOpts = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        Converters = { new JsonStringEnumConverter() },
    };

    [GeneratedRegex(@"<!--\s*makaw-layout:\s*(\{.*?\})\s*-->\s*", RegexOptions.Singleline | RegexOptions.Compiled)]
    private static partial Regex LayoutCommentRegex();

    internal static (DocPageLayout? Layout, string Body) ExtractLayoutAndBody(string? rawMarkup)
    {
        var raw = (rawMarkup ?? "").Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');
        var m = LayoutCommentRegex().Match(raw);
        if (!m.Success) return (null, raw);

        DocPageLayout? parsed = null;
        try { parsed = JsonSerializer.Deserialize<DocPageLayout>(m.Groups[1].Value, JsonOpts); }
        catch { }
        var body = string.Concat(raw.AsSpan(0, m.Index), raw.AsSpan(m.Index + m.Length)).TrimStart('\n');
        return (parsed, body);
    }

    internal static string InjectLayoutHeader(DocPageLayout layout, string? body)
    {
        var (_, cleanBody) = ExtractLayoutAndBody(body);
        var json = JsonSerializer.Serialize(layout, JsonOpts);
        return $"{LayoutPrefix}{json}{LayoutSuffix}\n\n{cleanBody}";
    }

    internal static string SerializeLayoutJson(DocPageLayout layout) => JsonSerializer.Serialize(layout, JsonOpts);

    internal static DocPageLayout? DeserializeLayoutJson(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        try { return JsonSerializer.Deserialize<DocPageLayout>(json, JsonOpts); }
        catch { return null; }
    }

    internal static (string Caption, int WidthPercent, string Align) ParseImageMeta(string rawAlt)
    {
        var caption = rawAlt ?? "";
        var widthPct = 85;
        var align = "center";
        var pipeIdx = caption.IndexOf('|');
        if (pipeIdx >= 0)
        {
            var metaPart = caption[(pipeIdx + 1)..];
            caption = caption[..pipeIdx].Trim();
            foreach (var tok in metaPart.Split('|', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            {
                if (tok.StartsWith("width=", StringComparison.OrdinalIgnoreCase) &&
                    int.TryParse(tok[6..].TrimEnd('%'), out var w))
                {
                    widthPct = Math.Clamp(w, 10, 100);
                }
                else if (tok.StartsWith("align=", StringComparison.OrdinalIgnoreCase))
                {
                    var a = tok[6..].Trim().ToLowerInvariant();
                    if (a is "left" or "center" or "right") align = a;
                }
            }
        }
        return (caption.Trim(), widthPct, align);
    }

    internal static string FormatImageMeta(string caption, int widthPercent, string align) =>
        $"{(caption ?? "Figure").Replace('|', ' ').Trim()}|width={Math.Clamp(widthPercent, 10, 100)}%|align={(align is "left" or "right" ? align : "center")}";

    internal static bool TryReadImageDimensions(byte[] bytes, out int widthPx, out int heightPx, out string ext, out string mimeType)
    {
        widthPx = 640;
        heightPx = 360;
        ext = "png";
        mimeType = "image/png";
        if (bytes is null || bytes.Length < 12) return false;

        // PNG signature: 89 50 4E 47 0D 0A 1A 0A, IHDR width/height at 16..23 BE
        if (bytes.Length >= 24 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47)
        {
            ext = "png";
            mimeType = "image/png";
            var w = BinaryPrimitives.ReadInt32BigEndian(bytes.AsSpan(16, 4));
            var h = BinaryPrimitives.ReadInt32BigEndian(bytes.AsSpan(20, 4));
            if (w > 0 && h > 0) { widthPx = w; heightPx = h; }
            return true;
        }

        // GIF87a / GIF89a: width/height at 6..9 LE
        if (bytes[0] == 'G' && bytes[1] == 'I' && bytes[2] == 'F')
        {
            ext = "gif";
            mimeType = "image/gif";
            var w = BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(6, 2));
            var h = BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(8, 2));
            if (w > 0 && h > 0) { widthPx = w; heightPx = h; }
            return true;
        }

        // JPEG: FF D8 ... SOF0..SOF3 (FF C0..FF C3)
        if (bytes[0] == 0xFF && bytes[1] == 0xD8)
        {
            ext = "jpg";
            mimeType = "image/jpeg";
            var i = 2;
            while (i + 9 < bytes.Length)
            {
                if (bytes[i] != 0xFF) { i++; continue; }
                while (i < bytes.Length && bytes[i] == 0xFF) i++;
                if (i >= bytes.Length) break;
                var marker = bytes[i++];
                if (marker is 0xD8 or 0xD9 or 0x01 || (marker is >= 0xD0 and <= 0xD7)) continue;
                if (i + 2 > bytes.Length) break;
                var segLen = BinaryPrimitives.ReadUInt16BigEndian(bytes.AsSpan(i, 2));
                if (segLen < 2 || i + segLen > bytes.Length) break;
                if (marker is >= 0xC0 and <= 0xC3 && i + 7 < bytes.Length)
                {
                    var h = BinaryPrimitives.ReadUInt16BigEndian(bytes.AsSpan(i + 3, 2));
                    var w = BinaryPrimitives.ReadUInt16BigEndian(bytes.AsSpan(i + 5, 2));
                    if (w > 0 && h > 0) { widthPx = w; heightPx = h; }
                    return true;
                }
                i += segLen;
            }
            return true;
        }

        // WebP: RIFF....WEBP
        if (bytes.Length >= 30 && bytes[0] == 'R' && bytes[1] == 'I' && bytes[2] == 'F' && bytes[3] == 'F' &&
            bytes[8] == 'W' && bytes[9] == 'E' && bytes[10] == 'B' && bytes[11] == 'P')
        {
            ext = "webp";
            mimeType = "image/webp";
            if (bytes[12] == 'V' && bytes[13] == 'P' && bytes[14] == '8' && bytes[15] == ' ' && bytes.Length >= 30)
            {
                var w = BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(26, 2)) & 0x3FFF;
                var h = BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(28, 2)) & 0x3FFF;
                if (w > 0 && h > 0) { widthPx = w; heightPx = h; }
            }
            else if (bytes[12] == 'V' && bytes[13] == 'P' && bytes[14] == '8' && bytes[15] == 'L' && bytes.Length >= 25)
            {
                var b = BinaryPrimitives.ReadUInt32LittleEndian(bytes.AsSpan(21, 4));
                var w = (int)((b & 0x3FFF) + 1);
                var h = (int)(((b >> 14) & 0x3FFF) + 1);
                if (w > 0 && h > 0) { widthPx = w; heightPx = h; }
            }
            return true;
        }

        // BMP fallback
        if (bytes.Length >= 26 && bytes[0] == 'B' && bytes[1] == 'M')
        {
            ext = "bmp";
            mimeType = "image/bmp";
            var w = Math.Abs(BinaryPrimitives.ReadInt32LittleEndian(bytes.AsSpan(18, 4)));
            var h = Math.Abs(BinaryPrimitives.ReadInt32LittleEndian(bytes.AsSpan(22, 4)));
            if (w > 0 && h > 0) { widthPx = w; heightPx = h; }
            return true;
        }

        return false;
    }
}
