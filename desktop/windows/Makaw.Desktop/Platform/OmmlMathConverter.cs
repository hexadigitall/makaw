using System.Net;
using System.Text;
using System.Xml.Linq;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Pure-.NET bidirectional LaTeX math AST converter targeting Office Math Markup Language
/// (OMML &lt;m:oMathPara&gt;/&lt;m:oMath&gt;) for .docx and W3C MathML Core for WebView2 / HTML.
/// </summary>
internal static class OmmlMathConverter
{
    internal static readonly XNamespace M = "http://schemas.openxmlformats.org/officeDocument/2006/math";
    private static readonly XNamespace W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
    private static readonly XNamespace MathMlNs = "http://www.w3.org/1998/Math/MathML";

    #region AST Model
    internal abstract record MathNode;
    internal sealed record MathRow(IReadOnlyList<MathNode> Items) : MathNode;
    internal sealed record MathIdent(string Text) : MathNode;
    internal sealed record MathNumber(string Text) : MathNode;
    internal sealed record MathOp(string Text) : MathNode;
    internal sealed record MathText(string Text, bool Italic = false) : MathNode;
    internal sealed record MathFraction(MathNode Numerator, MathNode Denominator, bool ShowBar = true) : MathNode;
    internal sealed record MathSqrt(MathNode Radicand, MathNode? Index = null) : MathNode;
    internal sealed record MathScript(MathNode Base, MathNode? Subscript, MathNode? Superscript) : MathNode;
    internal sealed record MathNary(string Operator, MathNode? Subscript, MathNode? Superscript, MathNode Body) : MathNode;
    internal sealed record MathLimit(string FunctionName, MathNode? Subscript) : MathNode;
    internal sealed record MathAccent(string AccentChar, MathNode Body, bool IsBarBelow = false, bool IsOverline = false) : MathNode;
    internal sealed record MathDelimited(string LeftDelim, string RightDelim, MathNode Body) : MathNode;
    internal sealed record MathMatrix(string Environment, IReadOnlyList<IReadOnlyList<MathNode>> Rows) : MathNode;
    #endregion

    private static readonly Dictionary<string, string> LatexSymbols = new(StringComparer.Ordinal)
    {
        ["alpha"] = "α", ["beta"] = "β", ["gamma"] = "γ", ["delta"] = "δ",
        ["epsilon"] = "ϵ", ["varepsilon"] = "ε", ["zeta"] = "ζ", ["eta"] = "η",
        ["theta"] = "θ", ["vartheta"] = "ϑ", ["iota"] = "ι", ["kappa"] = "κ",
        ["lambda"] = "λ", ["mu"] = "μ", ["nu"] = "ν", ["xi"] = "ξ",
        ["pi"] = "π", ["varpi"] = "ϖ", ["rho"] = "ρ", ["varrho"] = "ϱ",
        ["sigma"] = "σ", ["varsigma"] = "ς", ["tau"] = "τ", ["upsilon"] = "υ",
        ["phi"] = "ϕ", ["varphi"] = "φ", ["chi"] = "χ", ["psi"] = "ψ", ["omega"] = "ω",
        ["Gamma"] = "Γ", ["Delta"] = "Δ", ["Theta"] = "Θ", ["Lambda"] = "Λ",
        ["Xi"] = "Ξ", ["Pi"] = "Π", ["Sigma"] = "Σ", ["Upsilon"] = "Υ",
        ["Phi"] = "Φ", ["Psi"] = "Ψ", ["Omega"] = "Ω",
        ["pm"] = "±", ["mp"] = "∓", ["times"] = "×", ["div"] = "÷", ["cdot"] = "·",
        ["ast"] = "∗", ["star"] = "⋆", ["circ"] = "∘", ["bullet"] = "•",
        ["leq"] = "≤", ["le"] = "≤", ["geq"] = "≥", ["ge"] = "≥",
        ["neq"] = "≠", ["ne"] = "≠", ["approx"] = "≈", ["equiv"] = "≡",
        ["sim"] = "∼", ["simeq"] = "≃", ["cong"] = "≅", ["propto"] = "∝",
        ["ll"] = "≪", ["gg"] = "≫", ["prec"] = "≺", ["succ"] = "≻",
        ["infty"] = "∞", ["partial"] = "∂", ["nabla"] = "∇", ["hbar"] = "ℏ", ["ell"] = "ℓ",
        ["Re"] = "ℜ", ["Im"] = "ℑ", ["aleph"] = "ℵ", ["wp"] = "℘",
        ["forall"] = "∀", ["exists"] = "∃", ["nexists"] = "∄", ["neg"] = "¬", ["lnot"] = "¬",
        ["land"] = "∧", ["wedge"] = "∧", ["lor"] = "∨", ["vee"] = "∨",
        ["in"] = "∈", ["notin"] = "∉", ["ni"] = "∋",
        ["subset"] = "⊂", ["supset"] = "⊃", ["subseteq"] = "⊆", ["supseteq"] = "⊇",
        ["cup"] = "∪", ["cap"] = "∩", ["setminus"] = "∖", ["emptyset"] = "∅", ["varnothing"] = "∅",
        ["to"] = "→", ["rightarrow"] = "→", ["leftarrow"] = "←", ["gets"] = "←",
        ["leftrightarrow"] = "↔", ["Rightarrow"] = "⇒", ["implies"] = "⇒",
        ["Leftarrow"] = "⇐", ["Leftrightarrow"] = "⇔", ["iff"] = "⇔",
        ["mapsto"] = "↦", ["uparrow"] = "↑", ["downarrow"] = "↓",
        ["longrightarrow"] = "⟶", ["Longrightarrow"] = "⟹", ["rightleftharpoons"] = "⇌",
        ["therefore"] = "∴", ["because"] = "∵", ["top"] = "⊤", ["bot"] = "⊥", ["perp"] = "⊥",
        ["parallel"] = "∥", ["angle"] = "∠", ["degree"] = "°", ["dots"] = "…", ["ldots"] = "…",
        ["cdots"] = "⋯", ["vdots"] = "⋮", ["ddots"] = "⋱", ["blacksquare"] = "∎",
        ["quad"] = "\u2003", ["qquad"] = "\u2003\u2003", [","] = "\u2009", [";"] = "\u2005", [" "] = " ",
    };

