using System.Buffers.Binary;
using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record MailMessageRecord(
    string From,
    string To,
    string Cc,
    string Subject,
    string Date,
    string Body,
    IReadOnlyList<string> Attachments);

/// <summary>
/// Pure-.NET Mail &amp; PIM parser/serializer supporting full CRUD + Save for EML, MBOX, VCF, and ICS,
/// plus pure-.NET OLE2 CFBF MAPI extraction for Outlook .msg / .oft templates.
/// </summary>
internal static class MailAndPimService
{
    static MailAndPimService()
    {
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
    }

    // ---------- 1. RFC 5322 EML Parser & Serializer ----------

    internal static MailMessageRecord ParseEml(string raw)
    {
        if (string.IsNullOrWhiteSpace(raw))
            return new("", "", "", "(Empty Message)", "", "", []);

        var norm = raw.Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');
        var sep = norm.IndexOf("\n\n", StringComparison.Ordinal);
        var rawHeaders = sep >= 0 ? norm[..sep] : norm;
        var rawBody = sep >= 0 ? norm[(sep + 2)..] : "";

        var headers = ParseHeaders(rawHeaders);
        headers.TryGetValue("from", out var from);
        headers.TryGetValue("to", out var to);
        headers.TryGetValue("cc", out var cc);
        headers.TryGetValue("subject", out var subject);
        headers.TryGetValue("date", out var date);
        headers.TryGetValue("content-type", out var contentType);
        headers.TryGetValue("content-transfer-encoding", out var cte);

        var attachments = new List<string>();
        var body = ExtractMimeBodyText(rawBody, contentType ?? "", cte ?? "", attachments);

        return new MailMessageRecord(
            DecodeRfc2047(from ?? ""),
            DecodeRfc2047(to ?? ""),
            DecodeRfc2047(cc ?? ""),
            DecodeRfc2047(string.IsNullOrWhiteSpace(subject) ? "(No Subject)" : subject),
            date ?? "",
            body.Trim(),
            attachments);
    }

