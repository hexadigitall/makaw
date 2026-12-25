using System.Text;
using System.Text.RegularExpressions;

namespace Makaw.Desktop.Platform;

internal sealed record MathSymbolEntry(string Symbol, string Latex, string Label);

internal sealed record MathSymbolCategory(string Name, IReadOnlyList<MathSymbolEntry> Entries);

/// <summary>
/// Pure-C# LaTeX math-to-Unicode renderer and categorized symbol catalog
/// used across Docs Studio, Slides Studio, and the LaTeX Workbench.
/// </summary>
internal static class LatexMathRenderer
{
    internal static IReadOnlyList<MathSymbolCategory> SymbolCatalog { get; } =
    [
        new("Greek", [
            new("α", @"\alpha", "Alpha"),
            new("β", @"\beta", "Beta"),
            new("γ", @"\gamma", "Gamma"),
            new("δ", @"\delta", "Delta"),
            new("ε", @"\epsilon", "Epsilon"),
            new("ζ", @"\zeta", "Zeta"),
            new("η", @"\eta", "Eta"),
            new("θ", @"\theta", "Theta"),
            new("λ", @"\lambda", "Lambda"),
            new("μ", @"\mu", "Mu"),
            new("π", @"\pi", "Pi"),
            new("ρ", @"\rho", "Rho"),
            new("σ", @"\sigma", "Sigma"),
            new("τ", @"\tau", "Tau"),
            new("φ", @"\phi", "Phi"),
            new("ψ", @"\psi", "Psi"),
            new("ω", @"\omega", "Omega"),
            new("Γ", @"\Gamma", "Capital Gamma"),
            new("Δ", @"\Delta", "Capital Delta"),
            new("Θ", @"\Theta", "Capital Theta"),
            new("Λ", @"\Lambda", "Capital Lambda"),
            new("Σ", @"\Sigma", "Capital Sigma"),
            new("Φ", @"\Phi", "Capital Phi"),
            new("Ψ", @"\Psi", "Capital Psi"),
            new("Ω", @"\Omega", "Capital Omega"),
        ]),
        new("Operators", [
            new("±", @"\pm", "Plus-minus"),
            new("∓", @"\mp", "Minus-plus"),
            new("×", @"\times", "Times"),
            new("÷", @"\div", "Divide"),
            new("·", @"\cdot", "Dot product"),
            new("≠", @"\neq", "Not equal"),
            new("≤", @"\leq", "Less or equal"),
            new("≥", @"\geq", "Greater or equal"),
            new("≈", @"\approx", "Approximately"),
            new("≡", @"\equiv", "Identical"),
            new("∝", @"\propto", "Proportional"),
            new("∞", @"\infty", "Infinity"),
            new("√", @"\sqrt{}", "Square root"),
            new("°", @"^\circ", "Degree"),
        ]),
        new("Calculus & Sets", [
            new("∑", @"\sum_{i=1}^{n}", "Summation"),
            new("∏", @"\prod_{i=1}^{n}", "Product"),
            new("∫", @"\int_{a}^{b}", "Integral"),
            new("∬", @"\iint", "Double integral"),
            new("∮", @"\oint", "Contour integral"),
            new("∂", @"\partial", "Partial derivative"),
            new("∇", @"\nabla", "Nabla / Gradient"),
            new("∈", @"\in", "Element of"),
            new("∉", @"\notin", "Not element of"),
            new("⊂", @"\subset", "Subset"),
            new("⊆", @"\subseteq", "Subset or equal"),
            new("∪", @"\cup", "Union"),
            new("∩", @"\cap", "Intersection"),
            new("∅", @"\emptyset", "Empty set"),
            new("ℝ", @"\mathbb{R}", "Real numbers"),
            new("ℕ", @"\mathbb{N}", "Natural numbers"),
            new("ℤ", @"\mathbb{Z}", "Integers"),
            new("ℂ", @"\mathbb{C}", "Complex numbers"),
        ]),
        new("Arrows & Logic", [
            new("→", @"\rightarrow", "Right arrow"),
            new("←", @"\leftarrow", "Left arrow"),
            new("↔", @"\leftrightarrow", "Bidirectional"),
            new("⇒", @"\Rightarrow", "Implies"),
            new("⇐", @"\Leftarrow", "Implied by"),
            new("⇔", @"\Leftrightarrow", "If and only if"),
            new("↦", @"\mapsto", "Maps to"),
            new("∀", @"\forall", "For all"),
            new("∃", @"\exists", "There exists"),
            new("¬", @"\neg", "Logical not"),
            new("∧", @"\land", "Logical and"),
            new("∨", @"\lor", "Logical or"),
            new("∴", @"\therefore", "Therefore"),
            new("∎", @"\blacksquare", "QED"),
        ]),
        new("Chemistry & Physics", [
            new("⇌", @"\rightleftharpoons", "Equilibrium"),
            new("→", @"\to", "Yields"),
            new("↑", @"\uparrow", "Gas evolved"),
            new("↓", @"\downarrow", "Precipitate"),
            new("ℏ", @"\hbar", "Reduced Planck"),
            new("°", @"^\circ", "Degrees"),
            new("℃", @"\text{°C}", "Celsius"),
            new("Å", @"\text{Å}", "Angstrom"),
            new("Ω", @"\Omega", "Ohm"),
            new("µ", @"\mu", "Micro"),
            new("∆", @"\Delta", "Delta change"),
            new("H₂O", @"\ce{H2O}", "Water"),
            new("CO₂", @"\ce{CO2}", "Carbon dioxide"),
            new("SO₄²⁻", @"\ce{SO4^2-}", "Sulfate ion"),
        ]),
        new("Accented Latin", [
            new("á", @"á", "a acute"),
            new("à", @"à", "a grave"),
            new("â", @"â", "a circumflex"),
            new("ä", @"ä", "a umlaut"),
            new("ã", @"ã", "a tilde"),
            new("å", @"å", "a ring"),
            new("é", @"é", "e acute"),
            new("è", @"è", "e grave"),
            new("ê", @"ê", "e circumflex"),
            new("ë", @"ë", "e umlaut"),
            new("í", @"í", "i acute"),
            new("ñ", @"ñ", "n tilde"),
            new("ó", @"ó", "o acute"),
            new("ö", @"ö", "o umlaut"),
            new("ø", @"ø", "o slash"),
            new("ú", @"ú", "u acute"),
            new("ü", @"ü", "u umlaut"),
            new("ç", @"ç", "c cedilla"),
            new("ß", @"ß", "Sharp s"),
        ]),
        new("IPA Phonetics", [
            new("ə", @"ə", "Schwa"),
            new("ʃ", @"ʃ", "Voiceless postalveolar"),
            new("ʒ", @"ʒ", "Voiced postalveolar"),
            new("θ", @"θ", "Voiceless dental"),
            new("ð", @"ð", "Voiced dental"),
            new("ŋ", @"ŋ", "Velar nasal"),
            new("ɲ", @"ɲ", "Palatal nasal"),
            new("ɾ", @"ɾ", "Alveolar tap"),
            new("ʔ", @"ʔ", "Glottal stop"),
            new("ˈ", @"ˈ", "Primary stress"),
            new("ˌ", @"ˌ", "Secondary stress"),
            new("ː", @"ː", "Long vowel"),
            new("æ", @"æ", "Near-open front"),
            new("ɑ", @"ɑ", "Open back"),
            new("ɔ", @"ɔ", "Open-mid back"),
            new("ʊ", @"ʊ", "Near-close back"),
        ]),
        new("Typography & Currency", [
            new("—", @"—", "Em dash"),
            new("–", @"–", "En dash"),
            new("…", @"\ldots", "Ellipsis"),
            new("§", @"§", "Section sign"),
            new("¶", @"¶", "Pilcrow"),
            new("†", @"\dagger", "Dagger"),
            new("‡", @"\ddagger", "Double dagger"),
            new("©", @"©", "Copyright"),
            new("®", @"®", "Registered"),
            new("™", @"™", "Trademark"),
            new("$", @"\$", "Dollar"),
            new("€", @"€", "Euro"),
            new("£", @"£", "Pound"),
            new("¥", @"¥", "Yen"),
            new("₦", @"₦", "Naira"),
            new("₹", @"₹", "Rupee"),
            new("‰", @"‰", "Per mille"),
            new("′", @"'", "Prime"),
        ]),
    ];

