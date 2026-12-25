using System.Diagnostics;
using System.Text;

namespace Makaw.Desktop.Platform;

internal enum StageRecoveryResult { Cleaned, Missing, Refused, Locked }

// Tracks active owned download staging directories in the profile so an abnormal
// exit leaves a recoverable record without touching unrelated user files.
internal sealed class DownloadStageJournal(string profileDirectory)
{
    private static readonly UTF8Encoding Utf8NoBom = new(encoderShouldEmitUTF8Identifier: false);
    private readonly object _gate = new();
    private readonly string _profileDirectory = profileDirectory;
    private readonly string _path = Path.Combine(profileDirectory, "download-stages.txt");

    internal void Record(string stagePath)
    {
        lock (_gate)
        {
            Directory.CreateDirectory(_profileDirectory);
            var lines = ReadLines();
            if (!lines.Contains(stagePath, StringComparer.OrdinalIgnoreCase))
            {
                lines.Add(stagePath);
                WriteLinesAtomic(lines);
            }
        }
    }

    internal void Remove(string stagePath)
    {
        lock (_gate)
        {
            if (!File.Exists(_path)) return;
            try
            {
                var lines = ReadLines();
                var removed = lines.RemoveAll(line => string.Equals(line, stagePath, StringComparison.OrdinalIgnoreCase));
                if (removed == 0) return;
                if (lines.Count == 0) DeleteJournalFile();
                else WriteLinesAtomic(lines);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                Debug.WriteLine($"Download stage journal remove: {ex.GetType().Name} (0x{ex.HResult:X8})");
            }
        }
    }

    internal int RecoverOrphans(Func<string, StageRecoveryResult>? recover = null)
    {
        recover ??= DownloadDestination.TryRecoverStage;
        lock (_gate)
        {
            if (!File.Exists(_path)) return 0;
            List<string> lines;
            try { lines = ReadLines(); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                Debug.WriteLine($"Download stage journal read: {ex.GetType().Name} (0x{ex.HResult:X8})");
                return 0;
            }

            if (lines.Count == 0)
            {
                TryDeleteJournalFile();
                return 0;
            }

            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var remaining = new List<string>();
            var cleaned = 0;
            foreach (var entry in lines)
            {
                if (!seen.Add(entry)) continue;
                switch (recover(entry))
                {
                    case StageRecoveryResult.Cleaned:
                        cleaned++;
                        break;
                    case StageRecoveryResult.Locked:
                        remaining.Add(entry);
                        break;
                }
            }

            try
            {
                if (remaining.Count == 0) DeleteJournalFile();
                else WriteLinesAtomic(remaining);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                Debug.WriteLine($"Download stage journal update: {ex.GetType().Name} (0x{ex.HResult:X8})");
            }

            return cleaned;
        }
    }

    private List<string> ReadLines()
    {
        if (!File.Exists(_path)) return [];
        var list = new List<string>();
        foreach (var raw in File.ReadAllLines(_path, Utf8NoBom))
        {
            var line = raw.Trim();
            if (line.Length > 0) list.Add(line);
        }
        return list;
    }

    private void WriteLinesAtomic(IReadOnlyList<string> lines)
    {
        var temp = Path.Combine(_profileDirectory, $"download-stages.tmp.{Guid.NewGuid():N}");
        try
        {
            using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
            using (var writer = new StreamWriter(stream, Utf8NoBom))
            {
                foreach (var line in lines) writer.WriteLine(line);
                writer.Flush();
                stream.Flush(flushToDisk: true);
            }
            File.Move(temp, _path, overwrite: true);
        }
        catch
        {
            try { if (File.Exists(temp)) File.Delete(temp); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            throw;
        }
    }

    private void DeleteJournalFile()
    {
        try { File.Delete(_path); }
        catch (FileNotFoundException) { }
        catch (DirectoryNotFoundException) { }
    }

    private void TryDeleteJournalFile()
    {
        try { DeleteJournalFile(); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Debug.WriteLine($"Download stage journal delete: {ex.GetType().Name} (0x{ex.HResult:X8})");
        }
    }
}