    private static readonly Dictionary<string, string> NaryOperators = new(StringComparer.Ordinal)
    {
        ["sum"] = "∑", ["prod"] = "∏", ["coprod"] = "∐",
        ["int"] = "∫", ["iint"] = "∬", ["iiint"] = "∭", ["oint"] = "∮",
        ["bigcup"] = "⋃", ["bigcap"] = "⋂", ["bigoplus"] = "⨁", ["bigotimes"] = "⨂",
    };

    private static readonly HashSet<string> LimitOperators = new(StringComparer.Ordinal)
    {
        "lim", "limsup", "liminf", "max", "min", "sup", "inf", "argmax", "argmin",
        "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan",
        "sinh", "cosh", "tanh", "log", "ln", "exp", "det", "dim", "ker", "gcd", "Pr"
    };

    private static readonly Dictionary<string, string> ReverseSymbols = new(StringComparer.Ordinal)
    {
        ["α"] = @"\alpha", ["β"] = @"\beta", ["γ"] = @"\gamma", ["δ"] = @"\delta",
        ["ε"] = @"\varepsilon", ["ϵ"] = @"\epsilon", ["ζ"] = @"\zeta", ["η"] = @"\eta",
        ["θ"] = @"\theta", ["ϑ"] = @"\vartheta", ["ι"] = @"\iota", ["κ"] = @"\kappa",
        ["λ"] = @"\lambda", ["μ"] = @"\mu", ["ν"] = @"\nu", ["ξ"] = @"\xi",
        ["π"] = @"\pi", ["ρ"] = @"\rho", ["σ"] = @"\sigma", ["τ"] = @"\tau",
        ["υ"] = @"\upsilon", ["φ"] = @"\varphi", ["ϕ"] = @"\phi", ["χ"] = @"\chi",
        ["ψ"] = @"\psi", ["ω"] = @"\omega",
        ["Γ"] = @"\Gamma", ["Δ"] = @"\Delta", ["Θ"] = @"\Theta", ["Λ"] = @"\Lambda",
        ["Ξ"] = @"\Xi", ["Π"] = @"\Pi", ["Σ"] = @"\Sigma", ["Υ"] = @"\Upsilon",
        ["Φ"] = @"\Phi", ["Ψ"] = @"\Psi", ["Ω"] = @"\Omega",
        ["±"] = @"\pm", ["∓"] = @"\mp", ["×"] = @"\times", ["÷"] = @"\div", ["·"] = @"\cdot",
        ["≤"] = @"\leq", ["≥"] = @"\geq", ["≠"] = @"\neq", ["≈"] = @"\approx",
        ["≡"] = @"\equiv", ["≅"] = @"\cong", ["∝"] = @"\propto",
        ["∞"] = @"\infty", ["∂"] = @"\partial", ["∇"] = @"\nabla", ["ℏ"] = @"\hbar",
        ["∀"] = @"\forall", ["∃"] = @"\exists", ["¬"] = @"\neg", ["∧"] = @"\land", ["∨"] = @"\lor",
        ["∈"] = @"\in", ["∉"] = @"\notin", ["⊂"] = @"\subset", ["⊃"] = @"\supset",
        ["⊆"] = @"\subseteq", ["⊇"] = @"\supseteq", ["∪"] = @"\cup", ["∩"] = @"\cap", ["∅"] = @"\emptyset",
        ["→"] = @"\to", ["←"] = @"\leftarrow", ["↔"] = @"\leftrightarrow",
        ["⇒"] = @"\Rightarrow", ["⇐"] = @"\Leftarrow", ["⇔"] = @"\Leftrightarrow",
        ["↦"] = @"\mapsto", ["⇌"] = @"\rightleftharpoons",
        ["∑"] = @"\sum", ["∏"] = @"\prod", ["∫"] = @"\int", ["∬"] = @"\iint", ["∭"] = @"\iiint", ["∮"] = @"\oint",
        ["ℝ"] = @"\mathbb{R}", ["ℕ"] = @"\mathbb{N}", ["ℤ"] = @"\mathbb{Z}", ["ℚ"] = @"\mathbb{Q}", ["ℂ"] = @"\mathbb{C}",
        ["∴"] = @"\therefore", ["⊥"] = @"\perp", ["∥"] = @"\parallel", ["…"] = @"\dots",
    };

    private static readonly Dictionary<char, string> BlackboardMap = new()
    {
        ['R'] = "ℝ", ['N'] = "ℕ", ['Z'] = "ℤ", ['Q'] = "ℚ", ['C'] = "ℂ", ['P'] = "ℙ", ['E'] = "𝔼", ['H'] = "ℍ"
    };

