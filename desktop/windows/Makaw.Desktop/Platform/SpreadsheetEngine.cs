using System.Globalization;
using System.Text;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal enum SheetNumberFormat { General, Currency, Percent, Fixed2 }

internal sealed record SheetCellStyle(bool Bold = false, bool Italic = false, SheetNumberFormat NumberFormat = SheetNumberFormat.General);

internal sealed record SpreadsheetSheetSnapshot(
    string Name,
    int RowCount,
    int ColumnCount,
    Dictionary<(int Row, int Col), string> RawInputs,
    Dictionary<(int Row, int Col), SheetCellStyle> CellStyles);

internal sealed record SpreadsheetWorkbookSnapshot(
    int ActiveSheetIndex,
    int SelectedRow,
    int SelectedCol,
    List<SpreadsheetSheetSnapshot> Sheets);

internal sealed record SheetSelectionStats(int CellCount, int NumericCount, double Sum, double Average, double Min, double Max);

internal sealed class SpreadsheetSheet
{
    internal string Name { get; set; }
    internal int RowCount { get; set; }
    internal int ColumnCount { get; set; }
    internal Dictionary<(int Row, int Col), string> RawInputs { get; } = [];
    internal Dictionary<(int Row, int Col), string> EvaluatedValues { get; } = [];
    internal Dictionary<(int Row, int Col), SheetCellStyle> CellStyles { get; } = [];

    internal SpreadsheetSheet(string name, int rowCount, int columnCount)
    {
        Name = name;
        RowCount = Math.Max(1, rowCount);
        ColumnCount = Math.Max(1, columnCount);
    }

    internal string GetRaw(int row, int col) => RawInputs.GetValueOrDefault((row, col), "");
    internal string GetDisplay(int row, int col) => EvaluatedValues.GetValueOrDefault((row, col), RawInputs.GetValueOrDefault((row, col), ""));
    internal SheetCellStyle GetStyle(int row, int col) => CellStyles.GetValueOrDefault((row, col)) ?? new SheetCellStyle();

    internal string GetFormattedDisplay(int row, int col)
    {
        var rawDisp = GetDisplay(row, col);
        if (rawDisp.Length == 0 || !CellStyles.TryGetValue((row, col), out var style) || style.NumberFormat == SheetNumberFormat.General)
            return rawDisp;

        if (!double.TryParse(rawDisp, NumberStyles.Any, CultureInfo.InvariantCulture, out var num) || !double.IsFinite(num))
            return rawDisp;

        return style.NumberFormat switch
        {
            SheetNumberFormat.Currency => "$" + num.ToString("N2", CultureInfo.InvariantCulture),
            SheetNumberFormat.Percent => (num * 100.0).ToString("0.##", CultureInfo.InvariantCulture) + "%",
            SheetNumberFormat.Fixed2 => num.ToString("N2", CultureInfo.InvariantCulture),
            _ => rawDisp,
        };
    }

    internal SpreadsheetSheetSnapshot CaptureSnapshot() => new(
        Name, RowCount, ColumnCount,
        new Dictionary<(int, int), string>(RawInputs),
        new Dictionary<(int, int), SheetCellStyle>(CellStyles));

    internal static SpreadsheetSheet FromSnapshot(SpreadsheetSheetSnapshot snap)
    {
        var s = new SpreadsheetSheet(snap.Name, snap.RowCount, snap.ColumnCount);
        foreach (var kv in snap.RawInputs) s.RawInputs[kv.Key] = kv.Value;
        foreach (var kv in snap.CellStyles) s.CellStyles[kv.Key] = kv.Value;
        return s;
    }
}

/// <summary>
/// Full interactive workbook model and recursive-descent Excel/Google Sheets formula engine
/// supporting 35+ functions, ranges, cross-sheet references, sorting, and live selection stats.
/// </summary>
internal sealed class SpreadsheetWorkbook
{
    internal string FileName { get; set; }
    internal List<SpreadsheetSheet> Sheets { get; }

    internal SpreadsheetWorkbook(string fileName, List<SpreadsheetSheet> sheets)
    {
        FileName = fileName;
        Sheets = sheets;
        EvaluateAll();
    }

    internal static SpreadsheetWorkbook CreateEmpty(string fileName = "Untitled.xlsx") =>
        new(fileName, [new SpreadsheetSheet("Sheet1", 25, 10)]);

    internal static SpreadsheetWorkbook CreateBlank(string fileName = "Untitled.xlsx")
    {
        var sheet = new SpreadsheetSheet("Sheet1", 25, 10);
        sheet.RawInputs[(1, 1)] = "Item";
        sheet.RawInputs[(1, 2)] = "Q1";
        sheet.RawInputs[(1, 3)] = "Q2";
        sheet.RawInputs[(1, 4)] = "Total";
        sheet.RawInputs[(2, 1)] = "Compute";
        sheet.RawInputs[(2, 2)] = "120";
        sheet.RawInputs[(2, 3)] = "145";
        sheet.RawInputs[(2, 4)] = "=SUM(B2:C2)";
        sheet.RawInputs[(3, 1)] = "Storage";
        sheet.RawInputs[(3, 2)] = "80";
        sheet.RawInputs[(3, 3)] = "95";
        sheet.RawInputs[(3, 4)] = "=SUM(B3:C3)";
        sheet.RawInputs[(4, 1)] = "Total";
        sheet.RawInputs[(4, 2)] = "=SUM(B2:B3)";
        sheet.RawInputs[(4, 3)] = "=SUM(C2:C3)";
        sheet.RawInputs[(4, 4)] = "=SUM(D2:D3)";
        return new SpreadsheetWorkbook(fileName, [sheet]);
    }

    internal static SpreadsheetWorkbook FromXlsx(XlsxWorkbook wb)
    {
        var sheets = new List<SpreadsheetSheet>(wb.Sheets.Count);
        foreach (var src in wb.Sheets)
        {
            var s = new SpreadsheetSheet(src.Name, Math.Max(src.RowCount + 5, 25), Math.Max(src.ColumnCount + 2, 10));
            foreach (var (coord, val) in src.Cells)
            {
                s.RawInputs[coord] = val;
            }
            if (src.Formulas is not null)
            {
                foreach (var (coord, f) in src.Formulas)
                {
                    s.RawInputs[coord] = f;
                }
            }
            sheets.Add(s);
        }
        return new SpreadsheetWorkbook(wb.FileName, sheets);
    }

    internal static SpreadsheetWorkbook FromDelimited(string fileName, DelimitedSheet delimited)
    {
        var s = new SpreadsheetSheet("Data", Math.Max(delimited.RowCount + 5, 25), Math.Max(delimited.ColumnCount + 2, 10));
        for (var r = 1; r <= delimited.RowCount; r++)
        {
            for (var c = 1; c <= delimited.ColumnCount; c++)
            {
                var val = delimited.ReadCell(new SheetAddress(r, c));
                if (!string.IsNullOrEmpty(val)) s.RawInputs[(r, c)] = val;
            }
        }
        return new SpreadsheetWorkbook(fileName, [s]);
    }