    internal static string SerializeEml(MailMessageRecord msg)
    {
        var sb = new StringBuilder();
        sb.Append($"From: {(string.IsNullOrWhiteSpace(msg.From) ? "user@makaw.local" : SingleLine(msg.From))}\r\n");
        sb.Append($"To: {SingleLine(msg.To)}\r\n");
        if (!string.IsNullOrWhiteSpace(msg.Cc))
            sb.Append($"Cc: {SingleLine(msg.Cc)}\r\n");
        sb.Append($"Subject: {SingleLine(string.IsNullOrWhiteSpace(msg.Subject) ? "(No Subject)" : msg.Subject)}\r\n");
        sb.Append($"Date: {(string.IsNullOrWhiteSpace(msg.Date) ? DateTimeOffset.UtcNow.ToString("R") : SingleLine(msg.Date))}\r\n");
        sb.Append("MIME-Version: 1.0\r\n");
        sb.Append("Content-Type: text/plain; charset=\"utf-8\"\r\n");
        sb.Append("Content-Transfer-Encoding: 8bit\r\n\r\n");
        sb.Append((msg.Body ?? "").Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n').Replace("\n", "\r\n", StringComparison.Ordinal));
        sb.Append("\r\n");
        return sb.ToString();
    }

    internal static void SaveEml(string path, MailMessageRecord msg)
    {
        if (FileExclusionFilter.ShouldExclude(path))
            throw new ReaderException("Destination path is excluded by Makaw privacy rules.");
        AtomicWriteText(path, SerializeEml(msg));
    }

    // ---------- 2. RFC 4155 MBOX Parser & Serializer ----------

    internal static IReadOnlyList<MailMessageRecord> ParseMbox(string raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return [];
        var norm = raw.Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');
        var chunks = new List<StringBuilder>();
        StringBuilder? current = null;

        foreach (var line in norm.Split('\n'))
        {
            if (line.StartsWith("From ", StringComparison.Ordinal) &&
                (current is null || line.Contains('@') || Regex.IsMatch(line, @"^From \S+\s+")))
            {
                current = new StringBuilder();
                chunks.Add(current);
                continue;
            }
            if (current is null)
            {
                current = new StringBuilder();
                chunks.Add(current);
            }
            var unescaped = line.StartsWith(">From ", StringComparison.Ordinal) ? line[1..] : line;
            current.AppendLine(unescaped);
        }

        var list = new List<MailMessageRecord>(chunks.Count);
        foreach (var sb in chunks)
        {
            var text = sb.ToString().Trim();
            if (text.Length > 0) list.Add(ParseEml(text));
        }
        return list;
    }

    internal static string SerializeMbox(IReadOnlyList<MailMessageRecord> messages)
    {
        var sb = new StringBuilder();
        foreach (var msg in messages)
        {
            var senderToken = ExtractEnvelopeSender(msg.From);
            var envDate = DateTimeOffset.UtcNow.ToString("ddd MMM dd HH:mm:ss yyyy", System.Globalization.CultureInfo.InvariantCulture);
            sb.Append($"From {senderToken} {envDate}\n");
            var eml = SerializeEml(msg).Replace("\r\n", "\n", StringComparison.Ordinal);
            foreach (var line in eml.Split('\n'))
            {
                sb.Append(line.StartsWith("From ", StringComparison.Ordinal) ? ">" + line : line);
                sb.Append('\n');
            }
            sb.Append('\n');
        }
        return sb.ToString();
    }

    internal static void SaveMbox(string path, IReadOnlyList<MailMessageRecord> messages)
    {
        if (FileExclusionFilter.ShouldExclude(path))
            throw new ReaderException("Destination path is excluded by Makaw privacy rules.");
        AtomicWriteText(path, SerializeMbox(messages));
    }

    // ---------- 3. VCF & ICS Full CRUD Writers ----------

    internal static string SerializeVcf(IReadOnlyList<PimContact> contacts)
    {
        var sb = new StringBuilder();
        foreach (var c in contacts)
        {
            var name = string.IsNullOrWhiteSpace(c.FullName) ? "Unnamed Contact" : SingleLine(c.FullName);
            sb.Append("BEGIN:VCARD\r\n");
            sb.Append("VERSION:3.0\r\n");
            sb.Append($"FN:{EscapeVCard(name)}\r\n");
            sb.Append($"N:;{EscapeVCard(name)};;;\r\n");
            if (!string.IsNullOrWhiteSpace(c.Email)) sb.Append($"EMAIL;TYPE=INTERNET:{SingleLine(c.Email)}\r\n");
            if (!string.IsNullOrWhiteSpace(c.Phone)) sb.Append($"TEL;TYPE=CELL:{SingleLine(c.Phone)}\r\n");
            if (!string.IsNullOrWhiteSpace(c.Organization)) sb.Append($"ORG:{EscapeVCard(c.Organization)}\r\n");
            if (!string.IsNullOrWhiteSpace(c.Title)) sb.Append($"TITLE:{EscapeVCard(c.Title)}\r\n");
            if (!string.IsNullOrWhiteSpace(c.Url)) sb.Append($"URL:{SingleLine(c.Url)}\r\n");
            if (!string.IsNullOrWhiteSpace(c.Note)) sb.Append($"NOTE:{EscapeVCard(c.Note)}\r\n");
            sb.Append("END:VCARD\r\n");
        }
        return sb.ToString();
    }

    internal static void SaveVcf(string path, IReadOnlyList<PimContact> contacts)
    {
        if (FileExclusionFilter.ShouldExclude(path))
            throw new ReaderException("Destination path is excluded by Makaw privacy rules.");
        AtomicWriteText(path, SerializeVcf(contacts));
    }

    internal static string SerializeIcs(IReadOnlyList<PimEvent> events)
    {
        var sb = new StringBuilder();
        sb.Append("BEGIN:VCALENDAR\r\n");
        sb.Append("VERSION:2.0\r\n");
        sb.Append("PRODID:-//Makaw//Folio PIM 3.10//EN\r\n");
        var stamp = DateTimeOffset.UtcNow.ToString("yyyyMMddTHHmmssZ");
        for (var i = 0; i < events.Count; i++)
        {
            var ev = events[i];
            sb.Append("BEGIN:VEVENT\r\n");
            sb.Append($"UID:makaw-{i + 1}-{stamp}@makaw.local\r\n");
            sb.Append($"DTSTAMP:{stamp}\r\n");
            sb.Append($"SUMMARY:{EscapeVCard(string.IsNullOrWhiteSpace(ev.Summary) ? "Untitled Event" : ev.Summary)}\r\n");
            if (!string.IsNullOrWhiteSpace(ev.Start)) sb.Append($"DTSTART:{SingleLine(ev.Start)}\r\n");
            if (!string.IsNullOrWhiteSpace(ev.End)) sb.Append($"DTEND:{SingleLine(ev.End)}\r\n");
            if (!string.IsNullOrWhiteSpace(ev.Location)) sb.Append($"LOCATION:{EscapeVCard(ev.Location)}\r\n");
            if (!string.IsNullOrWhiteSpace(ev.Description)) sb.Append($"DESCRIPTION:{EscapeVCard(ev.Description)}\r\n");
            if (!string.IsNullOrWhiteSpace(ev.Url)) sb.Append($"URL:{SingleLine(ev.Url)}\r\n");
            sb.Append("END:VEVENT\r\n");
        }
        sb.Append("END:VCALENDAR\r\n");
        return sb.ToString();
    }

    internal static void SaveIcs(string path, IReadOnlyList<PimEvent> events)
    {
        if (FileExclusionFilter.ShouldExclude(path))
            throw new ReaderException("Destination path is excluded by Makaw privacy rules.");
        AtomicWriteText(path, SerializeIcs(events));
    }

    // ---------- 4. Pure-.NET OLE2 CFBF Outlook .msg / .oft Reader ----------

    internal static MailMessageRecord ReadOutlookMsg(Stream source)
    {
        using var ms = new MemoryStream();
        source.CopyTo(ms);
        var data = ms.ToArray();
        if (data.Length < 512 ||
            data[0] != 0xD0 || data[1] != 0xCF || data[2] != 0x11 || data[3] != 0xE0 ||
            data[4] != 0xA1 || data[5] != 0xB1 || data[6] != 0x1A || data[7] != 0xE1)
        {
            throw new ReaderException("File is not a valid OLE2 Compound Binary Outlook .msg/.oft container.");
        }

        var sectorShift = (int)BinaryPrimitives.ReadUInt16LittleEndian(data.AsSpan(30, 2));
        var sectorSize = 1 << Math.Clamp(sectorShift, 9, 12);
        var miniSectorShift = (int)BinaryPrimitives.ReadUInt16LittleEndian(data.AsSpan(32, 2));
        var miniSectorSize = 1 << Math.Clamp(miniSectorShift, 6, 9);
        var fatCount = BinaryPrimitives.ReadInt32LittleEndian(data.AsSpan(44, 4));
        var dirStart = BinaryPrimitives.ReadInt32LittleEndian(data.AsSpan(48, 4));
        var miniCutoff = BinaryPrimitives.ReadInt32LittleEndian(data.AsSpan(56, 4));
        var miniFatStart = BinaryPrimitives.ReadInt32LittleEndian(data.AsSpan(60, 4));

        var fat = ReadFat(data, sectorSize, Math.Clamp(fatCount, 0, 109));
        var dirBytes = ReadSectorChain(data, fat, dirStart, sectorSize, maxBytes: 4 * 1024 * 1024);
        var streams = ParseDirectoryStreams(dirBytes);

        byte[]? miniContainer = null;
        var rootEntry = streams.FirstOrDefault(s => s.ObjType == 5);
        if (rootEntry.Name is not null && rootEntry.StartSector >= 0 && rootEntry.Size > 0)
            miniContainer = ReadSectorChain(data, fat, rootEntry.StartSector, sectorSize, Math.Min(rootEntry.Size, 8 * 1024 * 1024));
        var miniFat = miniFatStart >= 0
            ? BytesToIntArray(ReadSectorChain(data, fat, miniFatStart, sectorSize, 1024 * 1024))
            : [];

        string subject = "", from = "", to = "", cc = "", body = "", htmlBody = "";
        var attachments = new List<string>();

        foreach (var entry in streams)
        {
            if (entry.ObjType != 2 || entry.Size <= 0 || entry.Size > 8 * 1024 * 1024) continue;
            var name = entry.Name;
            if (!name.StartsWith("__substg1.0_", StringComparison.OrdinalIgnoreCase)) continue;

            var payload = (entry.Size < miniCutoff && miniContainer is not null && miniFat.Length > 0)
                ? ReadMiniChain(miniContainer, miniFat, entry.StartSector, miniSectorSize, entry.Size)
                : ReadSectorChain(data, fat, entry.StartSector, sectorSize, entry.Size);

            var isUnicode = name.EndsWith("001F", StringComparison.OrdinalIgnoreCase);
            var isAnsi = name.EndsWith("001E", StringComparison.OrdinalIgnoreCase);
            if (!isUnicode && !isAnsi) continue;

            var propId = name.Length >= 16 ? name.Substring(12, 4).ToUpperInvariant() : "";
            var text = (isUnicode ? Encoding.Unicode.GetString(payload) : Encoding.GetEncoding(1252).GetString(payload)).TrimEnd('\0');

            switch (propId)
            {
                case "0037": subject = text; break;
                case "0C1A": if (string.IsNullOrEmpty(from)) from = text; break;
                case "0C1F": from = string.IsNullOrEmpty(from) ? text : $"{from} <{text}>"; break;
                case "0E04": to = text; break;
                case "0E03": cc = text; break;
                case "1000": body = text; break;
                case "1013": htmlBody = text; break;
                case "3707": case "3704":
                    if (text.Length > 0 && !attachments.Contains(text)) attachments.Add(text);
                    break;
            }
        }

        if (string.IsNullOrWhiteSpace(body) && !string.IsNullOrWhiteSpace(htmlBody))
        {
            var blocks = TechnicalMarkupService.BuildPreviewBlocks("html", htmlBody);
            body = string.Join("\n\n", blocks.Select(b => b.Text));
        }

        return new MailMessageRecord(
            from,
            to,
            cc,
            string.IsNullOrWhiteSpace(subject) ? "(Outlook Message)" : subject,
            "",
            body.Trim(),
            attachments);
    }

    private static int[] ReadFat(byte[] data, int sectorSize, int count)
    {
        var list = new List<int>(count * (sectorSize / 4));
        for (var i = 0; i < count; i++)
        {
            var sec = BinaryPrimitives.ReadInt32LittleEndian(data.AsSpan(76 + i * 4, 4));
            if (sec < 0) break;
            var offset = (sec + 1) * sectorSize;
            if (offset + sectorSize > data.Length) break;
            for (var p = 0; p < sectorSize; p += 4)
                list.Add(BinaryPrimitives.ReadInt32LittleEndian(data.AsSpan(offset + p, 4)));
        }
        return [.. list];
    }

    private static int[] BytesToIntArray(byte[] bytes)
    {
        var arr = new int[bytes.Length / 4];
        for (var i = 0; i < arr.Length; i++)
            arr[i] = BinaryPrimitives.ReadInt32LittleEndian(bytes.AsSpan(i * 4, 4));
        return arr;
    }

    private static byte[] ReadSectorChain(byte[] data, int[] fat, int startSector, int sectorSize, long maxBytes)
    {
        using var outMs = new MemoryStream();
        var visited = new HashSet<int>();
        var cur = startSector;
        while (cur >= 0 && cur < fat.Length && outMs.Length < maxBytes && visited.Add(cur))
        {
            var offset = (cur + 1) * sectorSize;
            if (offset < 0 || offset >= data.Length) break;
            var take = (int)Math.Min(sectorSize, Math.Min(data.Length - offset, maxBytes - outMs.Length));
            outMs.Write(data, offset, take);
            cur = fat[cur];
        }
        return outMs.ToArray();
    }

    private static byte[] ReadMiniChain(byte[] miniContainer, int[] miniFat, int startSector, int miniSize, long totalSize)
    {
        using var outMs = new MemoryStream();
        var visited = new HashSet<int>();
        var cur = startSector;
        while (cur >= 0 && cur < miniFat.Length && outMs.Length < totalSize && visited.Add(cur))
        {
            var offset = cur * miniSize;
            if (offset < 0 || offset >= miniContainer.Length) break;
            var take = (int)Math.Min(miniSize, Math.Min(miniContainer.Length - offset, totalSize - outMs.Length));
            outMs.Write(miniContainer, offset, take);
            cur = miniFat[cur];
        }
        return outMs.ToArray();
    }

    private readonly record struct OleDirEntry(string Name, byte ObjType, int StartSector, long Size);

    private static List<OleDirEntry> ParseDirectoryStreams(byte[] dirBytes)
    {
        var list = new List<OleDirEntry>();
        for (var off = 0; off + 128 <= dirBytes.Length; off += 128)
        {
            var nameLen = BinaryPrimitives.ReadUInt16LittleEndian(dirBytes.AsSpan(off + 64, 2));
            var objType = dirBytes[off + 66];
            if (objType == 0 || nameLen < 2 || nameLen > 64) continue;
            var name = Encoding.Unicode.GetString(dirBytes, off, nameLen - 2).TrimEnd('\0');
            var start = BinaryPrimitives.ReadInt32LittleEndian(dirBytes.AsSpan(off + 116, 4));
            var size = BinaryPrimitives.ReadUInt32LittleEndian(dirBytes.AsSpan(off + 120, 4));
            list.Add(new(name, objType, start, size));
        }
        return list;
    }

    // ---------- Helpers ----------

    private static Dictionary<string, string> ParseHeaders(string rawHeaders)
    {
        var unfolded = Regex.Replace(rawHeaders, @"\n[ \t]+", " ");
        var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var line in unfolded.Split('\n'))
        {
            var colon = line.IndexOf(':');
            if (colon <= 0) continue;
            var key = line[..colon].Trim();
            var val = line[(colon + 1)..].Trim();
            if (!map.ContainsKey(key)) map[key] = val;
        }
        return map;
    }