    internal static XElement LatexToOmml(string latex, bool displayBlock)
    {
        var ast = Parse(latex ?? "");
        var oMath = new XElement(M + "oMath", ToOmmlElements(ast));
        return displayBlock ? new XElement(M + "oMathPara", oMath) : oMath;
    }

    internal static string LatexToMathMl(string latex, bool displayBlock)
    {
        var ast = Parse(latex ?? "");
        var math = new XElement(MathMlNs + "math",
            new XAttribute("display", displayBlock ? "block" : "inline"),
            ToMathMlElements(ast));
        return math.ToString(SaveOptions.DisableFormatting);
    }

    internal static string OmmlToLatex(XElement element)
    {
        if (element is null) return "";
        if (element.Name == M + "oMathPara")
        {
            var parts = element.Elements(M + "oMath").Select(OmmlElementToLatex).Where(s => s.Length > 0);
            return string.Join(@" \\ ", parts).Trim();
        }
        return OmmlElementToLatex(element).Trim();
    }

    internal static MathNode Parse(string latex)
    {
        var clean = (latex ?? "").Trim();
        var pos = 0;
        return ParseSequence(clean, ref pos, stopToken: null);
    }

    #region Recursive-Descent Parser
    private static MathNode ParseSequence(string s, ref int pos, string? stopToken)
    {
        var items = new List<MathNode>();
        while (pos < s.Length)
        {
            SkipWs(s, ref pos);
            if (pos >= s.Length) break;

            if (stopToken is not null && s[pos..].StartsWith(stopToken, StringComparison.Ordinal))
            {
                break;
            }
            if (s[pos] == '}')
            {
                break;
            }
            if (s[pos] == '&' || s[pos..].StartsWith(@"\\", StringComparison.Ordinal))
            {
                if (stopToken is not null) break;
            }

            var node = ParseAtomWithScripts(s, ref pos);
            if (node is not null) items.Add(node);
        }

        return items.Count == 1 ? items[0] : new MathRow(items);
    }

    private static MathNode? ParseAtomWithScripts(string s, ref int pos)
    {
        var atom = ParsePrimaryAtom(s, ref pos);
        if (atom is null) return null;

        MathNode? sub = null;
        MathNode? sup = null;
        while (true)
        {
            SkipWs(s, ref pos);
            if (pos >= s.Length) break;
            if (s[pos] == '_' && sub is null)
            {
                pos++;
                sub = ParseRequiredArg(s, ref pos);
            }
            else if (s[pos] == '^' && sup is null)
            {
                pos++;
                sup = ParseRequiredArg(s, ref pos);
            }
            else break;
        }

        if (atom is MathNary nary && (sub is not null || sup is not null))
        {
            var body = ParseNaryBody(s, ref pos);
            return nary with { Subscript = sub ?? nary.Subscript, Superscript = sup ?? nary.Superscript, Body = body };
        }
        if (atom is MathNary bareNary)
        {
            var body = ParseNaryBody(s, ref pos);
            return bareNary with { Body = body };
        }
        if (atom is MathLimit lim && sub is not null)
        {
            return lim with { Subscript = sub };
        }
        if (sub is not null || sup is not null)
        {
            return new MathScript(atom, sub, sup);
        }
        return atom;
    }

    private static MathNode ParseNaryBody(string s, ref int pos)
    {
        var items = new List<MathNode>();
        while (pos < s.Length)
        {
            SkipWs(s, ref pos);
            if (pos >= s.Length) break;
            var ch = s[pos];
            if (ch is '}' or '&' or '=') break;
            if (s[pos..].StartsWith(@"\\", StringComparison.Ordinal) ||
                s[pos..].StartsWith(@"\end{", StringComparison.Ordinal) ||
                s[pos..].StartsWith(@"\right", StringComparison.Ordinal))
            {
                break;
            }
            var next = ParseAtomWithScripts(s, ref pos);
            if (next is null) break;
            items.Add(next);
            if (items.Count >= 6) break;
        }
        return items.Count == 1 ? items[0] : new MathRow(items);
    }

    private static MathNode? ParsePrimaryAtom(string s, ref int pos)
    {
        SkipWs(s, ref pos);
        if (pos >= s.Length) return null;

        var ch = s[pos];
        if (ch == '{')
        {
            pos++;
            var inner = ParseSequence(s, ref pos, stopToken: "}");
            if (pos < s.Length && s[pos] == '}') pos++;
            return inner;
        }

        if (ch == '\\')
        {
            pos++;
            if (pos >= s.Length) return new MathOp("\\");

            if (!char.IsLetter(s[pos]))
            {
                var esc = s[pos++].ToString();
                if (esc is "{" or "}" or "|") return new MathOp(esc == "|" ? "∥" : esc);
                return LatexSymbols.TryGetValue(esc, out var mapped) ? new MathOp(mapped) : new MathOp(esc);
            }

            var start = pos;
            while (pos < s.Length && char.IsLetter(s[pos])) pos++;
            var cmd = s[start..pos];
            return ParseCommandNode(cmd, s, ref pos);
        }

        if (char.IsDigit(ch))
        {
            var start = pos;
            while (pos < s.Length && (char.IsDigit(s[pos]) || s[pos] == '.')) pos++;
            return new MathNumber(s[start..pos]);
        }

        pos++;
        if (char.IsLetter(ch)) return new MathIdent(ch.ToString());
        return new MathOp(ch == '-' ? "−" : ch.ToString());
    }