    internal void SetCell(int sheetIndex, int row, int col, string rawValue)
    {
        if (sheetIndex < 0 || sheetIndex >= Sheets.Count) return;
        var sheet = Sheets[sheetIndex];
        if (row > sheet.RowCount) sheet.RowCount = row;
        if (col > sheet.ColumnCount) sheet.ColumnCount = col;

        if (string.IsNullOrEmpty(rawValue))
            sheet.RawInputs.Remove((row, col));
        else
            sheet.RawInputs[(row, col)] = rawValue;

        EvaluateAll();
    }

    internal SpreadsheetWorkbookSnapshot CaptureSnapshot(int activeSheetIndex, int selectedRow, int selectedCol) =>
        new(activeSheetIndex, selectedRow, selectedCol, Sheets.Select(s => s.CaptureSnapshot()).ToList());

    internal (int ActiveSheet, int Row, int Col) RestoreSnapshot(SpreadsheetWorkbookSnapshot snap)
    {
        Sheets.Clear();
        foreach (var s in snap.Sheets) Sheets.Add(SpreadsheetSheet.FromSnapshot(s));
        if (Sheets.Count == 0) Sheets.Add(new SpreadsheetSheet("Sheet1", 25, 10));
        EvaluateAll();
        var active = Math.Clamp(snap.ActiveSheetIndex, 0, Sheets.Count - 1);
        var cur = Sheets[active];
        return (active, Math.Clamp(snap.SelectedRow, 1, cur.RowCount), Math.Clamp(snap.SelectedCol, 1, cur.ColumnCount));
    }

    internal void InsertRow(int sheetIndex, int atRow)
    {
        if (sheetIndex < 0 || sheetIndex >= Sheets.Count) return;
        var s = Sheets[sheetIndex];
        atRow = Math.Clamp(atRow, 1, s.RowCount + 1);
        ShiftRows(s.RawInputs, atRow, +1);
        ShiftRows(s.CellStyles, atRow, +1);
        s.RowCount++;
        EvaluateAll();
    }

    internal void DeleteRow(int sheetIndex, int atRow)
    {
        if (sheetIndex < 0 || sheetIndex >= Sheets.Count) return;
        var s = Sheets[sheetIndex];
        if (s.RowCount <= 1) return;
        atRow = Math.Clamp(atRow, 1, s.RowCount);
        RemoveAndShiftRows(s.RawInputs, atRow);
        RemoveAndShiftRows(s.CellStyles, atRow);
        s.RowCount = Math.Max(1, s.RowCount - 1);
        EvaluateAll();
    }

    internal void DuplicateRow(int sheetIndex, int atRow)
    {
        if (sheetIndex < 0 || sheetIndex >= Sheets.Count) return;
        var s = Sheets[sheetIndex];
        atRow = Math.Clamp(atRow, 1, s.RowCount);
        InsertRow(sheetIndex, atRow + 1);
        foreach (var kv in s.RawInputs.Where(kv => kv.Key.Row == atRow).ToList())
            s.RawInputs[(atRow + 1, kv.Key.Col)] = kv.Value;
        foreach (var kv in s.CellStyles.Where(kv => kv.Key.Row == atRow).ToList())
            s.CellStyles[(atRow + 1, kv.Key.Col)] = kv.Value;
        EvaluateAll();
    }

    internal void InsertColumn(int sheetIndex, int atCol)
    {
        if (sheetIndex < 0 || sheetIndex >= Sheets.Count) return;
        var s = Sheets[sheetIndex];
        atCol = Math.Clamp(atCol, 1, s.ColumnCount + 1);
        ShiftCols(s.RawInputs, atCol, +1);
        ShiftCols(s.CellStyles, atCol, +1);
        s.ColumnCount++;
        EvaluateAll();
    }

    internal void DeleteColumn(int sheetIndex, int atCol)
    {
        if (sheetIndex < 0 || sheetIndex >= Sheets.Count) return;
        var s = Sheets[sheetIndex];
        if (s.ColumnCount <= 1) return;
        atCol = Math.Clamp(atCol, 1, s.ColumnCount);
        RemoveAndShiftCols(s.RawInputs, atCol);
        RemoveAndShiftCols(s.CellStyles, atCol);
        s.ColumnCount = Math.Max(1, s.ColumnCount - 1);
        EvaluateAll();
    }

    internal bool RenameSheet(int sheetIndex, string newName)
    {
        if (sheetIndex < 0 || sheetIndex >= Sheets.Count) return false;
        var clean = (newName ?? "").Trim();
        foreach (var bad in new[] { '\\', '/', '?', '*', '[', ']', ':' })
            clean = clean.Replace(bad.ToString(), "", StringComparison.Ordinal);
        if (clean.Length > 31) clean = clean[..31].Trim();
        if (clean.Length == 0) return false;
        var candidate = clean;
        var n = 2;
        while (Sheets.Where((_, idx) => idx != sheetIndex).Any(s => s.Name.Equals(candidate, StringComparison.OrdinalIgnoreCase)))
        {
            candidate = $"{clean} ({n++})";
        }
        Sheets[sheetIndex].Name = candidate;
        return true;
    }

    internal int DuplicateSheet(int sheetIndex)
    {
        if (sheetIndex < 0 || sheetIndex >= Sheets.Count) return sheetIndex;
        var src = Sheets[sheetIndex];
        var baseName = src.Name;
        var name = $"{baseName} Copy";
        var n = 2;
        while (Sheets.Any(s => s.Name.Equals(name, StringComparison.OrdinalIgnoreCase)))
            name = $"{baseName} Copy {n++}";
        var copy = SpreadsheetSheet.FromSnapshot(src.CaptureSnapshot() with { Name = name });
        Sheets.Insert(sheetIndex + 1, copy);
        EvaluateAll();
        return sheetIndex + 1;
    }

    internal bool DeleteSheet(int sheetIndex)
    {
        if (Sheets.Count <= 1 || sheetIndex < 0 || sheetIndex >= Sheets.Count) return false;
        Sheets.RemoveAt(sheetIndex);
        EvaluateAll();
        return true;
    }

    internal void FillDown(int sheetIndex, int fromRow, int toRow, int col)
    {
        if (sheetIndex < 0 || sheetIndex >= Sheets.Count) return;
        var s = Sheets[sheetIndex];
        var seed = s.GetRaw(fromRow, col);
        var hasStyle = s.CellStyles.TryGetValue((fromRow, col), out var style);
        for (var r = fromRow + 1; r <= Math.Min(toRow, s.RowCount); r++)
        {
            if (string.IsNullOrEmpty(seed)) s.RawInputs.Remove((r, col));
            else s.RawInputs[(r, col)] = seed;
            if (hasStyle && style is not null) s.CellStyles[(r, col)] = style;
        }
        EvaluateAll();
    }

    internal void ToggleCellBold(int sheetIndex, int row, int col)
    {
        if (sheetIndex < 0 || sheetIndex >= Sheets.Count) return;
        var s = Sheets[sheetIndex];
        var cur = s.GetStyle(row, col);
        s.CellStyles[(row, col)] = cur with { Bold = !cur.Bold };
    }

