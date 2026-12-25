using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record StudioLanguageInfo(string MonacoId, string DisplayName, string CommentPrefix);

internal sealed record StudioDiagnostic(
    int StartLine,
    int StartColumn,
    int EndLine,
    int EndColumn,
    string Severity,
    string Message,
    string Source)
{
    public string LocationLabel => $"Ln {StartLine}, Col {StartColumn}";
    public string SeverityBadge => Severity.Equals("warning", StringComparison.OrdinalIgnoreCase) ? "WARN" : "ERR";
}

internal sealed record StudioSymbolItem(string Name, string Kind, int Line, int Column, string Detail = "")
{
    public string Badge => Kind switch
    {
        "class" or "struct" or "record" => "CLS",
        "interface" => "INT",
        "enum" => "ENM",
        "method" or "function" or "fn" => "FN",
        "heading" => "HDG",
        "key" or "section" => "KEY",
        _ => "SYM",
    };

    public string LocationLabel => $"Ln {Line}";
}

internal static class StudioCodeLanguage
{
    private static readonly StudioLanguageInfo PlainText = new("plaintext", "UTF-8", "// ");

    // Maps every bundled Assets/Monaco/vs/basic-languages directory plus core web/JSON IDs.
    internal static readonly IReadOnlyList<string> BundledMonacoLanguages =
    [
        "abap", "apex", "azcli", "bat", "bicep", "cameligo", "clojure", "coffee", "cpp", "csharp", "csp", "css",
        "cypher", "dart", "dockerfile", "ecl", "elixir", "flow9", "freemarker2", "fsharp", "go", "graphql",
        "handlebars", "hcl", "html", "ini", "java", "javascript", "julia", "kotlin", "less", "lexon", "liquid",
        "lua", "m3", "markdown", "mdx", "mips", "msdax", "mysql", "objective-c", "pascal", "pascaligo", "perl",
        "pgsql", "php", "pla", "postiats", "powerquery", "powershell", "protobuf", "pug", "python", "qsharp", "r",
        "razor", "redis", "redshift", "restructuredtext", "ruby", "rust", "sb", "scala", "scheme", "scss", "shell",
        "solidity", "sophia", "sparql", "sql", "swift", "systemverilog", "tcl", "twig", "typescript", "typespec",
        "vb", "wgsl", "xml", "yaml",
    ];

