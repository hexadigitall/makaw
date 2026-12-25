using System.Buffers.Binary;
using System.Runtime.InteropServices;
using System.Text;
using Makaw.Desktop.Domain;
using Windows.Storage;

namespace Makaw.Desktop.Platform;

internal sealed record AudioTagEdit(string Title, string Artist, string Album, string Genre, uint Year);

internal sealed record Id3v23Summary(
    bool HasId3v2,
    string Title,
    string Artist,
    string Album,
    string Genre,
    string Year,
    string TrackNumber,
    bool HasApicCover,
    int ApicBytes);

internal static class AudioTagEditor
{
    internal static async Task<(bool Success, string Message)> SaveTagsAsync(
        string filePath,
        AudioTagEdit edit,
        CancellationToken token = default)
    {
        try
        {
            token.ThrowIfCancellationRequested();
            if (string.IsNullOrWhiteSpace(filePath) || !File.Exists(filePath) || FileExclusionFilter.ShouldExclude(filePath))
                return (false, "Audio file could not be found or is excluded.");

            var file = await StorageFile.GetFileFromPathAsync(filePath).AsTask(token);
            var props = await file.Properties.GetMusicPropertiesAsync().AsTask(token);
            props.Title = edit.Title.Trim();
            props.Artist = edit.Artist.Trim();
            props.Album = edit.Album.Trim();
            props.Year = edit.Year;
            props.Genre.Clear();
            var genre = edit.Genre.Trim();
            if (genre.Length > 0) props.Genre.Add(genre);

            await props.SavePropertiesAsync().AsTask(token);
            return (true, $"Saved tags for {Path.GetFileName(filePath)}.");
        }
        catch (OperationCanceledException)
        {
            return (false, "Tag save was cancelled.");
        }
        catch (Exception ex) when (ex is COMException or UnauthorizedAccessException or IOException or NotSupportedException)
        {
            var ext = Path.GetExtension(filePath).ToLowerInvariant();
            if (ext == ".mp3")
                return WriteId3v23TagsAndArt(filePath, edit, null, 0);
            if (ext == ".wav")
                return (false, "WAV files do not support embedded Windows property tag writes. Convert to MP3, M4A, or FLAC to save tags.");
            return (false, $"Could not save tags: {ex.Message}");
        }
    }