    internal SheetNumberFormat CycleCellNumberFormat(int sheetIndex, int row, int col)
    {
        if (sheetIndex < 0 || sheetIndex >= Sheets.Count) return SheetNumberFormat.General;
        var s = Sheets[sheetIndex];
        var cur = s.GetStyle(row, col);
        var next = (SheetNumberFormat)(((int)cur.NumberFormat + 1) % 4);
        s.CellStyles[(row, col)] = cur with { NumberFormat = next };
        return next;
    }

    internal static bool TryParseAddress(string address, out int row, out int col)
    {
        row = 0;
        col = 0;
        var clean = (address ?? "").Trim().Replace("$", "", StringComparison.Ordinal);
        if (clean.Length < 2) return false;
        var i = 0;
        while (i < clean.Length && char.IsAsciiLetter(clean[i]))
        {
            col = col * 26 + (char.ToUpperInvariant(clean[i]) - 'A' + 1);
            i++;
        }
        return col > 0 && i < clean.Length && int.TryParse(clean[i..], out row) && row >= 1;
    }

    internal static IReadOnlyList<PdfExportBlock> ExportPdfBlocks(SpreadsheetSheet sheet)
    {
        var blocks = new List<PdfExportBlock>();
        blocks.Add(new PdfExportBlock(PdfExportBlockKind.Heading2, $"Sheet: {sheet.Name}"));
        var maxRow = sheet.RawInputs.Keys.Select(k => k.Row).DefaultIfEmpty(1).Max();
        var maxCol = Math.Min(sheet.ColumnCount, Math.Max(4, sheet.RawInputs.Keys.Select(k => k.Col).DefaultIfEmpty(1).Max()));
        for (var r = 1; r <= maxRow; r++)
        {
            var cells = new List<string>(maxCol);
            var any = false;
            for (var c = 1; c <= maxCol; c++)
            {
                var v = sheet.GetFormattedDisplay(r, c);
                if (!string.IsNullOrWhiteSpace(v)) any = true;
                cells.Add(v);
            }
            if (any) blocks.Add(new PdfExportBlock(PdfExportBlockKind.TableRow, string.Join("   |   ", cells)));
        }
        return blocks;
    }

    private static void ShiftRows<TVal>(Dictionary<(int Row, int Col), TVal> dict, int fromRow, int delta)
    {
        var updated = new Dictionary<(int, int), TVal>(dict.Count);
        foreach (var kv in dict)
            updated[(kv.Key.Row >= fromRow ? kv.Key.Row + delta : kv.Key.Row, kv.Key.Col)] = kv.Value;
        dict.Clear();
        foreach (var kv in updated) dict[kv.Key] = kv.Value;
    }

    private static void RemoveAndShiftRows<TVal>(Dictionary<(int Row, int Col), TVal> dict, int removedRow)
    {
        var updated = new Dictionary<(int, int), TVal>(dict.Count);
        foreach (var kv in dict)
        {
            if (kv.Key.Row == removedRow) continue;
            updated[(kv.Key.Row > removedRow ? kv.Key.Row - 1 : kv.Key.Row, kv.Key.Col)] = kv.Value;
        }
        dict.Clear();
        foreach (var kv in updated) dict[kv.Key] = kv.Value;
    }

    private static void ShiftCols<TVal>(Dictionary<(int Row, int Col), TVal> dict, int fromCol, int delta)
    {
        var updated = new Dictionary<(int, int), TVal>(dict.Count);
        foreach (var kv in dict)
            updated[(kv.Key.Row, kv.Key.Col >= fromCol ? kv.Key.Col + delta : kv.Key.Col)] = kv.Value;
        dict.Clear();
        foreach (var kv in updated) dict[kv.Key] = kv.Value;
    }

    private static void RemoveAndShiftCols<TVal>(Dictionary<(int Row, int Col), TVal> dict, int removedCol)
    {
        var updated = new Dictionary<(int, int), TVal>(dict.Count);
        foreach (var kv in dict)
        {
            if (kv.Key.Col == removedCol) continue;
            updated[(kv.Key.Row, kv.Key.Col > removedCol ? kv.Key.Col - 1 : kv.Key.Col)] = kv.Value;
        }
        dict.Clear();
        foreach (var kv in updated) dict[kv.Key] = kv.Value;
    }

    internal void SortSheetByColumn(int sheetIndex, int sortCol, bool ascending)
    {
        if (sheetIndex < 0 || sheetIndex >= Sheets.Count) return;
        var sheet = Sheets[sheetIndex];
        var maxDataRow = sheet.RawInputs.Keys.Where(k => k.Row >= 2).Select(k => k.Row).DefaultIfEmpty(1).Max();
        if (maxDataRow < 2) return;

        var rows = new List<(string Key, Dictionary<int, string> Cols)>();
        for (var r = 2; r <= maxDataRow; r++)
        {
            var map = new Dictionary<int, string>();
            foreach (var kv in sheet.RawInputs.Where(kv => kv.Key.Row == r))
            {
                map[kv.Key.Col] = kv.Value;
            }
            if (map.Count == 0) continue;
            var sortVal = sheet.GetDisplay(r, sortCol);
            rows.Add((sortVal, map));
        }

        var comparer = Comparer<string>.Create((a, b) =>
        {
            var na = double.TryParse(a, NumberStyles.Any, CultureInfo.InvariantCulture, out var da);
            var nb = double.TryParse(b, NumberStyles.Any, CultureInfo.InvariantCulture, out var db);
            if (na && nb) return da.CompareTo(db);
            return StringComparer.OrdinalIgnoreCase.Compare(a, b);
        });

        rows.Sort((x, y) => ascending ? comparer.Compare(x.Key, y.Key) : comparer.Compare(y.Key, x.Key));

        var keepHeaders = sheet.RawInputs.Where(kv => kv.Key.Row == 1).ToList();
        sheet.RawInputs.Clear();
        foreach (var h in keepHeaders) sheet.RawInputs[h.Key] = h.Value;
        for (var i = 0; i < rows.Count; i++)
        {
            foreach (var kv in rows[i].Cols) sheet.RawInputs[(i + 2, kv.Key)] = kv.Value;
        }
        EvaluateAll();
    }

    internal static string ColumnName(int col)
    {
        var sb = new StringBuilder();
        var n = col;
        while (n > 0)
        {
            n--;
            sb.Insert(0, (char)('A' + (n % 26)));
            n /= 26;
        }
        return sb.ToString();
    }

    internal static SheetSelectionStats ComputeStats(SpreadsheetSheet sheet, int r1, int c1, int r2, int c2)
    {
        var count = 0;
        var numCount = 0;
        var sum = 0.0;
        var min = double.PositiveInfinity;
        var max = double.NegativeInfinity;

        for (var r = Math.Min(r1, r2); r <= Math.Max(r1, r2); r++)
        {
            for (var c = Math.Min(c1, c2); c <= Math.Max(c1, c2); c++)
            {
                var disp = sheet.GetDisplay(r, c);
                if (string.IsNullOrWhiteSpace(disp)) continue;
                count++;
                if (double.TryParse(disp, NumberStyles.Any, CultureInfo.InvariantCulture, out var d) && double.IsFinite(d))
                {
                    numCount++;
                    sum += d;
                    if (d < min) min = d;
                    if (d > max) max = d;
                }
            }
        }
        return new SheetSelectionStats(
            count,
            numCount,
            sum,
            numCount > 0 ? sum / numCount : 0,
            numCount > 0 ? min : 0,
            numCount > 0 ? max : 0);
    }

