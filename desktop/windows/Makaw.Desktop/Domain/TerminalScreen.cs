using System.Text;

namespace Makaw.Desktop.Domain;

internal enum TerminalColor
{
    Default,
    Black,
    Red,
    Green,
    Yellow,
    Blue,
    Magenta,
    Cyan,
    White,
    BrightBlack,
    BrightRed,
    BrightGreen,
    BrightYellow,
    BrightBlue,
    BrightMagenta,
    BrightCyan,
    BrightWhite,
}

internal readonly record struct TerminalSpan(int Start, int Length, TerminalColor Foreground);

internal readonly record struct TerminalView(string Text, IReadOnlyList<TerminalSpan> Spans);

internal sealed class TerminalScreen
{
    private const int MaxColumns = 240;
    private const int MaxRows = 400;

    private enum Mode { Text, Escape, EscapeIntermediate, Csi, Osc, String, OscEscape, StringEscape }

    private sealed class Row
    {
        internal readonly char[] Chars;
        internal readonly TerminalColor[] Colors;

        internal Row(int width)
        {
            Chars = new char[width];
            Array.Fill(Chars, ' ');
            Colors = new TerminalColor[width];
        }

        internal void Clear(int from, int to)
        {
            for (var i = from; i <= to && i >= 0 && i < Chars.Length; i++)
            {
                Chars[i] = ' ';
                Colors[i] = TerminalColor.Default;
            }
        }

        internal int LastPainted
        {
            get
            {
                var last = Chars.Length - 1;
                while (last >= 0 && Chars[last] == ' ') last--;
                return last;
            }
        }
    }

    private readonly int _width;
    private readonly List<Row> _rows = [];
    private readonly StringBuilder _parameters = new();
    private int _cursorRow;
    private int _cursorColumn;
    private TerminalColor _foreground = TerminalColor.Default;
    private TerminalColor _background = TerminalColor.Default;
    private Mode _mode;
    private char _highSurrogate;

    internal TerminalScreen(int columns, int rows)
    {
        _width = Math.Clamp(columns, 24, MaxColumns);
        var height = Math.Clamp(rows, 4, MaxRows);
        for (var i = 0; i < height; i++) _rows.Add(new Row(_width));
    }

    internal int Width => _width;

    internal int RowCount => _rows.Count;

    internal int CursorRow => _cursorRow;

    internal int CursorColumn => _cursorColumn;

    internal TerminalColor Foreground => _foreground;

    internal void Append(string chunk, bool skipped)
    {
        if (skipped) Reset();
        foreach (var ch in chunk) Parse(ch);
    }

    internal void Reset()
    {
        _rows.Clear();
        _rows.Add(new Row(_width));
        _cursorRow = _cursorColumn = 0;
        _foreground = _background = TerminalColor.Default;
        _mode = Mode.Text;
        _highSurrogate = '\0';
        _parameters.Clear();
    }

    internal void Clear()
    {
        foreach (var row in _rows) row.Clear(0, _width - 1);
        _cursorRow = _cursorColumn = 0;
        _foreground = _background = TerminalColor.Default;
    }

    internal TerminalView Snapshot()
    {
        var lines = new List<(string Text, TerminalColor[] Colors)>();
        foreach (var row in _rows)
        {
            var last = row.LastPainted;
            if (last < 0) { lines.Add(("", [])); continue; }
            var chars = new char[last + 1];
            var colors = new TerminalColor[last + 1];
            Array.Copy(row.Chars, chars, chars.Length);
            Array.Copy(row.Colors, colors, colors.Length);
            lines.Add((new string(chars), colors));
        }
        while (lines.Count > 0 && lines[^1].Text.Length == 0) lines.RemoveAt(lines.Count - 1);
        var first = 0;
        while (first < lines.Count && lines[first].Text.Length == 0) first++;

        var text = new StringBuilder();
        var spans = new List<TerminalSpan>();
        TerminalColor current = TerminalColor.Default;
        var spanStart = 0;

        void Flush(int length)
        {
            if (current != TerminalColor.Default && length > spanStart)
                spans.Add(new TerminalSpan(spanStart, length - spanStart, current));
        }

        for (var line = first; line < lines.Count; line++)
        {
            if (line > first)
            {
                Flush(text.Length);
                text.Append('\n');
                spanStart = text.Length;
                current = TerminalColor.Default;
            }
            var (content, colors) = lines[line];
            for (var i = 0; i < content.Length; i++)
            {
                var color = colors[i];
                if (color != current)
                {
                    Flush(text.Length);
                    current = color;
                    spanStart = text.Length;
                }
                text.Append(content[i]);
            }
        }
        Flush(text.Length);
        return new TerminalView(text.ToString(), spans);
    }