    internal static IReadOnlyList<(string Category, MathSymbolEntry Entry)> SearchSymbols(string query)
    {
        var q = (query ?? "").Trim();
        var results = new List<(string Category, MathSymbolEntry Entry)>();
        foreach (var cat in SymbolCatalog)
        {
            foreach (var item in cat.Entries)
            {
                if (q.Length == 0 ||
                    cat.Name.Contains(q, StringComparison.OrdinalIgnoreCase) ||
                    item.Label.Contains(q, StringComparison.OrdinalIgnoreCase) ||
                    item.Symbol.Contains(q, StringComparison.OrdinalIgnoreCase) ||
                    item.Latex.Contains(q, StringComparison.OrdinalIgnoreCase))
                {
                    results.Add((cat.Name, item));
                }
            }
        }
        return results;
    }

    private static readonly Dictionary<string, string> CommandMap = new(StringComparer.Ordinal)
    {
        ["alpha"] = "α", ["beta"] = "β", ["gamma"] = "γ", ["delta"] = "δ", ["epsilon"] = "ε", ["varepsilon"] = "ε",
        ["zeta"] = "ζ", ["eta"] = "η", ["theta"] = "θ", ["vartheta"] = "ϑ", ["iota"] = "ι", ["kappa"] = "κ",
        ["lambda"] = "λ", ["mu"] = "μ", ["nu"] = "ν", ["xi"] = "ξ", ["pi"] = "π", ["varpi"] = "ϖ",
        ["rho"] = "ρ", ["sigma"] = "σ", ["tau"] = "τ", ["upsilon"] = "υ", ["phi"] = "φ", ["varphi"] = "ϕ",
        ["chi"] = "χ", ["psi"] = "ψ", ["omega"] = "ω",
        ["Gamma"] = "Γ", ["Delta"] = "Δ", ["Theta"] = "Θ", ["Lambda"] = "Λ", ["Xi"] = "Ξ", ["Pi"] = "Π",
        ["Sigma"] = "Σ", ["Upsilon"] = "Υ", ["Phi"] = "Φ", ["Psi"] = "Ψ", ["Omega"] = "Ω",
        ["sum"] = "∑", ["prod"] = "∏", ["coprod"] = "∐", ["int"] = "∫", ["iint"] = "∬", ["iiint"] = "∭", ["oint"] = "∮",
        ["partial"] = "∂", ["nabla"] = "∇", ["infty"] = "∞", ["pm"] = "±", ["mp"] = "∓",
        ["times"] = "×", ["div"] = "÷", ["cdot"] = "·", ["ast"] = "∗", ["star"] = "⋆", ["circ"] = "∘", ["bullet"] = "•",
        ["leq"] = "≤", ["le"] = "≤", ["geq"] = "≥", ["ge"] = "≥", ["neq"] = "≠", ["ne"] = "≠",
        ["approx"] = "≈", ["equiv"] = "≡", ["cong"] = "≅", ["sim"] = "∼", ["simeq"] = "≃", ["propto"] = "∝",
        ["ll"] = "≪", ["gg"] = "≫", ["in"] = "∈", ["notin"] = "∉", ["ni"] = "∋",
        ["subset"] = "⊂", ["subseteq"] = "⊆", ["supset"] = "⊃", ["supseteq"] = "⊇",
        ["cup"] = "∪", ["cap"] = "∩", ["setminus"] = "∖", ["emptyset"] = "∅", ["varnothing"] = "∅",
        ["forall"] = "∀", ["exists"] = "∃", ["nexists"] = "∄", ["neg"] = "¬", ["lnot"] = "¬",
        ["land"] = "∧", ["wedge"] = "∧", ["lor"] = "∨", ["vee"] = "∨",
        ["oplus"] = "⊕", ["otimes"] = "⊗", ["perp"] = "⊥", ["parallel"] = "∥", ["angle"] = "∠",
        ["rightarrow"] = "→", ["to"] = "→", ["leftarrow"] = "←", ["gets"] = "←", ["leftrightarrow"] = "↔",
        ["Rightarrow"] = "⇒", ["implies"] = "⇒", ["Leftarrow"] = "⇐", ["Leftrightarrow"] = "⇔", ["iff"] = "⇔",
        ["mapsto"] = "↦", ["uparrow"] = "↑", ["downarrow"] = "↓",
        ["ldots"] = "…", ["cdots"] = "⋯", ["vdots"] = "⋮", ["ddots"] = "⋱", ["dots"] = "…",
        ["therefore"] = "∴", ["because"] = "∵", ["qed"] = "∎", ["blacksquare"] = "∎", ["square"] = "□",
        ["prime"] = "′", ["degree"] = "°", ["hbar"] = "ℏ", ["ell"] = "ℓ", ["aleph"] = "ℵ", ["Re"] = "ℜ", ["Im"] = "ℑ",
        ["sin"] = "sin", ["cos"] = "cos", ["tan"] = "tan", ["cot"] = "cot", ["sec"] = "sec", ["csc"] = "csc",
        ["arcsin"] = "arcsin", ["arccos"] = "arccos", ["arctan"] = "arctan", ["sinh"] = "sinh", ["cosh"] = "cosh", ["tanh"] = "tanh",
        ["log"] = "log", ["ln"] = "ln", ["exp"] = "exp", ["lim"] = "lim", ["sup"] = "sup", ["inf"] = "inf",
        ["max"] = "max", ["min"] = "min", ["arg"] = "arg", ["det"] = "det", ["dim"] = "dim", ["gcd"] = "gcd",
        ["quad"] = "  ", ["qquad"] = "    ", [","] = " ", [";"] = " ", [":"] = " ", ["!"] = "", [" "] = " ",
        ["{"] = "{", ["}"] = "}", ["%"] = "%", ["&"] = "&", ["$"] = "$", ["#"] = "#", ["_"] = "_",
    };