    private static MathNode ParseCommandNode(string cmd, string s, ref int pos)
    {
        switch (cmd)
        {
            case "frac":
            case "dfrac":
            case "tfrac":
            {
                var num = ParseRequiredArg(s, ref pos);
                var den = ParseRequiredArg(s, ref pos);
                return new MathFraction(num, den, ShowBar: true);
            }
            case "binom":
            {
                var top = ParseRequiredArg(s, ref pos);
                var bot = ParseRequiredArg(s, ref pos);
                return new MathDelimited("(", ")", new MathFraction(top, bot, ShowBar: false));
            }
            case "sqrt":
            {
                MathNode? idx = null;
                SkipWs(s, ref pos);
                if (pos < s.Length && s[pos] == '[')
                {
                    pos++;
                    idx = ParseSequence(s, ref pos, stopToken: "]");
                    if (pos < s.Length && s[pos] == ']') pos++;
                }
                var rad = ParseRequiredArg(s, ref pos);
                return new MathSqrt(rad, idx);
            }
            case "text":
            case "textrm":
            case "mbox":
            {
                var raw = ReadRawGroup(s, ref pos);
                return new MathText(raw, Italic: false);
            }
            case "mathrm":
            case "operatorname":
            {
                var raw = ReadRawGroup(s, ref pos);
                return new MathText(raw, Italic: false);
            }
            case "mathbf":
            case "boldsymbol":
            {
                var inner = ParseRequiredArg(s, ref pos);
                return inner;
            }
            case "mathbb":
            {
                var raw = ReadRawGroup(s, ref pos);
                var sb = new StringBuilder();
                foreach (var c in raw) sb.Append(BlackboardMap.TryGetValue(c, out var bb) ? bb : c);
                return new MathIdent(sb.ToString());
            }
            case "ce":
            {
                var raw = ReadRawGroup(s, ref pos);
                return ParseChemistry(raw);
            }
            case "hat": return new MathAccent("^", ParseRequiredArg(s, ref pos));
            case "tilde": return new MathAccent("~", ParseRequiredArg(s, ref pos));
            case "vec": return new MathAccent("→", ParseRequiredArg(s, ref pos));
            case "dot": return new MathAccent("˙", ParseRequiredArg(s, ref pos));
            case "ddot": return new MathAccent("¨", ParseRequiredArg(s, ref pos));
            case "bar":
            case "overline":
                return new MathAccent("¯", ParseRequiredArg(s, ref pos), IsBarBelow: false, IsOverline: true);
            case "underline":
                return new MathAccent("_", ParseRequiredArg(s, ref pos), IsBarBelow: true, IsOverline: true);
            case "left":
            {
                var ld = ReadDelimiterToken(s, ref pos);
                var inner = ParseSequence(s, ref pos, stopToken: @"\right");
                var rd = ")";
                if (s[pos..].StartsWith(@"\right", StringComparison.Ordinal))
                {
                    pos += 6;
                    rd = ReadDelimiterToken(s, ref pos);
                }
                return new MathDelimited(ld == "." ? "" : ld, rd == "." ? "" : rd, inner);
            }
            case "begin":
            {
                var env = ReadRawGroup(s, ref pos).Trim();
                var endMarker = $@"\end{{{env}}}";
                var rows = new List<IReadOnlyList<MathNode>>();
                var currentRow = new List<MathNode>();
                while (pos < s.Length && !s[pos..].StartsWith(endMarker, StringComparison.Ordinal))
                {
                    var cell = ParseSequence(s, ref pos, stopToken: endMarker);
                    currentRow.Add(cell);
                    SkipWs(s, ref pos);
                    if (s[pos..].StartsWith(@"\\", StringComparison.Ordinal))
                    {
                        pos += 2;
                        rows.Add(currentRow);
                        currentRow = [];
                    }
                    else if (pos < s.Length && s[pos] == '&')
                    {
                        pos++;
                    }
                    else if (s[pos..].StartsWith(endMarker, StringComparison.Ordinal))
                    {
                        break;
                    }
                    else
                    {
                        // Safety step to prevent infinite loops on stray braces
                        if (pos < s.Length && s[pos] == '}') pos++;
                        else break;
                    }
                }
                if (currentRow.Count > 0) rows.Add(currentRow);
                if (s[pos..].StartsWith(endMarker, StringComparison.Ordinal)) pos += endMarker.Length;
                return new MathMatrix(env, rows);
            }
        }

        if (NaryOperators.TryGetValue(cmd, out var naryChar))
            return new MathNary(naryChar, null, null, new MathRow([]));

        if (LimitOperators.Contains(cmd))
            return new MathLimit(cmd, null);

        if (LatexSymbols.TryGetValue(cmd, out var sym))
            return new MathOp(sym);

        return new MathText(cmd, Italic: false);
    }

    private static MathNode ParseChemistry(string raw)
    {
        var items = new List<MathNode>();
        var i = 0;
        while (i < raw.Length)
        {
            var c = raw[i];
            if (char.IsWhiteSpace(c)) { i++; continue; }
            if (raw[i..].StartsWith("<=>", StringComparison.Ordinal))
            {
                items.Add(new MathOp(" ⇌ "));
                i += 3;
                continue;
            }
            if (raw[i..].StartsWith("->", StringComparison.Ordinal))
            {
                items.Add(new MathOp(" → "));
                i += 2;
                continue;
            }
            if (c is '+' or '-' && (i == 0 || char.IsWhiteSpace(raw[i - 1])))
            {
                items.Add(new MathOp($" {c} "));
                i++;
                continue;
            }
            if (char.IsLetter(c))
            {
                var start = i;
                i++;
                while (i < raw.Length && char.IsLower(raw[i])) i++;
                MathNode elem = new MathText(raw[start..i], Italic: false);
                if (i < raw.Length && char.IsDigit(raw[i]))
                {
                    var dStart = i;
                    while (i < raw.Length && char.IsDigit(raw[i])) i++;
                    elem = new MathScript(elem, new MathNumber(raw[dStart..i]), null);
                }
                items.Add(elem);
                continue;
            }
            if (c == '^')
            {
                i++;
                var cStart = i;
                while (i < raw.Length && (char.IsLetterOrDigit(raw[i]) || raw[i] is '+' or '-')) i++;
                if (items.Count > 0 && i > cStart)
                {
                    var prev = items[^1];
                    items[^1] = new MathScript(prev, (prev as MathScript)?.Subscript, new MathText(raw[cStart..i], false));
                }
                continue;
            }
            items.Add(new MathText(c.ToString(), Italic: false));
            i++;
        }
        return items.Count == 1 ? items[0] : new MathRow(items);
    }