    internal static (bool Success, string Message) WriteId3v23TagsAndArt(
        string mp3Path,
        AudioTagEdit edit,
        byte[]? coverJpegBytes = null,
        int trackNumber = 0)
    {
        try
        {
            if (string.IsNullOrWhiteSpace(mp3Path) || FileExclusionFilter.ShouldExclude(mp3Path) || !File.Exists(mp3Path))
                return (false, "MP3 file not found or excluded.");

            var full = Path.GetFullPath(mp3Path);
            var source = File.ReadAllBytes(full);
            var payloadOffset = GetExistingId3v2Length(source);

            using var frames = new MemoryStream();
            void WriteTextFrame(string frameId, string value)
            {
                var trimmed = value.Trim();
                if (string.IsNullOrEmpty(trimmed)) return;
                var textBytes = Encoding.Unicode.GetBytes(trimmed); // UTF-16LE
                var body = new byte[1 + 2 + textBytes.Length];
                body[0] = 0x01; // UTF-16 with BOM
                body[1] = 0xFF;
                body[2] = 0xFE;
                Buffer.BlockCopy(textBytes, 0, body, 3, textBytes.Length);
                WriteId3v23Frame(frames, frameId, body);
            }

            WriteTextFrame("TIT2", edit.Title);
            WriteTextFrame("TPE1", edit.Artist);
            WriteTextFrame("TALB", edit.Album);
            if (!string.IsNullOrWhiteSpace(edit.Genre)) WriteTextFrame("TCON", edit.Genre);
            if (edit.Year > 0) WriteTextFrame("TYER", edit.Year.ToString());
            if (trackNumber > 0) WriteTextFrame("TRCK", trackNumber.ToString());

            if (coverJpegBytes is { Length: > 0 })
            {
                var mime = LooksLikePng(coverJpegBytes) ? "image/png" : "image/jpeg";
                var mimeBytes = Encoding.ASCII.GetBytes(mime);
                var apic = new byte[1 + mimeBytes.Length + 1 + 1 + 1 + coverJpegBytes.Length];
                var idx = 0;
                apic[idx++] = 0x00; // ISO-8859-1 encoding for MIME + description
                Buffer.BlockCopy(mimeBytes, 0, apic, idx, mimeBytes.Length);
                idx += mimeBytes.Length;
                apic[idx++] = 0x00; // null-terminated MIME
                apic[idx++] = 0x03; // Picture type: Cover (front)
                apic[idx++] = 0x00; // Empty description null-terminator
                Buffer.BlockCopy(coverJpegBytes, 0, apic, idx, coverJpegBytes.Length);
                WriteId3v23Frame(frames, "APIC", apic);
            }

            var frameBytes = frames.ToArray();
            var header = new byte[10];
            header[0] = (byte)'I';
            header[1] = (byte)'D';
            header[2] = (byte)'3';
            header[3] = 3; // ID3v2.3
            header[4] = 0;
            header[5] = 0;
            WriteSyncSafeInt32(header.AsSpan(6, 4), frameBytes.Length);

            var tmpPath = full + ".id3tmp";
            using (var fs = new FileStream(tmpPath, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                fs.Write(header, 0, header.Length);
                fs.Write(frameBytes, 0, frameBytes.Length);
                if (source.Length > payloadOffset)
                    fs.Write(source, payloadOffset, source.Length - payloadOffset);
            }
            File.Move(tmpPath, full, overwrite: true);
            return (true, $"Embedded ID3v2.3 tags in {Path.GetFileName(full)}.");
        }
        catch (Exception ex)
        {
            return (false, $"Could not write ID3v2.3 tags: {ex.Message}");
        }
    }

    internal static Id3v23Summary ReadId3v23Summary(string mp3Path)
    {
        if (string.IsNullOrWhiteSpace(mp3Path) || !File.Exists(mp3Path))
            return new Id3v23Summary(false, "", "", "", "", "", "", false, 0);

        var bytes = File.ReadAllBytes(mp3Path);
        var tagLen = GetExistingId3v2Length(bytes);
        if (tagLen <= 10 || bytes.Length < tagLen)
            return new Id3v23Summary(false, "", "", "", "", "", "", false, 0);

        var major = bytes[3];
        var headerEnd = Math.Min(bytes.Length, 10 + ReadSyncSafeInt32(bytes.AsSpan(6, 4)));
        string title = "", artist = "", album = "", genre = "", year = "", track = "";
        var hasApic = false;
        var apicBytes = 0;

        var pos = 10;
        while (pos + 10 <= headerEnd)
        {
            if (bytes[pos] == 0) break; // Padding reached
            var id = Encoding.ASCII.GetString(bytes, pos, 4);
            var size = major == 4
                ? ReadSyncSafeInt32(bytes.AsSpan(pos + 4, 4))
                : BinaryPrimitives.ReadInt32BigEndian(bytes.AsSpan(pos + 4, 4));
            pos += 10;
            if (size <= 0 || pos + size > headerEnd) break;

            var payload = bytes.AsSpan(pos, size);
            switch (id)
            {
                case "TIT2": title = DecodeTextPayload(payload); break;
                case "TPE1": artist = DecodeTextPayload(payload); break;
                case "TALB": album = DecodeTextPayload(payload); break;
                case "TCON": genre = DecodeTextPayload(payload); break;
                case "TYER":
                case "TDRC": year = DecodeTextPayload(payload); break;
                case "TRCK": track = DecodeTextPayload(payload); break;
                case "APIC":
                    hasApic = true;
                    apicBytes = size;
                    break;
            }
            pos += size;
        }

        return new Id3v23Summary(true, title, artist, album, genre, year, track, hasApic, apicBytes);
    }

    private static int GetExistingId3v2Length(ReadOnlySpan<byte> data)
    {
        if (data.Length < 10 || data[0] != (byte)'I' || data[1] != (byte)'D' || data[2] != (byte)'3')
            return 0;
        var size = ReadSyncSafeInt32(data.Slice(6, 4));
        var footer = (data[5] & 0x10) != 0 ? 10 : 0;
        return Math.Min(data.Length, 10 + size + footer);
    }

    private static void WriteId3v23Frame(Stream dest, string frameId, ReadOnlySpan<byte> body)
    {
        Span<byte> hdr = stackalloc byte[10];
        Encoding.ASCII.GetBytes(frameId, hdr[..4]);
        BinaryPrimitives.WriteInt32BigEndian(hdr.Slice(4, 4), body.Length);
        hdr[8] = 0;
        hdr[9] = 0;
        dest.Write(hdr);
        dest.Write(body);
    }

    private static void WriteSyncSafeInt32(Span<byte> dest, int value)
    {
        dest[0] = (byte)((value >> 21) & 0x7F);
        dest[1] = (byte)((value >> 14) & 0x7F);
        dest[2] = (byte)((value >> 7) & 0x7F);
        dest[3] = (byte)(value & 0x7F);
    }

    private static int ReadSyncSafeInt32(ReadOnlySpan<byte> src) =>
        ((src[0] & 0x7F) << 21) | ((src[1] & 0x7F) << 14) | ((src[2] & 0x7F) << 7) | (src[3] & 0x7F);

    private static bool LooksLikePng(ReadOnlySpan<byte> data) =>
        data.Length >= 4 && data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47;

    private static string DecodeTextPayload(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 2) return "";
        var enc = payload[0];
        var body = payload[1..];
        string text = enc switch
        {
            0x01 when body.Length >= 2 && body[0] == 0xFF && body[1] == 0xFE => Encoding.Unicode.GetString(body[2..]),
            0x01 when body.Length >= 2 && body[0] == 0xFE && body[1] == 0xFF => Encoding.BigEndianUnicode.GetString(body[2..]),
            0x02 => Encoding.BigEndianUnicode.GetString(body),
            0x03 => Encoding.UTF8.GetString(body),
            _ => Encoding.Latin1.GetString(body),
        };
        return text.TrimEnd('\0').Trim();
    }
}