    private static readonly Dictionary<char, char> Superscripts = new()
    {
        ['0'] = '⁰', ['1'] = '¹', ['2'] = '²', ['3'] = '³', ['4'] = '⁴', ['5'] = '⁵', ['6'] = '⁶', ['7'] = '⁷', ['8'] = '⁸', ['9'] = '⁹',
        ['+'] = '⁺', ['-'] = '⁻', ['='] = '⁼', ['('] = '⁽', [')'] = '⁾',
        ['a'] = 'ᵃ', ['b'] = 'ᵇ', ['c'] = 'ᶜ', ['d'] = 'ᵈ', ['e'] = 'ᵉ', ['f'] = 'ᶠ', ['g'] = 'ᵍ', ['h'] = 'ʰ',
        ['i'] = 'ⁱ', ['j'] = 'ʲ', ['k'] = 'ᵏ', ['l'] = 'ˡ', ['m'] = 'ᵐ', ['n'] = 'ⁿ', ['o'] = 'ᵒ', ['p'] = 'ᵖ',
        ['r'] = 'ʳ', ['s'] = 'ˢ', ['t'] = 'ᵗ', ['u'] = 'ᵘ', ['v'] = 'ᵛ', ['w'] = 'ʷ', ['x'] = 'ˣ', ['y'] = 'ʸ', ['z'] = 'ᶻ',
        ['T'] = 'ᵀ', ['*'] = '⁎',
    };