    private static MathNode ParseRequiredArg(string s, ref int pos)
    {
        SkipWs(s, ref pos);
        if (pos >= s.Length) return new MathRow([]);
        if (s[pos] == '{')
        {
            pos++;
            var inner = ParseSequence(s, ref pos, stopToken: "}");
            if (pos < s.Length && s[pos] == '}') pos++;
            return inner;
        }
        return ParsePrimaryAtom(s, ref pos) ?? new MathRow([]);
    }

    private static string ReadRawGroup(string s, ref int pos)
    {
        SkipWs(s, ref pos);
        if (pos >= s.Length) return "";
        if (s[pos] != '{') return s[pos++].ToString();
        pos++;
        var start = pos;
        var depth = 1;
        while (pos < s.Length && depth > 0)
        {
            if (s[pos] == '{') depth++;
            else if (s[pos] == '}') depth--;
            pos++;
        }
        var end = depth == 0 ? pos - 1 : pos;
        return end >= start ? s[start..end] : "";
    }

    private static string ReadDelimiterToken(string s, ref int pos)
    {
        SkipWs(s, ref pos);
        if (pos >= s.Length) return ")";
        if (s[pos] == '\\')
        {
            pos++;
            if (pos < s.Length && !char.IsLetter(s[pos])) return s[pos++].ToString();
            var start = pos;
            while (pos < s.Length && char.IsLetter(s[pos])) pos++;
            var cmd = s[start..pos];
            return cmd switch
            {
                "langle" => "⟨",
                "rangle" => "⟩",
                "lfloor" => "⌊",
                "rfloor" => "⌋",
                "lceil" => "⌈",
                "rceil" => "⌉",
                _ => cmd,
            };
        }
        return s[pos++].ToString();
    }

    private static void SkipWs(string s, ref int pos)
    {
        while (pos < s.Length && char.IsWhiteSpace(s[pos])) pos++;
    }
    #endregion