    internal void EvaluateAll()
    {
        var visiting = new HashSet<(int Sheet, int Row, int Col)>();
        var cache = new Dictionary<(int Sheet, int Row, int Col), EvalVal>();

        for (var s = 0; s < Sheets.Count; s++)
        {
            Sheets[s].EvaluatedValues.Clear();
        }

        for (var s = 0; s < Sheets.Count; s++)
        {
            foreach (var coord in Sheets[s].RawInputs.Keys.ToArray())
            {
                var val = EvalCell(s, coord.Row, coord.Col, visiting, cache);
                Sheets[s].EvaluatedValues[coord] = val.AsText();
            }
        }
    }

    private EvalVal EvalCell(
        int sheetIdx,
        int row,
        int col,
        HashSet<(int, int, int)> visiting,
        Dictionary<(int, int, int), EvalVal> cache)
    {
        if (sheetIdx < 0 || sheetIdx >= Sheets.Count) return EvalVal.Error("#REF!");
        var key = (sheetIdx, row, col);
        if (cache.TryGetValue(key, out var cached)) return cached;
        if (!Sheets[sheetIdx].RawInputs.TryGetValue((row, col), out var raw) || string.IsNullOrEmpty(raw))
        {
            return EvalVal.Empty;
        }

        if (!raw.StartsWith('='))
        {
            var literal = ParseLiteral(raw);
            cache[key] = literal;
            return literal;
        }

        if (!visiting.Add(key)) return EvalVal.Error("#CYCLE!");
        try
        {
            var parser = new FormulaParser(this, sheetIdx, raw[1..], visiting, cache);
            var res = parser.Evaluate();
            cache[key] = res;
            return res;
        }
        catch (FormulaCycleException)
        {
            return EvalVal.Error("#CYCLE!");
        }
        catch (DivideByZeroException)
        {
            return EvalVal.Error("#DIV/0!");
        }
        catch
        {
            return EvalVal.Error("#ERROR!");
        }
        finally
        {
            visiting.Remove(key);
        }
    }

    private static EvalVal ParseLiteral(string raw)
    {
        if (double.TryParse(raw, NumberStyles.Float | NumberStyles.AllowThousands, CultureInfo.InvariantCulture, out var num) &&
            double.IsFinite(num))
        {
            return EvalVal.FromNumber(num);
        }
        if (raw.Equals("TRUE", StringComparison.OrdinalIgnoreCase)) return EvalVal.FromBool(true);
        if (raw.Equals("FALSE", StringComparison.OrdinalIgnoreCase)) return EvalVal.FromBool(false);
        return EvalVal.FromText(raw);
    }

    private sealed class FormulaCycleException : Exception;

    private readonly struct EvalVal
    {
        internal enum Kind { Empty, Number, Text, Bool, Error }
        internal Kind Type { get; }
        internal double Num { get; }
        internal string Str { get; }
        internal bool Flag { get; }

        private EvalVal(Kind type, double num, string str, bool flag) =>
            (Type, Num, Str, Flag) = (type, num, str, flag);

        internal static EvalVal Empty => new(Kind.Empty, 0, "", false);
        internal static EvalVal FromNumber(double n) => double.IsFinite(n) ? new(Kind.Number, n, "", false) : Error("#NUM!");
        internal static EvalVal FromText(string s) => new(Kind.Text, 0, s, false);
        internal static EvalVal FromBool(bool b) => new(Kind.Bool, b ? 1 : 0, b ? "TRUE" : "FALSE", b);
        internal static EvalVal Error(string code) => new(Kind.Error, 0, code, false);

        internal double AsNumber() => Type switch
        {
            Kind.Number => Num,
            Kind.Bool => Flag ? 1 : 0,
            Kind.Empty => 0,
            Kind.Text => double.TryParse(Str, NumberStyles.Any, CultureInfo.InvariantCulture, out var d) ? d : throw new FormatException(),
            _ => throw new InvalidOperationException(Str),
        };

        internal bool TryAsNumber(out double d)
        {
            if (Type == Kind.Number) { d = Num; return true; }
            if (Type == Kind.Bool) { d = Flag ? 1 : 0; return true; }
            if (Type == Kind.Text && double.TryParse(Str, NumberStyles.Any, CultureInfo.InvariantCulture, out d) && double.IsFinite(d)) return true;
            d = 0;
            return false;
        }

        internal bool AsBool() => Type switch
        {
            Kind.Bool => Flag,
            Kind.Number => Num != 0,
            Kind.Empty => false,
            Kind.Text => Str.Equals("TRUE", StringComparison.OrdinalIgnoreCase),
            _ => false,
        };

        internal string AsText() => Type switch
        {
            Kind.Empty => "",
            Kind.Number => Math.Abs(Num - Math.Round(Num)) < 1e-11
                ? Math.Round(Num).ToString("0", CultureInfo.InvariantCulture)
                : Math.Round(Num, 6).ToString("0.######", CultureInfo.InvariantCulture),
            Kind.Bool => Flag ? "TRUE" : "FALSE",
            _ => Str,
        };
    }