    private static string ExtractMimeBodyText(string body, string contentType, string cte, List<string> attachments)
    {
        var bm = Regex.Match(contentType, @"boundary\s*=\s*""?([^""\s;]+)""?", RegexOptions.IgnoreCase);
        if (!bm.Success)
        {
            var decoded = TechnicalMarkupService.DecodeMimeBody(body, cte);
            if (contentType.Contains("text/html", StringComparison.OrdinalIgnoreCase))
            {
                var blocks = TechnicalMarkupService.BuildPreviewBlocks("html", decoded);
                return string.Join("\n\n", blocks.Select(b => b.Text));
            }
            return decoded;
        }

        var boundary = "--" + bm.Groups[1].Value;
        string? plainText = null;
        string? htmlText = null;
        foreach (var chunk in body.Split(boundary, StringSplitOptions.None))
        {
            var part = chunk.TrimStart('\n');
            if (part.Length == 0 || part.StartsWith("--", StringComparison.Ordinal)) continue;
            var sep = part.IndexOf("\n\n", StringComparison.Ordinal);
            if (sep < 0) continue;
            var pHeaders = ParseHeaders(part[..sep]);
            var pBody = part[(sep + 2)..].TrimEnd('\n');
            pHeaders.TryGetValue("content-type", out var pType);
            pHeaders.TryGetValue("content-transfer-encoding", out var pCte);
            pHeaders.TryGetValue("content-disposition", out var pDisp);

            if (!string.IsNullOrEmpty(pDisp) && pDisp.Contains("attachment", StringComparison.OrdinalIgnoreCase))
            {
                var fn = Regex.Match(pDisp + ";" + (pType ?? ""), @"(?:filename|name)\s*=\s*""?([^""\s;]+)""?", RegexOptions.IgnoreCase);
                attachments.Add(fn.Success ? fn.Groups[1].Value : "attachment");
                continue;
            }

            if ((pType ?? "").Contains("multipart/", StringComparison.OrdinalIgnoreCase))
            {
                var nested = ExtractMimeBodyText(pBody, pType ?? "", pCte ?? "", attachments);
                if (!string.IsNullOrWhiteSpace(nested)) plainText ??= nested;
            }
            else if ((pType ?? "").Contains("text/html", StringComparison.OrdinalIgnoreCase))
            {
                var decodedHtml = TechnicalMarkupService.DecodeMimeBody(pBody, pCte ?? "");
                var blocks = TechnicalMarkupService.BuildPreviewBlocks("html", decodedHtml);
                htmlText ??= string.Join("\n\n", blocks.Select(b => b.Text));
            }
            else if (string.IsNullOrWhiteSpace(pType) || pType.Contains("text/plain", StringComparison.OrdinalIgnoreCase))
            {
                plainText ??= TechnicalMarkupService.DecodeMimeBody(pBody, pCte ?? "");
            }
        }
        return plainText ?? htmlText ?? "";
    }