    private static readonly Dictionary<char, char> Subscripts = new()
    {
        ['0'] = '₀', ['1'] = '₁', ['2'] = '₂', ['3'] = '₃', ['4'] = '₄', ['5'] = '₅', ['6'] = '₆', ['7'] = '₇', ['8'] = '₈', ['9'] = '₉',
        ['+'] = '₊', ['-'] = '₋', ['='] = '₌', ['('] = '₍', [')'] = '₎',
        ['a'] = 'ₐ', ['e'] = 'ₑ', ['h'] = 'ₕ', ['i'] = 'ᵢ', ['j'] = 'ⱼ', ['k'] = 'ₖ', ['l'] = 'ₗ', ['m'] = 'ₘ',
        ['n'] = 'ₙ', ['o'] = 'ₒ', ['p'] = 'ₚ', ['r'] = 'ᵣ', ['s'] = 'ₛ', ['t'] = 'ₜ', ['u'] = 'ᵤ', ['v'] = 'ᵥ', ['x'] = 'ₓ',
    };

    private static readonly Dictionary<char, string> BlackboardBold = new()
    {
        ['R'] = "ℝ", ['N'] = "ℕ", ['Z'] = "ℤ", ['Q'] = "ℚ", ['C'] = "ℂ", ['P'] = "ℙ", ['E'] = "𝔼", ['F'] = "𝔽", ['H'] = "ℍ",
    };

    private static readonly Regex InlineMathRegex = new(@"\$(.+?)\$", RegexOptions.Singleline | RegexOptions.Compiled);

    internal static string RenderInlineTextWithMath(string input)
    {
        if (string.IsNullOrEmpty(input) || !input.Contains('$')) return input;
        return InlineMathRegex.Replace(input, m => RenderMathToUnicode(m.Groups[1].Value));
    }