    #region OMML Writer
    private static IEnumerable<XElement> ToOmmlElements(MathNode node)
    {
        switch (node)
        {
            case MathRow row:
                foreach (var item in row.Items)
                    foreach (var el in ToOmmlElements(item))
                        yield return el;
                yield break;

            case MathIdent id:
                yield return OmmlRun(id.Text, plain: false);
                yield break;

            case MathNumber num:
                yield return OmmlRun(num.Text, plain: false);
                yield break;

            case MathOp op:
                yield return OmmlRun(op.Text, plain: false);
                yield break;

            case MathText txt:
                yield return OmmlRun(txt.Text, plain: !txt.Italic);
                yield break;

            case MathFraction frac:
                yield return new XElement(M + "f",
                    new XElement(M + "fPr",
                        new XElement(M + "type", new XAttribute(M + "val", frac.ShowBar ? "bar" : "noBar"))),
                    new XElement(M + "num", ToOmmlElements(frac.Numerator)),
                    new XElement(M + "den", ToOmmlElements(frac.Denominator)));
                yield break;

            case MathSqrt sqrt:
                yield return new XElement(M + "rad",
                    new XElement(M + "radPr",
                        new XElement(M + "degHide", new XAttribute(M + "val", sqrt.Index is null ? "1" : "0"))),
                    sqrt.Index is null ? new XElement(M + "deg") : new XElement(M + "deg", ToOmmlElements(sqrt.Index)),
                    new XElement(M + "e", ToOmmlElements(sqrt.Radicand)));
                yield break;

            case MathScript scr when scr.Subscript is not null && scr.Superscript is not null:
                yield return new XElement(M + "sSubSup",
                    new XElement(M + "e", ToOmmlElements(scr.Base)),
                    new XElement(M + "sub", ToOmmlElements(scr.Subscript)),
                    new XElement(M + "sup", ToOmmlElements(scr.Superscript)));
                yield break;

            case MathScript scr when scr.Subscript is not null:
                yield return new XElement(M + "sSub",
                    new XElement(M + "e", ToOmmlElements(scr.Base)),
                    new XElement(M + "sub", ToOmmlElements(scr.Subscript)));
                yield break;

            case MathScript scr when scr.Superscript is not null:
                yield return new XElement(M + "sSup",
                    new XElement(M + "e", ToOmmlElements(scr.Base)),
                    new XElement(M + "sup", ToOmmlElements(scr.Superscript)));
                yield break;

            case MathScript scr:
                foreach (var el in ToOmmlElements(scr.Base)) yield return el;
                yield break;

            case MathNary nary:
                yield return new XElement(M + "nary",
                    new XElement(M + "naryPr",
                        new XElement(M + "chr", new XAttribute(M + "val", nary.Operator)),
                        new XElement(M + "limLoc", new XAttribute(M + "val", "undOvr")),
                        new XElement(M + "subHide", new XAttribute(M + "val", nary.Subscript is null ? "1" : "0")),
                        new XElement(M + "supHide", new XAttribute(M + "val", nary.Superscript is null ? "1" : "0"))),
                    nary.Subscript is null ? new XElement(M + "sub") : new XElement(M + "sub", ToOmmlElements(nary.Subscript)),
                    nary.Superscript is null ? new XElement(M + "sup") : new XElement(M + "sup", ToOmmlElements(nary.Superscript)),
                    new XElement(M + "e", ToOmmlElements(nary.Body)));
                yield break;

            case MathLimit lim:
                if (lim.Subscript is null)
                {
                    yield return OmmlRun(lim.FunctionName, plain: true);
                }
                else
                {
                    yield return new XElement(M + "limLow",
                        new XElement(M + "e", OmmlRun(lim.FunctionName, plain: true)),
                        new XElement(M + "lim", ToOmmlElements(lim.Subscript)));
                }
                yield break;

            case MathAccent acc when acc.IsOverline:
                yield return new XElement(M + "bar",
                    new XElement(M + "barPr",
                        new XElement(M + "pos", new XAttribute(M + "val", acc.IsBarBelow ? "bot" : "top"))),
                    new XElement(M + "e", ToOmmlElements(acc.Body)));
                yield break;

            case MathAccent acc:
                yield return new XElement(M + "acc",
                    new XElement(M + "accPr",
                        new XElement(M + "chr", new XAttribute(M + "val", acc.AccentChar))),
                    new XElement(M + "e", ToOmmlElements(acc.Body)));
                yield break;

            case MathDelimited del:
                yield return new XElement(M + "d",
                    new XElement(M + "dPr",
                        new XElement(M + "begChr", new XAttribute(M + "val", del.LeftDelim)),
                        new XElement(M + "endChr", new XAttribute(M + "val", del.RightDelim))),
                    new XElement(M + "e", ToOmmlElements(del.Body)));
                yield break;

            case MathMatrix mat:
                var (ld, rd) = mat.Environment switch
                {
                    "bmatrix" => ("[", "]"),
                    "pmatrix" => ("(", ")"),
                    "vmatrix" => ("|", "|"),
                    "Bmatrix" => ("{", "}"),
                    "Vmatrix" => ("‖", "‖"),
                    "cases" => ("{", ""),
                    _ => ("", ""),
                };
                var mEl = new XElement(M + "m",
                    mat.Rows.Select(row => new XElement(M + "mr",
                        row.Select(cell => new XElement(M + "e", ToOmmlElements(cell))))));
                if (ld.Length > 0 || rd.Length > 0)
                {
                    yield return new XElement(M + "d",
                        new XElement(M + "dPr",
                            new XElement(M + "begChr", new XAttribute(M + "val", ld)),
                            new XElement(M + "endChr", new XAttribute(M + "val", rd))),
                        new XElement(M + "e", mEl));
                }
                else
                {
                    yield return mEl;
                }
                yield break;
        }
    }

    private static XElement OmmlRun(string text, bool plain)
    {
        var r = new XElement(M + "r");
        if (plain)
            r.Add(new XElement(M + "rPr", new XElement(M + "sty", new XAttribute(M + "val", "p"))));
        r.Add(new XElement(M + "t", text));
        return r;
    }
    #endregion