    internal static StudioLanguageInfo Resolve(string? path)
    {
        if (string.IsNullOrWhiteSpace(path)) return PlainText;
        var fileName = Path.GetFileName(path);
        if (fileName.Equals("Dockerfile", StringComparison.OrdinalIgnoreCase))
            return new("dockerfile", "Dockerfile", "# ");
        if (fileName.Equals("Makefile", StringComparison.OrdinalIgnoreCase))
            return new("plaintext", "Makefile", "# ");
        if (fileName.Equals("CMakeLists.txt", StringComparison.OrdinalIgnoreCase))
            return new("hcl", "CMake", "# ");
        if (fileName.Equals("Cargo.toml", StringComparison.OrdinalIgnoreCase) || fileName.Equals("pubspec.yaml", StringComparison.OrdinalIgnoreCase))
            return fileName.EndsWith(".toml", StringComparison.OrdinalIgnoreCase) ? new("ini", "TOML", "# ") : new("yaml", "YAML", "# ");

        return Path.GetExtension(path).ToLowerInvariant() switch
        {
            ".cs" or ".csx" => new("csharp", "C#", "// "),
            ".fs" or ".fsx" or ".fsi" => new("fsharp", "F#", "// "),
            ".vb" => new("vb", "Visual Basic", "' "),
            ".qs" => new("qsharp", "Q#", "// "),
            ".razor" or ".cshtml" => new("razor", "Razor", "@* "),
            ".dart" => new("dart", "Dart", "// "),
            ".ts" or ".tsx" => new("typescript", "TypeScript", "// "),
            ".js" or ".mjs" or ".cjs" or ".jsx" => new("javascript", "JavaScript", "// "),
            ".tsp" => new("typespec", "TypeSpec", "// "),
            ".json" or ".jsonc" => new("json", "JSON", "// "),
            ".html" or ".htm" or ".astro" or ".svelte" or ".vue" => new("html", "HTML", "<!-- "),
            ".css" => new("css", "CSS", "/* "),
            ".scss" => new("scss", "SCSS", "// "),
            ".less" => new("less", "Less", "// "),
            ".xml" or ".xaml" or ".csproj" or ".props" or ".targets" or ".svg" or ".config" or ".manifest" or ".appxmanifest"
                => new("xml", "XML/XAML", "<!-- "),
            ".sln" => new("plaintext", "Solution", "# "),
            ".md" or ".markdown" => new("markdown", "Markdown", "<!-- "),
            ".mdx" => new("mdx", "MDX", "<!-- "),
            ".rst" => new("restructuredtext", "reStructuredText", ".. "),
            ".ps1" or ".psm1" or ".psd1" => new("powershell", "PowerShell", "# "),
            ".py" or ".pyw" or ".pyi" => new("python", "Python", "# "),
            ".rs" => new("rust", "Rust", "// "),
            ".go" => new("go", "Go", "// "),
            ".java" or ".gradle" => new("java", "Java", "// "),
            ".kt" or ".kts" => new("kotlin", "Kotlin", "// "),
            ".scala" => new("scala", "Scala", "// "),
            ".clj" or ".cljs" or ".edn" => new("clojure", "Clojure", "; "),
            ".scm" or ".ss" => new("scheme", "Scheme", "; "),
            ".c" or ".h" => new("c", "C", "// "),
            ".cpp" or ".cc" or ".cxx" or ".hpp" or ".hxx" => new("cpp", "C++", "// "),
            ".m" or ".mm" => new("objective-c", "Objective-C", "// "),
            ".sh" or ".bash" or ".zsh" => new("shell", "Shell", "# "),
            ".bat" or ".cmd" => new("bat", "Batch", "REM "),
            ".azcli" => new("azcli", "Azure CLI", "# "),
            ".sql" => new("sql", "SQL", "-- "),
            ".mysql" => new("mysql", "MySQL", "-- "),
            ".pgsql" => new("pgsql", "PostgreSQL", "-- "),
            ".cql" or ".cypher" => new("cypher", "Cypher", "// "),
            ".sparql" or ".rq" => new("sparql", "SPARQL", "# "),
            ".graphql" or ".gql" => new("graphql", "GraphQL", "# "),
            ".yaml" or ".yml" => new("yaml", "YAML", "# "),
            ".toml" or ".ini" or ".editorconfig" => new("ini", "INI/TOML", "# "),
            ".tf" or ".tfvars" or ".hcl" or ".cmake" => new("hcl", "HCL", "# "),
            ".bicep" => new("bicep", "Bicep", "// "),
            ".php" => new("php", "PHP", "// "),
            ".rb" => new("ruby", "Ruby", "# "),
            ".swift" => new("swift", "Swift", "// "),
            ".lua" => new("lua", "Lua", "-- "),
            ".r" => new("r", "R", "# "),
            ".jl" => new("julia", "Julia", "# "),
            ".ex" or ".exs" => new("elixir", "Elixir", "# "),
            ".pl" or ".pm" => new("perl", "Perl", "# "),
            ".pas" or ".pp" => new("pascal", "Pascal", "// "),
            ".mligo" => new("cameligo", "CameLIGO", "// "),
            ".coffee" => new("coffee", "CoffeeScript", "# "),
            ".proto" => new("protobuf", "Protobuf", "// "),
            ".pug" => new("pug", "Pug", "// "),
            ".hbs" or ".handlebars" => new("handlebars", "Handlebars", "{{! "),
            ".liquid" => new("liquid", "Liquid", "{% comment %}"),
            ".twig" => new("twig", "Twig", "{# "),
            ".ftl" => new("freemarker2", "FreeMarker", "<#-- "),
            ".sol" => new("solidity", "Solidity", "// "),
            ".wgsl" => new("wgsl", "WGSL", "// "),
            ".sv" => new("systemverilog", "SystemVerilog", "// "),
            ".tcl" => new("tcl", "Tcl", "# "),
            ".abap" => new("abap", "ABAP", "* "),
            ".cls" or ".trigger" => new("apex", "Apex", "// "),
            ".s" or ".asm" => new("mips", "Assembly", "# "),
            ".csv" or ".tsv" => new("plaintext", "Delimited", "// "),
            _ => PlainText,
        };
    }

    internal static StudioLanguageInfo ResolveMonacoBasicId(string languageFolderName) =>
        BundledMonacoLanguages.Contains(languageFolderName, StringComparer.OrdinalIgnoreCase)
            ? new(languageFolderName.ToLowerInvariant(), languageFolderName, "// ")
            : PlainText;
}

internal static partial class StudioOutlineParser
{
    private const int MaxSymbols = 400;