    private sealed class FormulaParser(
        SpreadsheetWorkbook wb,
        int defaultSheet,
        string expr,
        HashSet<(int, int, int)> visiting,
        Dictionary<(int, int, int), EvalVal> cache)
    {
        private int _pos;

        internal EvalVal Evaluate()
        {
            var val = ParseComparison();
            SkipWs();
            if (_pos < expr.Length) return EvalVal.Error("#ERROR!");
            return val;
        }

        private EvalVal ParseComparison()
        {
            var left = ParseConcat();
            SkipWs();
            foreach (var op in new[] { "<=", ">=", "<>", "=", "<", ">" })
            {
                if (expr.AsSpan(_pos).StartsWith(op, StringComparison.Ordinal))
                {
                    _pos += op.Length;
                    var right = ParseConcat();
                    if (left.Type == EvalVal.Kind.Error) return left;
                    if (right.Type == EvalVal.Kind.Error) return right;
                    var cmp = CompareValues(left, right);
                    return EvalVal.FromBool(op switch
                    {
                        "=" => cmp == 0,
                        "<>" => cmp != 0,
                        "<" => cmp < 0,
                        "<=" => cmp <= 0,
                        ">" => cmp > 0,
                        ">=" => cmp >= 0,
                        _ => false,
                    });
                }
            }
            return left;
        }

        private static int CompareValues(EvalVal a, EvalVal b)
        {
            if (a.TryAsNumber(out var da) && b.TryAsNumber(out var db)) return da.CompareTo(db);
            return StringComparer.OrdinalIgnoreCase.Compare(a.AsText(), b.AsText());
        }

        private EvalVal ParseConcat()
        {
            var left = ParseAddSub();
            while (true)
            {
                SkipWs();
                if (_pos < expr.Length && expr[_pos] == '&')
                {
                    _pos++;
                    var right = ParseAddSub();
                    if (left.Type == EvalVal.Kind.Error) return left;
                    if (right.Type == EvalVal.Kind.Error) return right;
                    left = EvalVal.FromText(left.AsText() + right.AsText());
                }
                else break;
            }
            return left;
        }

        private EvalVal ParseAddSub()
        {
            var left = ParseMulDiv();
            while (true)
            {
                SkipWs();
                if (_pos < expr.Length && (expr[_pos] == '+' || expr[_pos] == '-'))
                {
                    var op = expr[_pos++];
                    var right = ParseMulDiv();
                    if (left.Type == EvalVal.Kind.Error) return left;
                    if (right.Type == EvalVal.Kind.Error) return right;
                    left = EvalVal.FromNumber(op == '+' ? left.AsNumber() + right.AsNumber() : left.AsNumber() - right.AsNumber());
                }
                else break;
            }
            return left;
        }

        private EvalVal ParseMulDiv()
        {
            var left = ParsePower();
            while (true)
            {
                SkipWs();
                if (_pos < expr.Length && (expr[_pos] == '*' || expr[_pos] == '/'))
                {
                    var op = expr[_pos++];
                    var right = ParsePower();
                    if (left.Type == EvalVal.Kind.Error) return left;
                    if (right.Type == EvalVal.Kind.Error) return right;
                    if (op == '*') left = EvalVal.FromNumber(left.AsNumber() * right.AsNumber());
                    else
                    {
                        var denom = right.AsNumber();
                        if (Math.Abs(denom) < 1e-15) throw new DivideByZeroException();
                        left = EvalVal.FromNumber(left.AsNumber() / denom);
                    }
                }
                else break;
            }
            return left;
        }

        private EvalVal ParsePower()
        {
            var left = ParseUnary();
            SkipWs();
            if (_pos < expr.Length && expr[_pos] == '^')
            {
                _pos++;
                var right = ParsePower();
                if (left.Type == EvalVal.Kind.Error) return left;
                if (right.Type == EvalVal.Kind.Error) return right;
                return EvalVal.FromNumber(Math.Pow(left.AsNumber(), right.AsNumber()));
            }
            return left;
        }

        private EvalVal ParseUnary()
        {
            SkipWs();
            if (_pos < expr.Length && expr[_pos] == '-')
            {
                _pos++;
                var v = ParseUnary();
                return v.Type == EvalVal.Kind.Error ? v : EvalVal.FromNumber(-v.AsNumber());
            }
            if (_pos < expr.Length && expr[_pos] == '+')
            {
                _pos++;
                return ParseUnary();
            }
            return ParsePrimary();
        }

        private EvalVal ParsePrimary()
        {
            SkipWs();
            if (_pos >= expr.Length) return EvalVal.Empty;

            if (expr[_pos] == '(')
            {
                _pos++;
                var inner = ParseComparison();
                SkipWs();
                if (_pos < expr.Length && expr[_pos] == ')') _pos++;
                return inner;
            }

            if (expr[_pos] == '"')
            {
                _pos++;
                var sb = new StringBuilder();
                while (_pos < expr.Length)
                {
                    if (expr[_pos] == '"')
                    {
                        _pos++;
                        if (_pos < expr.Length && expr[_pos] == '"') sb.Append('"');
                        else break;
                    }
                    else sb.Append(expr[_pos]);
                    _pos++;
                }
                return EvalVal.FromText(sb.ToString());
            }

            if (char.IsDigit(expr[_pos]) || expr[_pos] == '.')
            {
                var start = _pos;
                while (_pos < expr.Length && (char.IsDigit(expr[_pos]) || expr[_pos] == '.' ||
                       ((expr[_pos] == 'e' || expr[_pos] == 'E') && _pos > start)))
                {
                    if ((expr[_pos] == 'e' || expr[_pos] == 'E') && _pos + 1 < expr.Length && expr[_pos + 1] is '+' or '-')
                        _pos += 2;
                    else
                        _pos++;
                }
                var numStr = expr[start.._pos];
                if (double.TryParse(numStr, NumberStyles.Float, CultureInfo.InvariantCulture, out var val))
                    return EvalVal.FromNumber(val);
                return EvalVal.Error("#VALUE!");
            }

            // Identifier, function call, or cell/sheet reference
            var ident = ReadTokenOrRef();
            SkipWs();
            if (_pos < expr.Length && expr[_pos] == '(')
            {
                return CallFunction(ident);
            }

            if (ident.Equals("TRUE", StringComparison.OrdinalIgnoreCase)) return EvalVal.FromBool(true);
            if (ident.Equals("FALSE", StringComparison.OrdinalIgnoreCase)) return EvalVal.FromBool(false);

            if (TryParseCellRef(ident, defaultSheet, out var targetSheet, out var r, out var c))
            {
                return wb.EvalCell(targetSheet, r, c, visiting, cache);
            }

            return EvalVal.Error("#NAME?");
        }

        private EvalVal CallFunction(string name)
        {
            _pos++; // skip '('
            var upper = name.ToUpperInvariant();

            // Short-circuit IF / IFERROR
            if (upper == "IF")
            {
                var cond = ParseComparison();
                SkipCommaOrClose(out var hasMore1);
                if (!hasMore1) return EvalVal.Error("#ARGS!");
                var trueStart = _pos;
                if (cond.Type == EvalVal.Kind.Error) { SkipRemainingArgs(); return cond; }
                if (cond.AsBool())
                {
                    var res = ParseComparison();
                    SkipRemainingArgs();
                    return res;
                }
                SkipSingleArg();
                SkipCommaOrClose(out var hasMore2);
                if (!hasMore2) return EvalVal.FromBool(false);
                var falseRes = ParseComparison();
                SkipRemainingArgs();
                return falseRes;
            }

            if (upper == "IFERROR")
            {
                var first = ParseComparison();
                SkipCommaOrClose(out var hasMore);
                if (!hasMore) return first;
                var fallback = ParseComparison();
                SkipRemainingArgs();
                return first.Type == EvalVal.Kind.Error ? fallback : first;
            }

            // Parse raw argument slices so range functions (SUM(A1:B5)) expand cleanly
            var argSlices = ReadArgSlices();
            List<EvalVal> ExpandNumericOrAll(bool skipNonNumeric)
            {
                var list = new List<EvalVal>();
                foreach (var slice in argSlices)
                {
                    var trimmed = slice.Trim();
                    if (TryParseRange(trimmed, defaultSheet, out var sh, out var r1, out var c1, out var r2, out var c2))
                    {
                        for (var r = Math.Min(r1, r2); r <= Math.Max(r1, r2); r++)
                        {
                            for (var c = Math.Min(c1, c2); c <= Math.Max(c1, c2); c++)
                            {
                                var v = wb.EvalCell(sh, r, c, visiting, cache);
                                if (v.Type == EvalVal.Kind.Empty) continue;
                                if (!skipNonNumeric || v.Type == EvalVal.Kind.Number || v.Type == EvalVal.Kind.Error)
                                    list.Add(v);
                            }
                        }
                    }
                    else
                    {
                        var v = new FormulaParser(wb, defaultSheet, trimmed, visiting, cache).Evaluate();
                        if (!skipNonNumeric || v.Type != EvalVal.Kind.Empty) list.Add(v);
                    }
                }
                return list;
            }

            EvalVal EvalArg(int idx) => idx < argSlices.Count
                ? new FormulaParser(wb, defaultSheet, argSlices[idx].Trim(), visiting, cache).Evaluate()
                : EvalVal.Empty;

            switch (upper)
            {
                case "PI": return EvalVal.FromNumber(Math.PI);
                case "TODAY": return EvalVal.FromText(DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture));
                case "IFNA":
                {
                    var v = EvalArg(0);
                    return (v.Type == EvalVal.Kind.Error && v.Str == "#N/A") ? EvalArg(1) : v;
                }
                case "ROUNDUP":
                {
                    var n = EvalArg(0).AsNumber();
                    var d = argSlices.Count > 1 ? Math.Clamp((int)EvalArg(1).AsNumber(), 0, 10) : 0;
                    var factor = Math.Pow(10, d);
                    return EvalVal.FromNumber((n >= 0 ? Math.Ceiling(n * factor) : Math.Floor(n * factor)) / factor);
                }
                case "ROUNDDOWN":
                {
                    var n = EvalArg(0).AsNumber();
                    var d = argSlices.Count > 1 ? Math.Clamp((int)EvalArg(1).AsNumber(), 0, 10) : 0;
                    var factor = Math.Pow(10, d);
                    return EvalVal.FromNumber(Math.Truncate(n * factor) / factor);
                }
                case "STDEV" or "VAR":
                {
                    var nums = new List<double>();
                    foreach (var v in ExpandNumericOrAll(skipNonNumeric: true))
                    {
                        if (v.Type == EvalVal.Kind.Error) return v;
                        if (v.TryAsNumber(out var d)) nums.Add(d);
                    }
                    if (nums.Count < 2) return EvalVal.Error("#DIV/0!");
                    var mean = nums.Average();
                    var variance = nums.Sum(x => (x - mean) * (x - mean)) / (nums.Count - 1);
                    return EvalVal.FromNumber(upper == "STDEV" ? Math.Sqrt(variance) : variance);
                }
                case "PROPER":
                {
                    var text = EvalArg(0).AsText();
                    return EvalVal.FromText(CultureInfo.InvariantCulture.TextInfo.ToTitleCase(text.ToLowerInvariant()));
                }
                case "SUBSTITUTE":
                {
                    var src = EvalArg(0).AsText();
                    var oldTxt = EvalArg(1).AsText();
                    var newTxt = EvalArg(2).AsText();
                    return oldTxt.Length == 0 ? EvalVal.FromText(src) : EvalVal.FromText(src.Replace(oldTxt, newTxt, StringComparison.Ordinal));
                }
                case "AVERAGEIF":
                {
                    if (argSlices.Count < 2) return EvalVal.Error("#ARGS!");
                    if (!TryParseRange(argSlices[0].Trim(), defaultSheet, out var sh, out var r1, out var c1, out var r2, out var c2))
                        return EvalVal.Error("#VALUE!");
                    var criteria = EvalArg(1).AsText();
                    int avgSh = sh, ar1 = r1, ac1 = c1;
                    if (argSlices.Count >= 3 && TryParseRange(argSlices[2].Trim(), defaultSheet, out var pSh, out var pR1, out var pC1, out _, out _))
                    {
                        avgSh = pSh; ar1 = pR1; ac1 = pC1;
                    }
                    var sum = 0.0;
                    var cnt = 0;
                    for (var r = Math.Min(r1, r2); r <= Math.Max(r1, r2); r++)
                        for (var c = Math.Min(c1, c2); c <= Math.Max(c1, c2); c++)
                        {
                            var cv = wb.EvalCell(sh, r, c, visiting, cache);
                            if (!MatchesCriteria(cv, criteria)) continue;
                            var tv = wb.EvalCell(avgSh, ar1 + (r - Math.Min(r1, r2)), ac1 + (c - Math.Min(c1, c2)), visiting, cache);
                            if (tv.TryAsNumber(out var d)) { sum += d; cnt++; }
                        }
                    return cnt == 0 ? EvalVal.Error("#DIV/0!") : EvalVal.FromNumber(sum / cnt);
                }
                case "VLOOKUP":
                {
                    if (argSlices.Count < 3) return EvalVal.Error("#ARGS!");
                    var key = EvalArg(0);
                    if (!TryParseRange(argSlices[1].Trim(), defaultSheet, out var sh, out var r1, out var c1, out var r2, out var c2))
                        return EvalVal.Error("#VALUE!");
                    var colOffset = (int)EvalArg(2).AsNumber();
                    if (colOffset < 1 || c1 + colOffset - 1 > Math.Max(c1, c2)) return EvalVal.Error("#REF!");
                    for (var r = Math.Min(r1, r2); r <= Math.Max(r1, r2); r++)
                    {
                        var candidate = wb.EvalCell(sh, r, Math.Min(c1, c2), visiting, cache);
                        if (CompareValues(candidate, key) == 0)
                            return wb.EvalCell(sh, r, Math.Min(c1, c2) + colOffset - 1, visiting, cache);
                    }
                    return EvalVal.Error("#N/A");
                }
                case "MATCH":
                {
                    if (argSlices.Count < 2) return EvalVal.Error("#ARGS!");
                    var key = EvalArg(0);
                    if (!TryParseRange(argSlices[1].Trim(), defaultSheet, out var sh, out var r1, out var c1, out var r2, out var c2))
                        return EvalVal.Error("#VALUE!");
                    var idx = 0;
                    for (var r = Math.Min(r1, r2); r <= Math.Max(r1, r2); r++)
                        for (var c = Math.Min(c1, c2); c <= Math.Max(c1, c2); c++)
                        {
                            idx++;
                            if (CompareValues(wb.EvalCell(sh, r, c, visiting, cache), key) == 0)
                                return EvalVal.FromNumber(idx);
                        }
                    return EvalVal.Error("#N/A");
                }
                case "INDEX":
                {
                    if (argSlices.Count < 2) return EvalVal.Error("#ARGS!");
                    if (!TryParseRange(argSlices[0].Trim(), defaultSheet, out var sh, out var r1, out var c1, out var r2, out var c2))
                        return EvalVal.Error("#VALUE!");
                    var rowIdx = Math.Max(1, (int)EvalArg(1).AsNumber());
                    var colIdx = argSlices.Count > 2 ? Math.Max(1, (int)EvalArg(2).AsNumber()) : 1;
                    var rr = Math.Min(r1, r2) + rowIdx - 1;
                    var cc = Math.Min(c1, c2) + colIdx - 1;
                    if (rr > Math.Max(r1, r2) || cc > Math.Max(c1, c2)) return EvalVal.Error("#REF!");
                    return wb.EvalCell(sh, rr, cc, visiting, cache);
                }
                case "SUM":
                {
                    var vals = ExpandNumericOrAll(skipNonNumeric: true);
                    var sum = 0.0;
                    foreach (var v in vals)
                    {
                        if (v.Type == EvalVal.Kind.Error) return v;
                        if (v.TryAsNumber(out var d)) sum += d;
                    }
                    return EvalVal.FromNumber(sum);
                }
                case "AVERAGE" or "AVG":
                {
                    var nums = new List<double>();
                    foreach (var v in ExpandNumericOrAll(skipNonNumeric: true))
                    {
                        if (v.Type == EvalVal.Kind.Error) return v;
                        if (v.TryAsNumber(out var d)) nums.Add(d);
                    }
                    return nums.Count == 0 ? EvalVal.Error("#DIV/0!") : EvalVal.FromNumber(nums.Average());
                }
                case "MIN":
                {
                    var nums = new List<double>();
                    foreach (var v in ExpandNumericOrAll(skipNonNumeric: true))
                    {
                        if (v.Type == EvalVal.Kind.Error) return v;
                        if (v.TryAsNumber(out var d)) nums.Add(d);
                    }
                    return EvalVal.FromNumber(nums.Count == 0 ? 0 : nums.Min());
                }
                case "MAX":
                {
                    var nums = new List<double>();
                    foreach (var v in ExpandNumericOrAll(skipNonNumeric: true))
                    {
                        if (v.Type == EvalVal.Kind.Error) return v;
                        if (v.TryAsNumber(out var d)) nums.Add(d);
                    }
                    return EvalVal.FromNumber(nums.Count == 0 ? 0 : nums.Max());
                }
                case "MEDIAN":
                {
                    var nums = new List<double>();
                    foreach (var v in ExpandNumericOrAll(skipNonNumeric: true))
                    {
                        if (v.Type == EvalVal.Kind.Error) return v;
                        if (v.TryAsNumber(out var d)) nums.Add(d);
                    }
                    if (nums.Count == 0) return EvalVal.Error("#NUM!");
                    nums.Sort();
                    var m = nums.Count / 2;
                    return EvalVal.FromNumber(nums.Count % 2 == 1 ? nums[m] : (nums[m - 1] + nums[m]) / 2.0);
                }
                case "COUNT":
                {
                    var count = ExpandNumericOrAll(skipNonNumeric: true).Count(v => v.TryAsNumber(out _));
                    return EvalVal.FromNumber(count);
                }
                case "COUNTA":
                {
                    var count = ExpandNumericOrAll(skipNonNumeric: false).Count(v => v.Type != EvalVal.Kind.Empty && v.AsText().Length > 0);
                    return EvalVal.FromNumber(count);
                }
                case "ABS": return EvalVal.FromNumber(Math.Abs(EvalArg(0).AsNumber()));
                case "SQRT":
                {
                    var n = EvalArg(0).AsNumber();
                    return n < 0 ? EvalVal.Error("#NUM!") : EvalVal.FromNumber(Math.Sqrt(n));
                }
                case "POWER": return EvalVal.FromNumber(Math.Pow(EvalArg(0).AsNumber(), EvalArg(1).AsNumber()));
                case "MOD":
                {
                    var d = EvalArg(1).AsNumber();
                    return Math.Abs(d) < 1e-15 ? EvalVal.Error("#DIV/0!") : EvalVal.FromNumber(EvalArg(0).AsNumber() % d);
                }
                case "ROUND":
                {
                    var digits = argSlices.Count > 1 ? (int)Math.Round(EvalArg(1).AsNumber()) : 0;
                    return EvalVal.FromNumber(Math.Round(EvalArg(0).AsNumber(), Math.Clamp(digits, 0, 12), MidpointRounding.AwayFromZero));
                }
                case "INT" or "FLOOR": return EvalVal.FromNumber(Math.Floor(EvalArg(0).AsNumber()));
                case "CEILING": return EvalVal.FromNumber(Math.Ceiling(EvalArg(0).AsNumber()));
                case "LN": return EvalVal.FromNumber(Math.Log(EvalArg(0).AsNumber()));
                case "LOG10": return EvalVal.FromNumber(Math.Log10(EvalArg(0).AsNumber()));
                case "LOG":
                {
                    var n = EvalArg(0).AsNumber();
                    var b = argSlices.Count > 1 ? EvalArg(1).AsNumber() : 10.0;
                    return EvalVal.FromNumber(Math.Log(n, b));
                }
                case "EXP": return EvalVal.FromNumber(Math.Exp(EvalArg(0).AsNumber()));
                case "SIN": return EvalVal.FromNumber(Math.Sin(EvalArg(0).AsNumber()));
                case "COS": return EvalVal.FromNumber(Math.Cos(EvalArg(0).AsNumber()));
                case "TAN": return EvalVal.FromNumber(Math.Tan(EvalArg(0).AsNumber()));
                case "AND": return EvalVal.FromBool(ExpandNumericOrAll(false).All(v => v.AsBool()));
                case "OR": return EvalVal.FromBool(ExpandNumericOrAll(false).Any(v => v.AsBool()));
                case "NOT": return EvalVal.FromBool(!EvalArg(0).AsBool());
                case "CONCAT" or "CONCATENATE":
                    return EvalVal.FromText(string.Concat(ExpandNumericOrAll(false).Select(v => v.AsText())));
                case "LEN": return EvalVal.FromNumber(EvalArg(0).AsText().Length);
                case "UPPER": return EvalVal.FromText(EvalArg(0).AsText().ToUpperInvariant());
                case "LOWER": return EvalVal.FromText(EvalArg(0).AsText().ToLowerInvariant());
                case "TRIM": return EvalVal.FromText(EvalArg(0).AsText().Trim());
                case "LEFT":
                {
                    var t = EvalArg(0).AsText();
                    var n = argSlices.Count > 1 ? Math.Max(0, (int)EvalArg(1).AsNumber()) : 1;
                    return EvalVal.FromText(t[..Math.Min(n, t.Length)]);
                }
                case "RIGHT":
                {
                    var t = EvalArg(0).AsText();
                    var n = argSlices.Count > 1 ? Math.Max(0, (int)EvalArg(1).AsNumber()) : 1;
                    return EvalVal.FromText(t[Math.Max(0, t.Length - n)..]);
                }
                case "MID":
                {
                    var t = EvalArg(0).AsText();
                    var start = Math.Max(1, (int)EvalArg(1).AsNumber()) - 1;
                    var len = Math.Max(0, (int)EvalArg(2).AsNumber());
                    if (start >= t.Length) return EvalVal.FromText("");
                    return EvalVal.FromText(t.Substring(start, Math.Min(len, t.Length - start)));
                }
                case "SUMIF" or "COUNTIF":
                {
                    if (argSlices.Count < 2) return EvalVal.Error("#ARGS!");
                    if (!TryParseRange(argSlices[0].Trim(), defaultSheet, out var sh, out var r1, out var c1, out var r2, out var c2))
                        return EvalVal.Error("#VALUE!");
                    var criteria = EvalArg(1).AsText();
                    int sumSh = sh, sr1 = r1, sc1 = c1;
                    if (upper == "SUMIF" && argSlices.Count >= 3 &&
                        TryParseRange(argSlices[2].Trim(), defaultSheet, out var pSh, out var pR1, out var pC1, out _, out _))
                    {
                        sumSh = pSh; sr1 = pR1; sc1 = pC1;
                    }

                    var sum = 0.0;
                    var cnt = 0;
                    for (var r = Math.Min(r1, r2); r <= Math.Max(r1, r2); r++)
                    {
                        for (var c = Math.Min(c1, c2); c <= Math.Max(c1, c2); c++)
                        {
                            var cellVal = wb.EvalCell(sh, r, c, visiting, cache);
                            if (!MatchesCriteria(cellVal, criteria)) continue;
                            cnt++;
                            if (upper == "SUMIF")
                            {
                                var target = wb.EvalCell(sumSh, sr1 + (r - Math.Min(r1, r2)), sc1 + (c - Math.Min(c1, c2)), visiting, cache);
                                if (target.TryAsNumber(out var d)) sum += d;
                            }
                        }
                    }
                    return EvalVal.FromNumber(upper == "SUMIF" ? sum : cnt);
                }
                default: return EvalVal.Error("#NAME?");
            }
        }