    #region MathML Writer
    private static IEnumerable<XElement> ToMathMlElements(MathNode node)
    {
        switch (node)
        {
            case MathRow row:
                yield return new XElement(MathMlNs + "mrow", row.Items.SelectMany(ToMathMlElements));
                yield break;

            case MathIdent id:
                yield return new XElement(MathMlNs + "mi", id.Text);
                yield break;

            case MathNumber num:
                yield return new XElement(MathMlNs + "mn", num.Text);
                yield break;

            case MathOp op:
                yield return new XElement(MathMlNs + "mo", op.Text);
                yield break;

            case MathText txt:
                yield return new XElement(MathMlNs + "mtext", txt.Text);
                yield break;

            case MathFraction frac:
                yield return new XElement(MathMlNs + "mfrac",
                    frac.ShowBar ? null : new XAttribute("linethickness", "0"),
                    SingleMathMl(frac.Numerator),
                    SingleMathMl(frac.Denominator));
                yield break;

            case MathSqrt sqrt when sqrt.Index is null:
                yield return new XElement(MathMlNs + "msqrt", SingleMathMl(sqrt.Radicand));
                yield break;

            case MathSqrt sqrt:
                yield return new XElement(MathMlNs + "mroot", SingleMathMl(sqrt.Radicand), SingleMathMl(sqrt.Index!));
                yield break;

            case MathScript scr when scr.Subscript is not null && scr.Superscript is not null:
                yield return new XElement(MathMlNs + "msubsup", SingleMathMl(scr.Base), SingleMathMl(scr.Subscript), SingleMathMl(scr.Superscript));
                yield break;

            case MathScript scr when scr.Subscript is not null:
                yield return new XElement(MathMlNs + "msub", SingleMathMl(scr.Base), SingleMathMl(scr.Subscript));
                yield break;

            case MathScript scr when scr.Superscript is not null:
                yield return new XElement(MathMlNs + "msup", SingleMathMl(scr.Base), SingleMathMl(scr.Superscript));
                yield break;

            case MathScript scr:
                yield return SingleMathMl(scr.Base);
                yield break;

            case MathNary nary:
            {
                var opEl = new XElement(MathMlNs + "mo", new XAttribute("largeop", "true"), nary.Operator);
                XElement head = (nary.Subscript, nary.Superscript) switch
                {
                    (not null, not null) => new XElement(MathMlNs + "munderover", opEl, SingleMathMl(nary.Subscript), SingleMathMl(nary.Superscript)),
                    (not null, null) => new XElement(MathMlNs + "munder", opEl, SingleMathMl(nary.Subscript)),
                    (null, not null) => new XElement(MathMlNs + "mover", opEl, SingleMathMl(nary.Superscript)),
                    _ => opEl,
                };
                yield return new XElement(MathMlNs + "mrow", head, SingleMathMl(nary.Body));
                yield break;
            }

            case MathLimit lim:
                if (lim.Subscript is null)
                    yield return new XElement(MathMlNs + "mi", new XAttribute("mathvariant", "normal"), lim.FunctionName);
                else
                    yield return new XElement(MathMlNs + "munder",
                        new XElement(MathMlNs + "mi", new XAttribute("mathvariant", "normal"), lim.FunctionName),
                        SingleMathMl(lim.Subscript));
                yield break;

            case MathAccent acc when acc.IsBarBelow:
                yield return new XElement(MathMlNs + "munder", SingleMathMl(acc.Body), new XElement(MathMlNs + "mo", "_"));
                yield break;

            case MathAccent acc:
                yield return new XElement(MathMlNs + "mover", SingleMathMl(acc.Body), new XElement(MathMlNs + "mo", acc.AccentChar));
                yield break;

            case MathDelimited del:
                yield return new XElement(MathMlNs + "mrow",
                    string.IsNullOrEmpty(del.LeftDelim) ? null : new XElement(MathMlNs + "mo", del.LeftDelim),
                    SingleMathMl(del.Body),
                    string.IsNullOrEmpty(del.RightDelim) ? null : new XElement(MathMlNs + "mo", del.RightDelim));
                yield break;

            case MathMatrix mat:
            {
                var (ld, rd) = mat.Environment switch
                {
                    "bmatrix" => ("[", "]"),
                    "pmatrix" => ("(", ")"),
                    "vmatrix" => ("|", "|"),
                    "Bmatrix" => ("{", "}"),
                    "Vmatrix" => ("‖", "‖"),
                    "cases" => ("{", ""),
                    _ => ("", ""),
                };
                var tbl = new XElement(MathMlNs + "mtable",
                    mat.Rows.Select(row => new XElement(MathMlNs + "mtr",
                        row.Select(cell => new XElement(MathMlNs + "mtd", SingleMathMl(cell))))));
                yield return new XElement(MathMlNs + "mrow",
                    string.IsNullOrEmpty(ld) ? null : new XElement(MathMlNs + "mo", ld),
                    tbl,
                    string.IsNullOrEmpty(rd) ? null : new XElement(MathMlNs + "mo", rd));
                yield break;
            }
        }
    }

    private static XElement SingleMathMl(MathNode node)
    {
        var els = ToMathMlElements(node).ToArray();
        return els.Length == 1 ? els[0] : new XElement(MathMlNs + "mrow", els);
    }
    #endregion

