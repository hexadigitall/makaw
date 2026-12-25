using System.Text;

namespace Makaw.Desktop.Domain;

internal enum StudioFailure { Unsupported, InvalidText, TooLarge, UnsafeLocation, Changed }

internal enum StudioTextEncoding { Utf8, Utf8Bom, Utf16Le, Utf16Be, Windows1252 }

internal sealed class StudioException(StudioFailure reason) : Exception(reason.ToString())
{
    internal StudioFailure Reason { get; } = reason;
}

internal sealed record StudioText(string Value, bool HasBom, bool UsesCrLf, StudioTextEncoding Encoding = StudioTextEncoding.Utf8)
{
    internal const int ByteLimit = 16 * 1024 * 1024;
    internal const int LargeFileThreshold = 2 * 1024 * 1024;
    private static readonly UTF8Encoding Utf8Strict = new(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true);
    private static readonly UnicodeEncoding Utf16LeEncoding = new(bigEndian: false, byteOrderMark: false, throwOnInvalidBytes: true);
    private static readonly UnicodeEncoding Utf16BeEncoding = new(bigEndian: true, byteOrderMark: false, throwOnInvalidBytes: true);
    private static readonly byte[] Utf8Bom = [0xEF, 0xBB, 0xBF];
    private static readonly byte[] Utf16LeBom = [0xFF, 0xFE];
    private static readonly byte[] Utf16BeBom = [0xFE, 0xFF];

    // Official Windows-1252 0x80..0x9F mapping so legacy text files round-trip without external codepage packages.
    private static readonly char[] Cp1252High =
    [
        '\u20AC', '\u0081', '\u201A', '\u0192', '\u201E', '\u2026', '\u2020', '\u2021',
        '\u02C6', '\u2030', '\u0160', '\u2039', '\u0152', '\u008D', '\u017D', '\u008F',
        '\u0090', '\u2018', '\u2019', '\u201C', '\u201D', '\u2022', '\u2013', '\u2014',
        '\u02DC', '\u2122', '\u0161', '\u203A', '\u0153', '\u009D', '\u017E', '\u0178',
    ];

    private static readonly HashSet<string> SupportedFileNames = new(StringComparer.OrdinalIgnoreCase)
    {
        "Dockerfile", "Makefile", "CMakeLists.txt", ".gitignore", ".gitattributes", ".editorconfig", "Cargo.lock",
    };