        private static bool MatchesCriteria(EvalVal val, string criteria)
        {
            if (criteria.StartsWith(">=", StringComparison.Ordinal) && double.TryParse(criteria[2..], CultureInfo.InvariantCulture, out var ge))
                return val.TryAsNumber(out var n) && n >= ge;
            if (criteria.StartsWith("<=", StringComparison.Ordinal) && double.TryParse(criteria[2..], CultureInfo.InvariantCulture, out var le))
                return val.TryAsNumber(out var n) && n <= le;
            if (criteria.StartsWith("<>", StringComparison.Ordinal))
                return !string.Equals(val.AsText(), criteria[2..], StringComparison.OrdinalIgnoreCase);
            if (criteria.StartsWith('>') && double.TryParse(criteria[1..], CultureInfo.InvariantCulture, out var gt))
                return val.TryAsNumber(out var n) && n > gt;
            if (criteria.StartsWith('<') && double.TryParse(criteria[1..], CultureInfo.InvariantCulture, out var lt))
                return val.TryAsNumber(out var n) && n < lt;
            if (criteria.StartsWith('='))
                return string.Equals(val.AsText(), criteria[1..], StringComparison.OrdinalIgnoreCase);
            return string.Equals(val.AsText(), criteria, StringComparison.OrdinalIgnoreCase);
        }