    #region OMML Reader (OMML -> LaTeX)
    private static string OmmlElementToLatex(XElement el)
    {
        var name = el.Name.LocalName;
        switch (name)
        {
            case "oMath":
            case "e":
            case "num":
            case "den":
            case "sub":
            case "sup":
            case "deg":
            case "lim":
                return string.Concat(el.Elements().Select(OmmlElementToLatex));

            case "r":
            {
                var text = string.Concat(el.Elements(M + "t").Select(t => t.Value));
                var sty = (string?)el.Element(M + "rPr")?.Element(M + "sty")?.Attribute(M + "val");
                if (string.Equals(sty, "p", StringComparison.OrdinalIgnoreCase) && !LimitOperators.Contains(text))
                {
                    return text.Length > 0 ? $@"\text{{{text}}}" : "";
                }
                return ConvertRunTextToLatex(text);
            }

            case "f":
            {
                var fType = (string?)el.Element(M + "fPr")?.Element(M + "type")?.Attribute(M + "val");
                var num = OmmlElementToLatex(el.Element(M + "num") ?? new XElement("empty")).Trim();
                var den = OmmlElementToLatex(el.Element(M + "den") ?? new XElement("empty")).Trim();
                return string.Equals(fType, "noBar", StringComparison.OrdinalIgnoreCase)
                    ? $@"\binom{{{num}}}{{{den}}}"
                    : $@"\frac{{{num}}}{{{den}}}";
            }

            case "rad":
            {
                var degHide = (string?)el.Element(M + "radPr")?.Element(M + "degHide")?.Attribute(M + "val");
                var deg = OmmlElementToLatex(el.Element(M + "deg") ?? new XElement("empty")).Trim();
                var body = OmmlElementToLatex(el.Element(M + "e") ?? new XElement("empty")).Trim();
                return degHide != "1" && deg.Length > 0
                    ? $@"\sqrt[{deg}]{{{body}}}"
                    : $@"\sqrt{{{body}}}";
            }

            case "sSub":
            {
                var b = OmmlElementToLatex(el.Element(M + "e") ?? new XElement("empty")).Trim();
                var s = OmmlElementToLatex(el.Element(M + "sub") ?? new XElement("empty")).Trim();
                return $@"{WrapScriptArg(b)}_{{{s}}}";
            }

            case "sSup":
            {
                var b = OmmlElementToLatex(el.Element(M + "e") ?? new XElement("empty")).Trim();
                var s = OmmlElementToLatex(el.Element(M + "sup") ?? new XElement("empty")).Trim();
                return $@"{WrapScriptArg(b)}^{{{s}}}";
            }

            case "sSubSup":
            {
                var b = OmmlElementToLatex(el.Element(M + "e") ?? new XElement("empty")).Trim();
                var sub = OmmlElementToLatex(el.Element(M + "sub") ?? new XElement("empty")).Trim();
                var sup = OmmlElementToLatex(el.Element(M + "sup") ?? new XElement("empty")).Trim();
                return $@"{WrapScriptArg(b)}_{{{sub}}}^{{{sup}}}";
            }

            case "nary":
            {
                var chr = (string?)el.Element(M + "naryPr")?.Element(M + "chr")?.Attribute(M + "val") ?? "∫";
                var opCmd = ReverseSymbols.TryGetValue(chr, out var cmd) ? cmd : chr;
                var subHide = (string?)el.Element(M + "naryPr")?.Element(M + "subHide")?.Attribute(M + "val") == "1";
                var supHide = (string?)el.Element(M + "naryPr")?.Element(M + "supHide")?.Attribute(M + "val") == "1";
                var sub = subHide ? "" : OmmlElementToLatex(el.Element(M + "sub") ?? new XElement("empty")).Trim();
                var sup = supHide ? "" : OmmlElementToLatex(el.Element(M + "sup") ?? new XElement("empty")).Trim();
                var body = OmmlElementToLatex(el.Element(M + "e") ?? new XElement("empty")).Trim();
                var sb = new StringBuilder(opCmd);
                if (sub.Length > 0) sb.Append("_{").Append(sub).Append('}');
                if (sup.Length > 0) sb.Append("^{").Append(sup).Append('}');
                if (body.Length > 0) sb.Append(' ').Append(body);
                return sb.ToString();
            }

            case "limLow":
            {
                var e = OmmlElementToLatex(el.Element(M + "e") ?? new XElement("empty")).Trim();
                var lim = OmmlElementToLatex(el.Element(M + "lim") ?? new XElement("empty")).Trim();
                var fn = e.StartsWith('\\') ? e : $@"\{e}";
                return $@"{fn}_{{{lim}}}";
            }

            case "acc":
            {
                var chr = (string?)el.Element(M + "accPr")?.Element(M + "chr")?.Attribute(M + "val") ?? "^";
                var body = OmmlElementToLatex(el.Element(M + "e") ?? new XElement("empty")).Trim();
                var cmd = chr switch { "^" => @"\hat", "~" => @"\tilde", "→" => @"\vec", "˙" => @"\dot", "¨" => @"\ddot", _ => @"\bar" };
                return $@"{cmd}{{{body}}}";
            }

            case "bar":
            {
                var posAttr = (string?)el.Element(M + "barPr")?.Element(M + "pos")?.Attribute(M + "val");
                var body = OmmlElementToLatex(el.Element(M + "e") ?? new XElement("empty")).Trim();
                return posAttr == "bot" ? $@"\underline{{{body}}}" : $@"\overline{{{body}}}";
            }

            case "d":
            {
                var beg = (string?)el.Element(M + "dPr")?.Element(M + "begChr")?.Attribute(M + "val") ?? "(";
                var end = (string?)el.Element(M + "dPr")?.Element(M + "endChr")?.Attribute(M + "val") ?? ")";
                var innerMatrix = el.Element(M + "e")?.Element(M + "m");
                if (innerMatrix is not null)
                {
                    var env = (beg, end) switch
                    {
                        ("[", "]") => "bmatrix",
                        ("(", ")") => "pmatrix",
                        ("|", "|") => "vmatrix",
                        ("{", "") => "cases",
                        ("{", "}") => "Bmatrix",
                        ("‖", "‖") => "Vmatrix",
                        _ => "matrix",
                    };
                    return MatrixOmmlToLatex(innerMatrix, env);
                }
                var body = string.Join(", ", el.Elements(M + "e").Select(OmmlElementToLatex));
                return $@"\left{(beg.Length == 0 ? "." : beg)} {body} \right{(end.Length == 0 ? "." : end)}";
            }

            case "m":
                return MatrixOmmlToLatex(el, "matrix");

            default:
                return string.Concat(el.Elements().Select(OmmlElementToLatex));
        }
    }

    private static string MatrixOmmlToLatex(XElement mEl, string env)
    {
        var rows = mEl.Elements(M + "mr")
            .Select(r => string.Join(" & ", r.Elements(M + "e").Select(e => OmmlElementToLatex(e).Trim())));
        return $@"\begin{{{env}}} {string.Join(@" \\ ", rows)} \end{{{env}}}";
    }

    private static string ConvertRunTextToLatex(string text)
    {
        if (string.IsNullOrEmpty(text)) return "";
        var sb = new StringBuilder(text.Length);
        foreach (var ch in text)
        {
            if (ReverseSymbols.TryGetValue(ch.ToString(), out var cmd))
            {
                sb.Append(cmd).Append(' ');
            }
            else if (ch == '−')
            {
                sb.Append('-');
            }
            else
            {
                sb.Append(ch);
            }
        }
        return sb.ToString();
    }

    private static string WrapScriptArg(string baseExpr) =>
        baseExpr.Length <= 1 || (baseExpr.StartsWith('{') && baseExpr.EndsWith('}')) ? baseExpr : $"{{{baseExpr}}}";
    #endregion
}