    [GeneratedRegex(@"^\s*(?:(?:public|private|protected|internal|static|sealed|abstract|partial|async|export|default|pub)\s+)*(class|interface|struct|record|enum)\s+([A-Za-z_][A-Za-z0-9_]*)", RegexOptions.Compiled)]
    private static partial Regex TypeDeclRegex();

    [GeneratedRegex(@"^\s*(?:(?:public|private|protected|internal|static|virtual|override|async|suspend|export|def|fn|func|function|sub)\s+)+([A-Za-z_][A-Za-z0-9_]*)\s*(?:<[^>]+>)?\s*\(", RegexOptions.Compiled)]
    private static partial Regex MethodDeclRegex();

    [GeneratedRegex(@"^\s*def\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(", RegexOptions.Compiled)]
    private static partial Regex PythonDefRegex();

    [GeneratedRegex(@"^\s*(?:export\s+)?(?:async\s+)?function\s+([A-Za-z_$][A-Za-z0-9_$]*)\s*\(", RegexOptions.Compiled)]
    private static partial Regex JsFuncRegex();

    [GeneratedRegex(@"^(#{1,4})\s+(.+?)\s*$", RegexOptions.Compiled)]
    private static partial Regex MarkdownHeadingRegex();

    internal static IReadOnlyList<StudioSymbolItem> Extract(string? path, string? text)
    {
        if (string.IsNullOrEmpty(text) || text.Length >= StudioText.LargeFileThreshold)
            return [];

        var ext = Path.GetExtension(path ?? "").ToLowerInvariant();
        var items = new List<StudioSymbolItem>();
        var lines = text.Split('\n');

        for (var i = 0; i < lines.Length && items.Count < MaxSymbols; i++)
        {
            var raw = lines[i].TrimEnd('\r');
            var trimmed = raw.TrimStart();
            if (trimmed.Length == 0) continue;

            if (ext is ".md" or ".markdown" or ".mdx")
            {
                var hm = MarkdownHeadingRegex().Match(trimmed);
                if (hm.Success)
                {
                    items.Add(new StudioSymbolItem(hm.Groups[2].Value.Trim(), "heading", i + 1, 1));
                }
                continue;
            }

            if (ext == ".json" || ext == ".jsonc")
            {
                if (raw.StartsWith("  \"", StringComparison.Ordinal) || raw.StartsWith("{\"", StringComparison.Ordinal))
                {
                    var q = raw.IndexOf('"');
                    var q2 = q >= 0 ? raw.IndexOf('"', q + 1) : -1;
                    if (q2 > q + 1 && raw.IndexOf(':', q2) > 0)
                        items.Add(new StudioSymbolItem(raw[(q + 1)..q2], "key", i + 1, q + 1));
                }
                continue;
            }

            if (trimmed.StartsWith("//", StringComparison.Ordinal) || trimmed.StartsWith('#') || trimmed.StartsWith("/*", StringComparison.Ordinal))
                continue;

            var tm = TypeDeclRegex().Match(raw);
            if (tm.Success)
            {
                items.Add(new StudioSymbolItem(tm.Groups[2].Value, tm.Groups[1].Value.ToLowerInvariant(), i + 1, raw.IndexOf(tm.Groups[2].Value, StringComparison.Ordinal) + 1));
                continue;
            }

            var pm = ext == ".py" ? PythonDefRegex().Match(raw) : JsFuncRegex().Match(raw);
            if (pm.Success)
            {
                items.Add(new StudioSymbolItem(pm.Groups[1].Value, "function", i + 1, raw.IndexOf(pm.Groups[1].Value, StringComparison.Ordinal) + 1));
                continue;
            }

            var mm = MethodDeclRegex().Match(raw);
            if (mm.Success)
            {
                var name = mm.Groups[1].Value;
                if (name is not ("if" or "for" or "while" or "switch" or "catch" or "using" or "lock" or "sizeof" or "typeof"))
                    items.Add(new StudioSymbolItem(name, "method", i + 1, raw.IndexOf(name, StringComparison.Ordinal) + 1));
            }
        }

        return items;
    }
}

internal static class StudioDiagnostics
{
    internal const int MaxTextLength = StudioText.LargeFileThreshold;
    internal const int MaxDiagnostics = 60;