        private List<string> ReadArgSlices()
        {
            var args = new List<string>();
            SkipWs();
            if (_pos < expr.Length && expr[_pos] == ')') { _pos++; return args; }
            var start = _pos;
            var depth = 0;
            var inQuote = false;
            while (_pos < expr.Length)
            {
                var ch = expr[_pos];
                if (ch == '"') inQuote = !inQuote;
                else if (!inQuote)
                {
                    if (ch == '(') depth++;
                    else if (ch == ')')
                    {
                        if (depth == 0)
                        {
                            args.Add(expr[start.._pos]);
                            _pos++;
                            return args;
                        }
                        depth--;
                    }
                    else if (ch == ',' && depth == 0)
                    {
                        args.Add(expr[start.._pos]);
                        _pos++;
                        start = _pos;
                        continue;
                    }
                }
                _pos++;
            }
            if (start <= expr.Length) args.Add(expr[start..]);
            return args;
        }

        private void SkipCommaOrClose(out bool hasMore)
        {
            SkipWs();
            if (_pos < expr.Length && expr[_pos] == ',') { _pos++; hasMore = true; return; }
            if (_pos < expr.Length && expr[_pos] == ')') { _pos++; hasMore = false; return; }
            hasMore = false;
        }

        private void SkipSingleArg()
        {
            var depth = 0;
            var inQuote = false;
            while (_pos < expr.Length)
            {
                var ch = expr[_pos];
                if (ch == '"') inQuote = !inQuote;
                else if (!inQuote)
                {
                    if (ch == '(') depth++;
                    else if (ch == ')') { if (depth == 0) return; depth--; }
                    else if (ch == ',' && depth == 0) return;
                }
                _pos++;
            }
        }

