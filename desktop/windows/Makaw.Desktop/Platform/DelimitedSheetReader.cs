using System.Text;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

// Bounded, read-only data intake. The caller provides the authorized file handle.
// A CSV uses commas; TSV uses tabs with the same double-quote rules. No guessing.
internal static class DelimitedSheetReader
{
    internal const int MaxBytes = 8 * 1024 * 1024;
    internal const int MaxCharacters = 3 * 1024 * 1024;
    internal const int MaxRows = 10_000;
    internal const int MaxColumns = 256;
    internal const int MaxFields = 120_000;
    internal const int MaxFieldCharacters = 8_192;
    private static readonly UTF8Encoding Utf8 = new(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true);
    private static ReadOnlySpan<byte> Utf8Bom => [0xEF, 0xBB, 0xBF];
    private enum State { Start, Text, Quoted, AfterQuote }

    internal static DelimitedSheet Read(string name, Stream source, CancellationToken token = default)
    {
        token.ThrowIfCancellationRequested();
        if (FileExclusionFilter.ShouldExclude(name))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules. Choose another spreadsheet.");
        var (delimiter, format) = Path.GetExtension(name).ToLowerInvariant() switch
        {
            ".csv" => (',', "CSV"),
            ".tsv" => ('\t', "TSV"),
            _ => throw new ReaderException("Choose a CSV or TSV file."),
        };
        if (!source.CanRead || !source.CanSeek) throw new ArgumentException("A readable, seekable file is required.", nameof(source));
        var position = source.Position;
        try
        {
            if (source.Length > MaxBytes) throw Limit(format);
            source.Position = 0;
            using var data = new MemoryStream((int)source.Length);
            Span<byte> buffer = stackalloc byte[8192];
            while (true)
            {
                token.ThrowIfCancellationRequested();
                var count = source.Read(buffer[..Math.Min(buffer.Length, MaxBytes + 1 - (int)data.Length)]);
                if (count == 0) break;
                if (data.Length + count > MaxBytes) throw Limit(format);
                data.Write(buffer[..count]);
            }
            ReadOnlySpan<byte> bytes = data.GetBuffer().AsSpan(0, (int)data.Length);
            if (bytes.StartsWith(Utf8Bom)) bytes = bytes[Utf8Bom.Length..];
            if (Utf8.GetCharCount(bytes) > MaxCharacters) throw Limit(format);
            token.ThrowIfCancellationRequested();
            return Parse(Utf8.GetString(bytes), delimiter, format, token);
        }
        catch (DecoderFallbackException)
        {
            throw new ReaderException($"This {format} is not valid UTF-8. Export a UTF-8 copy and try again.");
        }
        finally { source.Position = position; }
    }

    private static DelimitedSheet Parse(string input, char delimiter, string format, CancellationToken token)
    {
        var rows = new List<string[]>();
        var fields = new List<string>();
        var field = new StringBuilder();
        var widest = 0;
        var totalFields = 0;
        var state = State.Start;
        for (var i = 0; i < input.Length; i++)
        {
            if ((i & 1023) == 0) token.ThrowIfCancellationRequested();
            var ch = input[i];
            if (char.IsControl(ch) && ch is not ('\t' or '\r' or '\n'))
                throw Malformed("unexpected control character");
            if (state == State.Quoted)
            {
                if (ch == '"') state = State.AfterQuote;
                else Append(ch);
                continue;
            }
            if (state == State.AfterQuote && ch == '"')
            {
                Append('"');
                state = State.Quoted;
                continue;
            }
            if (ch == delimiter)
            {
                EndField();
                continue;
            }
            if (ch is '\r' or '\n')
            {
                if (ch == '\r' && i + 1 < input.Length && input[i + 1] == '\n') i++;
                EndRow();
                continue;
            }
            if (state == State.AfterQuote) throw Malformed("expected a delimiter or record break after the closing quote");
            if (ch == '"')
            {
                if (state != State.Start) throw Malformed("a quote appeared inside an unquoted field");
                state = State.Quoted;
            }
            else
            {
                Append(ch);
                state = State.Text;
            }
        }
        if (state == State.Quoted) throw Malformed("the quoted field is not closed");
        if (state != State.Start || fields.Count != 0) EndRow();
        token.ThrowIfCancellationRequested();
        return new DelimitedSheet(rows.ToArray(), widest);

        void Append(char ch)
        {
            if (field.Length == MaxFieldCharacters) throw Limit(format);
            field.Append(ch);
        }

        void EndField()
        {
            if (fields.Count == MaxColumns || totalFields == MaxFields) throw Limit(format);
            fields.Add(field.ToString());
            totalFields++;
            field.Clear();
            state = State.Start;
        }

        void EndRow()
        {
            if (rows.Count == MaxRows) throw Limit(format);
            EndField();
            widest = Math.Max(widest, fields.Count);
            rows.Add(fields.ToArray());
            fields.Clear();
        }

        ReaderException Malformed(string reason) => new(
            $"Invalid {format} at row {rows.Count + 1}, column {fields.Count + 1}: {reason}.");
    }

    private static ReaderException Limit(string format) => new(
        $"This {format} exceeds the preview’s spreadsheet limits. Choose a smaller copy.");
}