    internal static IReadOnlyList<StudioDiagnostic> Analyze(string path, string? text, bool includeJsonFallback = false)
    {
        if (string.IsNullOrEmpty(text) || text.Length > MaxTextLength) return [];
        var ext = Path.GetExtension(path).ToLowerInvariant();

        if (ext is ".xml" or ".xaml" or ".csproj" or ".props" or ".targets" or ".config" or ".svg" or ".manifest" or ".appxmanifest")
        {
            return AnalyzeXml(text);
        }

        if (includeJsonFallback && ext == ".json")
        {
            return AnalyzeJson(text);
        }

        if (ext is ".cs" or ".dart" or ".ps1" or ".rs" or ".go" or ".java" or ".kt" or ".c" or ".h" or ".cpp" or ".hpp")
        {
            return AnalyzeBrackets(text, ext);
        }

        return [];
    }

    private static IReadOnlyList<StudioDiagnostic> AnalyzeXml(string text)
    {
        try
        {
            XDocument.Parse(text, LoadOptions.SetLineInfo);
            return [];
        }
        catch (XmlException ex)
        {
            var line = Math.Max(1, ex.LineNumber);
            var col = Math.Max(1, ex.LinePosition);
            return [new StudioDiagnostic(line, col, line, col + 1, "error", ex.Message, "xml")];
        }
    }

    private static IReadOnlyList<StudioDiagnostic> AnalyzeJson(string text)
    {
        try
        {
            using var doc = JsonDocument.Parse(text);
            return [];
        }
        catch (JsonException ex)
        {
            var line = (int)Math.Max(1, (ex.LineNumber ?? 0) + 1);
            var col = (int)Math.Max(1, (ex.BytePositionInLine ?? 0) + 1);
            var message = ex.Message;
            var lineIdx = message.IndexOf(" LineNumber:", StringComparison.Ordinal);
            if (lineIdx > 0) message = message[..lineIdx].Trim();
            return [new StudioDiagnostic(line, col, line, col + 1, "error", message, "json")];
        }
    }

    private readonly record struct OpenBracket(char Ch, int Line, int Col);