    internal static string DecodeRfc2047(string input)
    {
        if (string.IsNullOrEmpty(input) || !input.Contains("=?", StringComparison.Ordinal)) return input;
        return Regex.Replace(input, @"=\?([^?]+)\?([BQ])\?([^?]*)\?=", m =>
        {
            var charset = m.Groups[1].Value;
            var mode = m.Groups[2].Value.ToUpperInvariant();
            var payload = m.Groups[3].Value;
            try
            {
                var enc = Encoding.GetEncoding(charset);
                if (mode == "B") return enc.GetString(Convert.FromBase64String(payload));
                var qp = payload.Replace('_', ' ');
                var rawBytes = new List<byte>(qp.Length);
                for (var i = 0; i < qp.Length; i++)
                {
                    if (qp[i] == '=' && i + 2 < qp.Length &&
                        int.TryParse(qp.AsSpan(i + 1, 2), System.Globalization.NumberStyles.HexNumber, null, out var b))
                    {
                        rawBytes.Add((byte)b);
                        i += 2;
                    }
                    else rawBytes.Add((byte)qp[i]);
                }
                return enc.GetString(rawBytes.ToArray());
            }
            catch { return m.Value; }
        }, RegexOptions.IgnoreCase);
    }

    private static string ExtractEnvelopeSender(string from)
    {
        var m = Regex.Match(from ?? "", @"[\w.+-]+@[\w.-]+\.\w+");
        return m.Success ? m.Value : "makaw@makaw.local";
    }

    private static string EscapeVCard(string s) =>
        (s ?? "").Replace("\\", "\\\\", StringComparison.Ordinal)
                 .Replace("\r\n", "\\n", StringComparison.Ordinal)
                 .Replace("\n", "\\n", StringComparison.Ordinal)
                 .Replace(";", "\\;", StringComparison.Ordinal)
                 .Replace(",", "\\,", StringComparison.Ordinal);

    private static string SingleLine(string s) =>
        (s ?? "").Replace('\r', ' ').Replace('\n', ' ').Trim();

    private static void AtomicWriteText(string path, string text)
    {
        var dir = Path.GetDirectoryName(path) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".makaw-tmp-{Guid.NewGuid():N}");
        File.WriteAllText(tmp, text, new UTF8Encoding(false));
        File.Move(tmp, path, overwrite: true);
    }
}