    private static readonly HashSet<string> Extensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".txt", ".md", ".markdown", ".mdx", ".rst", ".csv", ".tsv", ".log",
        ".json", ".jsonc", ".xml", ".xaml", ".csproj", ".sln", ".props", ".targets", ".config", ".manifest", ".appxmanifest", ".svg",
        ".yaml", ".yml", ".toml", ".ini", ".editorconfig",
        ".cs", ".csx", ".fs", ".fsx", ".fsi", ".vb", ".razor", ".cshtml", ".qs",
        ".dart", ".py", ".pyw", ".pyi", ".js", ".mjs", ".cjs", ".jsx", ".ts", ".tsx", ".tsp",
        ".css", ".scss", ".less", ".html", ".htm", ".razor", ".pug", ".hbs", ".handlebars", ".liquid", ".twig", ".ftl", ".astro", ".svelte", ".vue",
        ".ps1", ".psm1", ".psd1", ".sh", ".bash", ".zsh", ".bat", ".cmd", ".azcli",
        ".sql", ".mysql", ".pgsql", ".redis", ".sparql", ".graphql", ".gql", ".proto", ".prisma",
        ".c", ".h", ".cpp", ".cc", ".cxx", ".hpp", ".hxx", ".m", ".mm", ".swift", ".go", ".rs", ".zig",
        ".java", ".kt", ".kts", ".scala", ".groovy", ".gradle", ".clj", ".cljs", ".edn",
        ".php", ".rb", ".lua", ".pl", ".pm", ".r", ".jl", ".ex", ".exs", ".hs", ".ml", ".mli", ".mligo",
        ".abap", ".cls", ".trigger", ".bicep", ".hcl", ".tf", ".tfvars", ".cmake", ".nix", ".sol", ".wgsl", ".sv", ".v", ".tcl",
        ".pas", ".pp", ".asm", ".s", ".tex", ".bib",
    };

    internal bool IsLargeFile => Value.Length >= LargeFileThreshold;

    internal string FormatLabel
    {
        get
        {
            var eol = UsesCrLf ? "CRLF" : "LF";
            return Encoding switch
            {
                StudioTextEncoding.Utf16Le => $"UTF-16 LE · {eol}",
                StudioTextEncoding.Utf16Be => $"UTF-16 BE · {eol}",
                StudioTextEncoding.Windows1252 => $"Windows-1252 · {eol}",
                StudioTextEncoding.Utf8Bom => $"UTF-8 with BOM · {eol}",
                _ => $"{(HasBom ? "UTF-8 with BOM" : "UTF-8")} · {eol}",
            };
        }
    }

    internal static bool Supports(string path)
    {
        if (FileExclusionFilter.ShouldExclude(path)) return false;
        var name = Path.GetFileName(path);
        return SupportedFileNames.Contains(name) || Extensions.Contains(Path.GetExtension(path));
    }

    internal static StudioText Decode(ReadOnlySpan<byte> bytes)
    {
        if (bytes.Length > ByteLimit) throw new StudioException(StudioFailure.TooLarge);

        StudioTextEncoding encoding;
        var hasBom = false;
        string original;

        if (bytes.StartsWith(Utf16LeBom))
        {
            encoding = StudioTextEncoding.Utf16Le;
            hasBom = true;
            try { original = Utf16LeEncoding.GetString(bytes[Utf16LeBom.Length..]); }
            catch (DecoderFallbackException) { throw new StudioException(StudioFailure.InvalidText); }
        }
        else if (bytes.StartsWith(Utf16BeBom))
        {
            encoding = StudioTextEncoding.Utf16Be;
            hasBom = true;
            try { original = Utf16BeEncoding.GetString(bytes[Utf16BeBom.Length..]); }
            catch (DecoderFallbackException) { throw new StudioException(StudioFailure.InvalidText); }
        }
        else if (bytes.StartsWith(Utf8Bom))
        {
            encoding = StudioTextEncoding.Utf8Bom;
            hasBom = true;
            try { original = Utf8Strict.GetString(bytes[Utf8Bom.Length..]); }
            catch (DecoderFallbackException) { throw new StudioException(StudioFailure.InvalidText); }
        }
        else
        {
            try
            {
                original = Utf8Strict.GetString(bytes);
                encoding = StudioTextEncoding.Utf8;
            }
            catch (DecoderFallbackException)
            {
                if (bytes.IndexOf((byte)0) >= 0) throw new StudioException(StudioFailure.InvalidText);
                encoding = StudioTextEncoding.Windows1252;
                original = DecodeWindows1252(bytes);
            }
        }

        var crlf = original.Contains("\r\n", StringComparison.Ordinal);
        var remainder = original.Replace("\r\n", "", StringComparison.Ordinal);
        if (remainder.Contains('\r') || (crlf && remainder.Contains('\n')))
            throw new StudioException(StudioFailure.InvalidText);
        var text = NormalizeEditor(original);
        Validate(text);
        return new StudioText(text, hasBom, crlf, encoding);
    }

    // WinUI's multiline edit control can expose CR or CRLF; the model always uses LF.
    internal static string NormalizeEditor(string text) => text.Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');

    internal byte[] Encode(string normalized)
    {
        Validate(normalized);
        var original = UsesCrLf ? normalized.Replace("\n", "\r\n", StringComparison.Ordinal) : normalized;
        try
        {
            switch (Encoding)
            {
                case StudioTextEncoding.Utf16Le:
                {
                    var body = Utf16LeEncoding.GetBytes(original);
                    if (body.Length > ByteLimit - Utf16LeBom.Length) throw new StudioException(StudioFailure.TooLarge);
                    var bytes = new byte[Utf16LeBom.Length + body.Length];
                    Utf16LeBom.CopyTo(bytes, 0);
                    Buffer.BlockCopy(body, 0, bytes, Utf16LeBom.Length, body.Length);
                    return bytes;
                }
                case StudioTextEncoding.Utf16Be:
                {
                    var body = Utf16BeEncoding.GetBytes(original);
                    if (body.Length > ByteLimit - Utf16BeBom.Length) throw new StudioException(StudioFailure.TooLarge);
                    var bytes = new byte[Utf16BeBom.Length + body.Length];
                    Utf16BeBom.CopyTo(bytes, 0);
                    Buffer.BlockCopy(body, 0, bytes, Utf16BeBom.Length, body.Length);
                    return bytes;
                }
                case StudioTextEncoding.Windows1252:
                    return EncodeWindows1252(original);
                default:
                {
                    var useBom = HasBom || Encoding == StudioTextEncoding.Utf8Bom;
                    var offset = useBom ? Utf8Bom.Length : 0;
                    var count = Utf8Strict.GetByteCount(original);
                    if (count > ByteLimit - offset) throw new StudioException(StudioFailure.TooLarge);
                    var bytes = new byte[count + offset];
                    if (useBom) Utf8Bom.CopyTo(bytes, 0);
                    Utf8Strict.GetBytes(original.AsSpan(), bytes.AsSpan(offset));
                    return bytes;
                }
            }
        }
        catch (EncoderFallbackException) { throw new StudioException(StudioFailure.InvalidText); }
    }

    private static string DecodeWindows1252(ReadOnlySpan<byte> bytes)
    {
        var chars = new char[bytes.Length];
        for (var i = 0; i < bytes.Length; i++)
        {
            var b = bytes[i];
            chars[i] = b is >= 0x80 and <= 0x9F ? Cp1252High[b - 0x80] : (char)b;
        }
        return new string(chars);
    }

    private static byte[] EncodeWindows1252(string text)
    {
        if (text.Length > ByteLimit) throw new StudioException(StudioFailure.TooLarge);
        var bytes = new byte[text.Length];
        for (var i = 0; i < text.Length; i++)
        {
            var ch = text[i];
            if (ch <= 0x7F || (ch >= 0xA0 && ch <= 0xFF))
            {
                bytes[i] = (byte)ch;
                continue;
            }
            var idx = Array.IndexOf(Cp1252High, ch);
            if (idx < 0) throw new StudioException(StudioFailure.InvalidText);
            bytes[i] = (byte)(0x80 + idx);
        }
        return bytes;
    }

    private static void Validate(string value)
    {
        // Do not reinterpret an initial BOM character as content on the next open, or
        // let control characters/alternate paragraph separators be rewritten by the editor.
        if (value.StartsWith('\uFEFF') || value.Any(c => (char.IsControl(c) && c is not ('\t' or '\n')) || c is '\u2028' or '\u2029'))
            throw new StudioException(StudioFailure.InvalidText);
    }
}