    private void Parse(char ch)
    {
        switch (_mode)
        {
            case Mode.Escape:
                if (ch == '[')
                {
                    _parameters.Clear();
                    _mode = Mode.Csi;
                }
                else if (ch == ']') { _parameters.Clear(); _mode = Mode.Osc; }
                else if (ch is 'P' or '^' or '_' or 'X') _mode = Mode.String;
                else if (ch is >= ' ' and <= '/') _mode = Mode.EscapeIntermediate;
                else if (ch != '\x1b') _mode = Mode.Text;
                return;
            case Mode.EscapeIntermediate:
                if (ch == '\x1b') _mode = Mode.Escape;
                else if (ch is >= '0' and <= '~') _mode = Mode.Text;
                return;
            case Mode.Csi:
                if (ch is >= '0' and <= '9' or ';' or ':' or '?' or '<' or '=' or '>')
                {
                    if (_parameters.Length < 64) _parameters.Append(ch);
                }
                else if (ch == '\x1b') { _parameters.Clear(); _mode = Mode.Escape; }
                else if (ch is >= '@' and <= '~') { ExecuteCsi(ch); _mode = Mode.Text; }
                else _mode = Mode.Text;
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

        if (char.IsHighSurrogate(ch)) { _highSurrogate = ch; return; }
        if (_highSurrogate != '\0')
        {
            var high = _highSurrogate;
            _highSurrogate = '\0';
            if (char.IsLowSurrogate(ch)) { Write(high); Write(ch); return; }
        }
        switch (ch)
        {
            case '\x1b': _mode = Mode.Escape; break;
            case '\x9b': _parameters.Clear(); _mode = Mode.Csi; break;
            case '\x9d': _parameters.Clear(); _mode = Mode.Osc; break;
            case '\x90' or '\x98' or '\x9e' or '\x9f': _mode = Mode.String; break;
            case '\r': _cursorColumn = 0; break;
            case '\n': NewLine(); break;
            case '\b': _cursorColumn = Math.Max(0, _cursorColumn - 1); break;
            case '\t': _cursorColumn = Math.Min(_width - 1, (_cursorColumn / 8 + 1) * 8); break;
            default:
                if (!char.IsControl(ch) || ch == '\t') Write(ch);
                break;
        }
    }

    private void Write(char ch)
    {
        if (_cursorRow >= _rows.Count) AppendRowsThrough(_cursorRow);
        if (_cursorColumn >= _width) { _cursorColumn = 0; NewLine(); }
        var row = _rows[_cursorRow];
        row.Chars[_cursorColumn] = ch;
        row.Colors[_cursorColumn] = _foreground;
        _cursorColumn++;
    }

    private void NewLine()
    {
        if (_cursorRow >= _rows.Count - 1 && _rows.Count >= MaxRows)
        {
            _rows.RemoveAt(0);
            _rows.Add(new Row(_width));
            _cursorRow = _rows.Count - 1;
        }
        else
        {
            _cursorRow++;
            AppendRowsThrough(_cursorRow);
        }
        TrimToLimit();
    }

    private void AppendRowsThrough(int row)
    {
        while (_rows.Count <= row && _rows.Count < MaxRows) _rows.Add(new Row(_width));
        if (_cursorRow >= _rows.Count) _cursorRow = _rows.Count - 1;
    }

    private void TrimToLimit()
    {
        while (_rows.Count > MaxRows && _cursorRow > 0)
        {
            _rows.RemoveAt(0);
            _cursorRow--;
        }
        if (_rows.Count > MaxRows) _rows.RemoveRange(MaxRows, _rows.Count - MaxRows);
    }

    private int Parameter(int index, int fallback)
    {
        var text = _parameters.ToString();
        var parts = text.Split(';');
        return index < parts.Length && int.TryParse(parts[index], out var value) ? value : fallback;
    }

    private void ExecuteCsi(char final)
    {
        var first = Math.Max(1, Parameter(0, 0));
        var second = Math.Max(1, Parameter(1, 0));
        switch (final)
        {
            case 'm': ApplyGraphics(); break;
            case 'A': MoveCursor(-first, 0); break;
            case 'B': MoveCursor(first, 0); break;
            case 'C': _cursorColumn = Math.Min(_width - 1, _cursorColumn + first); break;
            case 'D': _cursorColumn = Math.Max(0, _cursorColumn - first); break;
            case 'E': MoveCursor(first, 0); _cursorColumn = 0; break;
            case 'F': MoveCursor(-first, 0); _cursorColumn = 0; break;
            case 'G': _cursorColumn = Math.Clamp(first - 1, 0, _width - 1); break;
            case 'd': _cursorRow = Math.Clamp(first - 1, 0, _rows.Count - 1); break;
            case 'H':
            case 'f':
                _cursorRow = Math.Clamp(first - 1, 0, _rows.Count - 1);
                _cursorColumn = Math.Clamp(second - 1, 0, _width - 1);
                break;
            case 'J': EraseDisplay(first); break;
            case 'K': EraseLine(first); break;
            case 'L': InsertRows(first); break;
            case 'M': DeleteRows(first); break;
            case '@': InsertColumns(first); break;
            case 'P': DeleteColumns(first); break;
        }
        _parameters.Clear();
    }

    private void MoveCursor(int rowsDelta, int columnsDelta)
    {
        _cursorRow = Math.Clamp(_cursorRow + rowsDelta, 0, _rows.Count - 1);
        _cursorColumn = Math.Clamp(_cursorColumn + columnsDelta, 0, _width - 1);
    }

    private void ApplyGraphics()
    {
        var raw = _parameters.ToString();
        if (raw.Length == 0) { _foreground = _background = TerminalColor.Default; return; }
        var parts = raw.Split(';');
        for (var i = 0; i < parts.Length; i++)
        {
            if (!int.TryParse(parts[i], out var code)) { code = 0; }
            switch (code)
            {
                case 0: _foreground = _background = TerminalColor.Default; break;
                case 30 or 31 or 32 or 33 or 34 or 35 or 36 or 37:
                    _foreground = (TerminalColor)(code - 29);
                    break;
                case 90 or 91 or 92 or 93 or 94 or 95 or 96 or 97:
                    _foreground = (TerminalColor)(code - 81);
                    break;
                case 40 or 41 or 42 or 43 or 44 or 45 or 46 or 47:
                    _background = (TerminalColor)(code - 39);
                    break;
                case 100 or 101 or 102 or 103 or 104 or 105 or 106 or 107:
                    _background = (TerminalColor)(code - 91);
                    break;
                case 39: _foreground = TerminalColor.Default; break;
                case 49: _background = TerminalColor.Default; break;
                case 38:
                case 48: return;
            }
        }
    }

    private void EraseLine(int mode)
    {
        var row = _rows[_cursorRow];
        switch (mode)
        {
            case 0: row.Clear(_cursorColumn, _width - 1); break;
            case 1: row.Clear(0, _cursorColumn); break;
            case 2: row.Clear(0, _width - 1); break;
        }
    }

    private void EraseDisplay(int mode)
    {
        if (mode == 3) { Clear(); return; }
        if (mode is 0 or 2)
        {
            for (var i = mode == 0 ? _cursorRow + 1 : 0; i < _rows.Count; i++)
                _rows[i].Clear(0, _width - 1);
        }
        if (mode is 0 or 1) _rows[_cursorRow].Clear(mode == 0 ? _cursorColumn : 0, mode == 0 ? _width - 1 : _cursorColumn);
    }

    private void InsertRows(int count)
    {
        count = Math.Clamp(count, 1, MaxRows);
        for (var i = 0; i < count && _rows.Count < MaxRows; i++)
            _rows.Insert(_cursorRow, new Row(_width));
        TrimToLimit();
    }

    private void DeleteRows(int count)
    {
        count = Math.Clamp(count, 1, MaxRows);
        for (var i = 0; i < count && _rows.Count > 1; i++)
            _rows.RemoveAt(Math.Min(_cursorRow, _rows.Count - 1));
        _cursorRow = Math.Clamp(_cursorRow, 0, _rows.Count - 1);
    }

    private void InsertColumns(int count)
    {
        var row = _rows[_cursorRow];
        count = Math.Clamp(count, 1, _width);
        for (var i = _width - 1; i >= _cursorColumn + count; i--)
        {
            row.Chars[i] = row.Chars[i - count];
            row.Colors[i] = row.Colors[i - count];
        }
        row.Clear(_cursorColumn, Math.Min(_width - 1, _cursorColumn + count - 1));
    }

    private void DeleteColumns(int count)
    {
        var row = _rows[_cursorRow];
        count = Math.Clamp(count, 1, _width);
        for (var i = _cursorColumn; i + count < _width; i++)
        {
            row.Chars[i] = row.Chars[i + count];
            row.Colors[i] = row.Colors[i + count];
        }
        row.Clear(Math.Max(0, _width - count), _width - 1);
    }
}