        private void SkipRemainingArgs()
        {
            var depth = 1;
            var inQuote = false;
            while (_pos < expr.Length && depth > 0)
            {
                var ch = expr[_pos];
                if (ch == '"') inQuote = !inQuote;
                else if (!inQuote)
                {
                    if (ch == '(') depth++;
                    else if (ch == ')') depth--;
                }
                _pos++;
            }
        }

        private string ReadTokenOrRef()
        {
            var start = _pos;
            if (_pos < expr.Length && expr[_pos] == '\'')
            {
                _pos++;
                while (_pos < expr.Length && expr[_pos] != '\'') _pos++;
                if (_pos < expr.Length) _pos++;
            }
            while (_pos < expr.Length && (char.IsLetterOrDigit(expr[_pos]) || expr[_pos] is '_' or '$' or '!' or '.'))
            {
                _pos++;
            }
            return expr[start.._pos];
        }

        private bool TryParseRange(string raw, int fallbackSheet, out int sheetIdx, out int r1, out int c1, out int r2, out int c2)
        {
            sheetIdx = fallbackSheet;
            r1 = c1 = r2 = c2 = 0;
            var colon = raw.IndexOf(':');
            if (colon <= 0 || colon >= raw.Length - 1) return false;
            var left = raw[..colon].Trim();
            var right = raw[(colon + 1)..].Trim();
            if (!TryParseCellRef(left, fallbackSheet, out sheetIdx, out r1, out c1)) return false;
            return TryParseCellRef(right, sheetIdx, out _, out r2, out c2);
        }

        private bool TryParseCellRef(string raw, int fallbackSheet, out int sheetIdx, out int row, out int col)
        {
            sheetIdx = fallbackSheet;
            row = 0;
            col = 0;
            var part = raw;
            var bang = raw.IndexOf('!');
            if (bang > 0)
            {
                var sheetName = raw[..bang].Trim('\'');
                sheetIdx = wb.Sheets.FindIndex(s => s.Name.Equals(sheetName, StringComparison.OrdinalIgnoreCase));
                if (sheetIdx < 0) return false;
                part = raw[(bang + 1)..];
            }

            part = part.Replace("$", "", StringComparison.Ordinal);
            var i = 0;
            while (i < part.Length && char.IsAsciiLetter(part[i]))
            {
                col = col * 26 + (char.ToUpperInvariant(part[i]) - 'A' + 1);
                i++;
            }
            if (col == 0 || i >= part.Length) return false;
            if (!int.TryParse(part[i..], out row) || row < 1) return false;
            return true;
        }

        private void SkipWs()
        {
            while (_pos < expr.Length && char.IsWhiteSpace(expr[_pos])) _pos++;
        }
    }
}
