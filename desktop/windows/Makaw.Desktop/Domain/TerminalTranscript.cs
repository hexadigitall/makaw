using System.Text;

namespace Makaw.Desktop.Domain;

// A bounded, append-only *text transcript*, not a VT screen. Cursor moves,
// colors, hyperlinks, clipboard escapes and alternate screen modes have no effect.
internal sealed class TerminalTranscript
{
    internal const int Capacity = 24 * 1024;
    internal const int CommandLimit = 512;
    private enum Mode { Text, Escape, EscapeIntermediate, Csi, Osc, String, OscEscape, StringEscape }
    private readonly StringBuilder _text = new();
    private Mode _mode;
    private bool _cr;
    private char _high;
    private bool _truncated;
    private bool _resync;

    internal string Text => (_truncated ? "[Earlier output omitted]\n" : "") + _text.ToString();

    internal void Clear()
    {
        _text.Clear();
        _mode = Mode.Text;
        _cr = false;
        _high = '\0';
        _truncated = false;
        _resync = false;
    }

    internal static bool IsCommand(string text)
    {
        if (text.Length > CommandLimit || string.IsNullOrWhiteSpace(text)) return false;
        for (var i = 0; i < text.Length; i++)
        {
            if (char.IsControl(text[i]) || char.IsLowSurrogate(text[i])) return false;
            if (char.IsHighSurrogate(text[i]) && (++i >= text.Length || !char.IsLowSurrogate(text[i]))) return false;
        }
        return true;
    }

    internal void Append(string chunk, bool skipped)
    {
        if (skipped)
        {
            _text.Clear();
            _truncated = true;
            // A truncated raw tail might begin inside an OSC/DCS payload. Drop
            // through the next physical newline before resuming the text view.
            _resync = true;
            _mode = Mode.Text;
            _cr = false;
            _high = '\0';
        }
        if (_resync)
        {
            var line = chunk.IndexOf('\n');
            if (line < 0) return;
            chunk = chunk[(line + 1)..];
            _resync = false;
        }
        foreach (var ch in chunk) Parse(ch);
        var excess = _text.Length - Capacity;
        if (excess > 0)
        {
            if (char.IsLowSurrogate(_text[excess])) excess++;
            _text.Remove(0, excess);
            _truncated = true;
        }
    }

    private void Parse(char ch)
    {
        switch (_mode)
        {
            case Mode.Escape:
                _mode = ch switch
                {
                    '[' => Mode.Csi,
                    ']' => Mode.Osc,
                    'P' or '^' or '_' or 'X' => Mode.String,
                    >= ' ' and <= '/' => Mode.EscapeIntermediate,
                    '\x1b' => Mode.Escape,
                    _ => Mode.Text,
                };
                return;
            case Mode.EscapeIntermediate:
                if (ch == '\x1b') _mode = Mode.Escape;
                else if (ch is >= '0' and <= '~') _mode = Mode.Text;
                return;
            case Mode.Csi:
                if (ch == '\x1b') _mode = Mode.Escape;
                else if (ch is >= '@' and <= '~') _mode = Mode.Text;
                return;
            case Mode.Osc:
            case Mode.String:
                if (ch == '\x9c' || (_mode == Mode.Osc && ch == '\a')) _mode = Mode.Text;
                else if (ch == '\x1b') _mode = _mode == Mode.Osc ? Mode.OscEscape : Mode.StringEscape;
                return;
            case Mode.OscEscape:
            case Mode.StringEscape:
                if (ch is '\\' or '\x9c' || (_mode == Mode.OscEscape && ch == '\a')) _mode = Mode.Text;
                else if (ch != '\x1b') _mode = _mode == Mode.OscEscape ? Mode.Osc : Mode.String;
                return;
        }

        if (char.IsHighSurrogate(ch)) { _high = ch; return; }
        if (_high != '\0')
        {
            var high = _high;
            _high = '\0';
            if (char.IsLowSurrogate(ch)) { FlushCr(); _text.Append(high).Append(ch); return; }
        }
        switch (ch)
        {
            case '\x1b': _mode = Mode.Escape; break;
            case '\x9b': _mode = Mode.Csi; break;
            case '\x9d': _mode = Mode.Osc; break;
            case '\x90' or '\x98' or '\x9e' or '\x9f': _mode = Mode.String; break;
            case '\r': _cr = true; break;
            case '\n': _text.Append('\n'); _cr = false; break;
            default:
                if (!char.IsSurrogate(ch) && (!char.IsControl(ch) || ch == '\t'))
                {
                    FlushCr();
                    _text.Append(ch);
                }
                break;
        }
    }

    private void FlushCr()
    {
        if (_cr) _text.Append('\n');
        _cr = false;
    }
}