    private static IReadOnlyList<StudioDiagnostic> AnalyzeBrackets(string text, string ext)
    {
        var diagnostics = new List<StudioDiagnostic>();
        var stack = new Stack<OpenBracket>();
        var isPs1 = ext == ".ps1";
        var isCSharp = ext == ".cs";
        var isGo = ext == ".go";
        var isRust = ext == ".rs";

        var line = 1;
        var col = 1;
        var len = text.Length;

        for (var i = 0; i < len; i++)
        {
            var c = text[i];
            if (c == '\r')
            {
                if (i + 1 < len && text[i + 1] == '\n') i++;
                line++;
                col = 1;
                continue;
            }
            if (c == '\n')
            {
                line++;
                col = 1;
                continue;
            }

            // Line comments
            if (isPs1 && c == '#')
            {
                while (i + 1 < len && text[i + 1] != '\n' && text[i + 1] != '\r') { i++; }
                continue;
            }
            if (!isPs1 && c == '/' && i + 1 < len && text[i + 1] == '/')
            {
                while (i + 1 < len && text[i + 1] != '\n' && text[i + 1] != '\r') { i++; }
                continue;
            }

            // Block comments
            if (isPs1 && c == '<' && i + 1 < len && text[i + 1] == '#')
            {
                i += 2;
                col += 2;
                while (i < len)
                {
                    if (text[i] == '#' && i + 1 < len && text[i + 1] == '>')
                    {
                        i++;
                        col += 2;
                        break;
                    }
                    if (text[i] == '\r')
                    {
                        if (i + 1 < len && text[i + 1] == '\n') i++;
                        line++;
                        col = 1;
                    }
                    else if (text[i] == '\n')
                    {
                        line++;
                        col = 1;
                    }
                    else
                    {
                        col++;
                    }
                    i++;
                }
                continue;
            }
            if (!isPs1 && c == '/' && i + 1 < len && text[i + 1] == '*')
            {
                i += 2;
                col += 2;
                while (i < len)
                {
                    if (text[i] == '*' && i + 1 < len && text[i + 1] == '/')
                    {
                        i++;
                        col += 2;
                        break;
                    }
                    if (text[i] == '\r')
                    {
                        if (i + 1 < len && text[i + 1] == '\n') i++;
                        line++;
                        col = 1;
                    }
                    else if (text[i] == '\n')
                    {
                        line++;
                        col = 1;
                    }
                    else
                    {
                        col++;
                    }
                    i++;
                }
                continue;
            }

            // C# verbatim strings @"..."
            if (isCSharp && c == '@' && i + 1 < len && text[i + 1] == '"')
            {
                i += 2;
                col += 2;
                while (i < len)
                {
                    if (text[i] == '"')
                    {
                        if (i + 1 < len && text[i + 1] == '"') { i += 2; col += 2; continue; }
                        col++;
                        break;
                    }
                    if (text[i] == '\r')
                    {
                        if (i + 1 < len && text[i + 1] == '\n') i++;
                        line++;
                        col = 1;
                    }
                    else if (text[i] == '\n')
                    {
                        line++;
                        col = 1;
                    }
                    else
                    {
                        col++;
                    }
                    i++;
                }
                continue;
            }

            // Go raw string `...`
            if (isGo && c == '`')
            {
                i++;
                col++;
                while (i < len && text[i] != '`')
                {
                    if (text[i] == '\r')
                    {
                        if (i + 1 < len && text[i + 1] == '\n') i++;
                        line++;
                        col = 1;
                    }
                    else if (text[i] == '\n')
                    {
                        line++;
                        col = 1;
                    }
                    else
                    {
                        col++;
                    }
                    i++;
                }
                col++;
                continue;
            }

            // Double-quoted strings
            if (c == '"')
            {
                var escape = isPs1 ? '`' : '\\';
                i++;
                col++;
                while (i < len)
                {
                    var ch = text[i];
                    if (ch == escape && i + 1 < len)
                    {
                        i += 2;
                        col += 2;
                        continue;
                    }
                    if (ch == '"')
                    {
                        col++;
                        break;
                    }
                    if (ch == '\r' || ch == '\n')
                    {
                        // Do not swallow the newline; rewind one so outer loop counts line
                        i--;
                        break;
                    }
                    col++;
                    i++;
                }
                continue;
            }

            // Single-quoted literals (skip Rust lifetime annotations like 'a)
            if (c == '\'')
            {
                var handleSingle = !isRust || (i + 2 < len && text[i + 2] == '\'') || (i + 1 < len && text[i + 1] == '\\');
                if (handleSingle)
                {
                    var escape = isPs1 ? '`' : '\\';
                    i++;
                    col++;
                    while (i < len)
                    {
                        var ch = text[i];
                        if (!isPs1 && ch == escape && i + 1 < len)
                        {
                            i += 2;
                            col += 2;
                            continue;
                        }
                        if (isPs1 && ch == '\'' && i + 1 < len && text[i + 1] == '\'')
                        {
                            i += 2;
                            col += 2;
                            continue;
                        }
                        if (ch == '\'')
                        {
                            col++;
                            break;
                        }
                        if (ch == '\r' || ch == '\n')
                        {
                            i--;
                            break;
                        }
                        col++;
                        i++;
                    }
                    continue;
                }
            }

            if (c is '{' or '(' or '[')
            {
                stack.Push(new OpenBracket(c, line, col));
            }
            else if (c is '}' or ')' or ']')
            {
                var expectedOpen = c switch { '}' => '{', ')' => '(', _ => '[' };
                if (stack.Count == 0)
                {
                    if (diagnostics.Count < MaxDiagnostics)
                    {
                        diagnostics.Add(new StudioDiagnostic(line, col, line, col + 1, "error", $"Unmatched '{c}'", "syntax"));
                    }
                }
                else if (stack.Peek().Ch != expectedOpen)
                {
                    // Pop until matching if present in stack, otherwise report unmatched closing
                    if (stack.Any(b => b.Ch == expectedOpen))
                    {
                        while (stack.Count > 0 && stack.Peek().Ch != expectedOpen)
                        {
                            var unclosed = stack.Pop();
                            if (diagnostics.Count < MaxDiagnostics)
                            {
                                diagnostics.Add(new StudioDiagnostic(unclosed.Line, unclosed.Col, unclosed.Line, unclosed.Col + 1,
                                    "error", $"Unclosed '{unclosed.Ch}'", "syntax"));
                            }
                        }
                        if (stack.Count > 0) stack.Pop();
                    }
                    else
                    {
                        if (diagnostics.Count < MaxDiagnostics)
                        {
                            diagnostics.Add(new StudioDiagnostic(line, col, line, col + 1, "error", $"Unmatched '{c}'", "syntax"));
                        }
                    }
                }
                else
                {
                    stack.Pop();
                }
            }

            col++;
        }

        while (stack.Count > 0 && diagnostics.Count < MaxDiagnostics)
        {
            var unclosed = stack.Pop();
            diagnostics.Add(new StudioDiagnostic(unclosed.Line, unclosed.Col, unclosed.Line, unclosed.Col + 1,
                "error", $"Unclosed '{unclosed.Ch}'", "syntax"));
        }

        return diagnostics;
    }
}