    internal static string RenderMathToUnicode(string latex)
    {
        if (string.IsNullOrWhiteSpace(latex)) return "";
        var src = latex.Trim();
        // Strip surrounding $ / $$ / \[ \] if passed directly.
        if (src.StartsWith("$$", StringComparison.Ordinal) && src.EndsWith("$$", StringComparison.Ordinal) && src.Length >= 4)
            src = src[2..^2].Trim();
        else if (src.StartsWith('$') && src.EndsWith('$') && src.Length >= 2)
            src = src[1..^1].Trim();
        else if (src.StartsWith(@"\[", StringComparison.Ordinal) && src.EndsWith(@"\]", StringComparison.Ordinal) && src.Length >= 4)
            src = src[2..^2].Trim();

        var pos = 0;
        var rendered = ParseSpan(src, ref pos, stopAtCloseBrace: false);
        return Regex.Replace(rendered, @"[ \t]+", " ").Trim();
    }

    private static string ParseSpan(string s, ref int pos, bool stopAtCloseBrace)
    {
        var sb = new StringBuilder();
        while (pos < s.Length)
        {
            var ch = s[pos];
            if (stopAtCloseBrace && ch == '}')
            {
                pos++;
                return sb.ToString();
            }

            if (ch == '{')
            {
                pos++;
                sb.Append(ParseSpan(s, ref pos, stopAtCloseBrace: true));
                continue;
            }

            if (ch == '\\')
            {
                sb.Append(ParseCommand(s, ref pos));
                continue;
            }

            if (ch == '^' || ch == '_')
            {
                var isSup = ch == '^';
                pos++;
                while (pos < s.Length && char.IsWhiteSpace(s[pos])) pos++;
                var arg = ReadSingleArg(s, ref pos);
                var renderedArg = RenderMathToUnicode(arg);
                sb.Append(FormatScript(renderedArg, isSup));
                continue;
            }

            if (ch is '\r' or '\n')
            {
                sb.Append(' ');
                pos++;
                continue;
            }

            if (ch == '&')
            {
                sb.Append("  ");
                pos++;
                continue;
            }

            sb.Append(ch);
            pos++;
        }
        return sb.ToString();
    }

    private static string ParseCommand(string s, ref int pos)
    {
        pos++; // skip '\'
        if (pos >= s.Length) return "";

        if (s[pos] == '\\')
        {
            pos++;
            return "\n";
        }

        if (!char.IsLetter(s[pos]))
        {
            var single = s[pos].ToString();
            pos++;
            return CommandMap.TryGetValue(single, out var mapped) ? mapped : single;
        }

        var start = pos;
        while (pos < s.Length && char.IsLetter(s[pos])) pos++;
        var name = s[start..pos];

        if (name is "left" or "right" or "big" or "Big" or "bigg" or "Bigg" or "displaystyle" or "textstyle")
        {
            return "";
        }

        if (name is "frac" or "dfrac" or "tfrac")
        {
            var num = RenderMathToUnicode(ReadRequiredGroup(s, ref pos));
            var den = RenderMathToUnicode(ReadRequiredGroup(s, ref pos));
            var numFmt = NeedsParens(num) ? $"({num})" : num;
            var denFmt = NeedsParens(den) ? $"({den})" : den;
            return $"{numFmt}/{denFmt}";
        }

        if (name == "binom")
        {
            var n = RenderMathToUnicode(ReadRequiredGroup(s, ref pos));
            var k = RenderMathToUnicode(ReadRequiredGroup(s, ref pos));
            return $"C({n}, {k})";
        }

        if (name == "sqrt")
        {
            var rootIdx = "";
            SkipSpaces(s, ref pos);
            if (pos < s.Length && s[pos] == '[')
            {
                pos++;
                var endBracket = s.IndexOf(']', pos);
                if (endBracket >= 0)
                {
                    rootIdx = FormatScript(RenderMathToUnicode(s[pos..endBracket]), isSup: true);
                    pos = endBracket + 1;
                }
            }
            var inner = RenderMathToUnicode(ReadRequiredGroup(s, ref pos));
            return inner.Length <= 1 ? $"{rootIdx}√{inner}" : $"{rootIdx}√({inner})";
        }

        if (name == "mathbb")
        {
            var arg = ReadRequiredGroup(s, ref pos).Trim();
            if (arg.Length == 1 && BlackboardBold.TryGetValue(arg[0], out var bb)) return bb;
            return arg;
        }

        if (name is "text" or "mathrm" or "mathbf" or "mathit" or "mathsf" or "mathcal" or "operatorname" or "boldsymbol")
        {
            return RenderMathToUnicode(ReadRequiredGroup(s, ref pos));
        }

        if (name is "hat" or "bar" or "vec" or "tilde" or "overline" or "dot")
        {
            var inner = RenderMathToUnicode(ReadRequiredGroup(s, ref pos));
            var suffix = name switch
            {
                "hat" => "\u0302",
                "bar" or "overline" => "\u0304",
                "vec" => "\u20D7",
                "tilde" => "\u0303",
                "dot" => "\u0307",
                _ => "",
            };
            return inner.Length == 1 ? inner + suffix : $"{name}({inner})";
        }

        if (name == "begin")
        {
            var env = ReadRequiredGroup(s, ref pos).Trim();
            var endToken = $"\\end{{{env}}}";
            var endIdx = s.IndexOf(endToken, pos, StringComparison.Ordinal);
            if (endIdx >= 0)
            {
                var body = s[pos..endIdx];
                pos = endIdx + endToken.Length;
                return FormatEnvironment(env, body);
            }
            return "";
        }

        if (CommandMap.TryGetValue(name, out var symbol))
        {
            if (pos < s.Length && char.IsLetterOrDigit(s[pos])) return symbol + " ";
            return symbol;
        }

        return name;
    }

