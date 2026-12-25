using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Makaw.Desktop.Domain;
using Microsoft.Win32.SafeHandles;

namespace Makaw.Desktop.Platform;

internal sealed record DocxReader(FileReference Source, string ContentHash, DocxDocument Content)
{
    internal static Task<DocxReader> OpenAsync(FileReference source, string? selectedRoot, CancellationToken token)
        => Task.Run(async () =>
        {
            var directory = Path.GetDirectoryName(source.Path) ?? throw new ReaderException("Choose a DOCX on a local drive.");
            var volume = Path.GetPathRoot(source.Path);
            if (volume is not { Length: 3 } || !char.IsAsciiLetter(volume[0]) || volume[1] != ':' || source.Path.AsSpan(2).Contains(':'))
                throw new ReaderException("Choose a DOCX on a local drive, not a network path or alternate stream.");
            var root = selectedRoot ?? directory;
            FolderBrowser.CheckFile(root, source.Path);
            // Read only the file the caller chose, never a redirected target. Keep
            // the same non-write/non-delete-sharing handle for parsing and hashing.
            using var stream = new FileStream(source.Path, FileMode.Open, FileAccess.Read, FileShare.Read, 64 * 1024, FileOptions.Asynchronous);
            var path = new StringBuilder(32_768);
            var length = GetFinalPathNameByHandle(stream.SafeFileHandle, path, (uint)path.Capacity, 0);
            if (length == 0 || length >= path.Capacity ||
                !string.Equals(path.ToString(), @"\\?\" + source.Path, StringComparison.OrdinalIgnoreCase))
                throw new UnauthorizedAccessException();
            FolderBrowser.CheckFile(root, source.Path);
            var content = DocxBodyReader.Read(source.Title, stream, token);
            stream.Position = 0;
            var hash = Convert.ToHexString(await SHA256.HashDataAsync(stream, token).ConfigureAwait(false));
            return new DocxReader(source, hash, content);
        }, token);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandle(SafeFileHandle file, StringBuilder path, uint capacity, uint flags);
}