    private static string FormatEnvironment(string env, string body)
    {
        var rows = body.Split(@"\\", StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (env is "bmatrix" or "pmatrix" or "vmatrix" or "matrix")
        {
            var (l, r) = env switch
            {
                "bmatrix" => ("[", "]"),
                "pmatrix" => ("(", ")"),
                "vmatrix" => ("|", "|"),
                _ => ("", ""),
            };
            var formattedRows = rows.Select(row =>
                string.Join(", ", row.Split('&').Select(cell => RenderMathToUnicode(cell.Trim()))));
            return $"{l} {string.Join(" ; ", formattedRows)} {r}".Trim();
        }

        if (env is "cases")
        {
            return "{ " + string.Join(" ; ", rows.Select(row =>
                string.Join(" ", row.Split('&').Select(cell => RenderMathToUnicode(cell.Trim()))))) + " }";
        }

        return string.Join("  ", rows.Select(RenderMathToUnicode));
    }

    private static string ReadSingleArg(string s, ref int pos)
    {
        SkipSpaces(s, ref pos);
        if (pos >= s.Length) return "";
        if (s[pos] == '{') return ReadRequiredGroup(s, ref pos);
        if (s[pos] == '\\')
        {
            var p = pos;
            var cmd = ParseCommand(s, ref p);
            pos = p;
            return cmd;
        }
        var ch = s[pos++];
        return ch.ToString();
    }

    private static string ReadRequiredGroup(string s, ref int pos)
    {
        SkipSpaces(s, ref pos);
        if (pos >= s.Length) return "";
        if (s[pos] != '{')
        {
            var ch = s[pos++];
            return ch.ToString();
        }
        pos++; // skip '{'
        var start = pos;
        var depth = 1;
        while (pos < s.Length && depth > 0)
        {
            if (s[pos] == '\\' && pos + 1 < s.Length) { pos += 2; continue; }
            if (s[pos] == '{') depth++;
            else if (s[pos] == '}') depth--;
            pos++;
        }
        var end = depth == 0 ? pos - 1 : pos;
        return end >= start ? s[start..end] : "";
    }

    private static void SkipSpaces(string s, ref int pos)
    {
        while (pos < s.Length && char.IsWhiteSpace(s[pos])) pos++;
    }

    private static bool NeedsParens(string text) =>
        text.Length > 1 && text.Any(c => c is '+' or '-' or ' ' or '/');

    private static string FormatScript(string text, bool isSup)
    {
        if (string.IsNullOrEmpty(text)) return "";
        if (text == "∘") return "°";
        var map = isSup ? Superscripts : Subscripts;
        if (text.All(c => map.ContainsKey(c)))
        {
            var sb = new StringBuilder(text.Length);
            foreach (var c in text) sb.Append(map[c]);
            return sb.ToString();
        }
        return isSup ? $"^({text})" : $"_({text})";
    }
}
