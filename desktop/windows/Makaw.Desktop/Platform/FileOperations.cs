using System.Runtime.InteropServices;
using System.Text;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Safe local file and folder CRUD helpers for Makaw Documents Library,
/// respecting FileExclusionFilter and using the Windows Recycle Bin for deletes.
/// </summary>
internal static class FileOperations
{
    private const uint FoDelete = 0x0003;
    private const ushort FofAllowUndo = 0x0040;
    private const ushort FofNoConfirmation = 0x0010;
    private const ushort FofNoErrorUi = 0x0400;
    private const ushort FofSilent = 0x0004;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct ShFileOpStruct
    {
        public nint hwnd;
        public uint wFunc;
        public string pFrom;
        public string? pTo;
        public ushort fFlags;
        [MarshalAs(UnmanagedType.Bool)]
        public bool fAnyOperationsAborted;
        public nint hNameMappings;
        public string? lpszProgressTitle;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern int SHFileOperation(ref ShFileOpStruct lpFileOp);

    internal static string ValidateSingleName(string rawName)
    {
        var name = (rawName ?? "").Trim();
        if (name.Length == 0)
            throw new ReaderException("Name cannot be empty.");
        if (name is "." or ".." || name.Contains('\\') || name.Contains('/'))
            throw new ReaderException("Enter a valid file or folder name without path separators.");
        if (name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0)
            throw new ReaderException("Name contains characters not allowed by Windows.");
        if (FileExclusionFilter.ShouldExclude(name))
            throw new ReaderException("That filename is excluded by Makaw’s privacy rules.");
        return name;
    }

    internal static string CreateFolder(string parentDir, string rawName)
    {
        var name = ValidateSingleName(rawName);
        var full = EnsureUniquePath(parentDir, name, isDirectory: true);
        Directory.CreateDirectory(full);
        return full;
    }

    internal static string CreateTextFile(string parentDir, string rawName, string initialContent)
    {
        var name = ValidateSingleName(rawName);
        var full = EnsureUniquePath(parentDir, name, isDirectory: false);
        File.WriteAllText(full, initialContent ?? "", new UTF8Encoding(false));
        return full;
    }

    internal static string RenameItem(string fullPath, string newRawName)
    {
        var cleanName = ValidateSingleName(newRawName);
        var parent = Path.GetDirectoryName(fullPath)
            ?? throw new ReaderException("Unable to resolve parent directory.");
        var dest = Path.Combine(parent, cleanName);

        if (string.Equals(fullPath, dest, StringComparison.OrdinalIgnoreCase))
        {
            if (string.Equals(fullPath, dest, StringComparison.Ordinal))
                return fullPath;
            // Case-only rename on NTFS needs an intermediate hop.
            var hop = Path.Combine(parent, $".makaw-rename-{Guid.NewGuid():N}");
            if (Directory.Exists(fullPath))
            {
                Directory.Move(fullPath, hop);
                Directory.Move(hop, dest);
            }
            else
            {
                File.Move(fullPath, hop);
                File.Move(hop, dest);
            }
            return dest;
        }

        if (File.Exists(dest) || Directory.Exists(dest))
            throw new ReaderException($"An item named “{cleanName}” already exists in this folder.");

        if (Directory.Exists(fullPath))
            Directory.Move(fullPath, dest);
        else if (File.Exists(fullPath))
            File.Move(fullPath, dest);
        else
            throw new FileNotFoundException("Item no longer exists.", fullPath);

        return dest;
    }

    internal static string DuplicateFile(string fullPath)
    {
        if (!File.Exists(fullPath))
            throw new FileNotFoundException("Only existing files can be duplicated.", fullPath);
        if (FileExclusionFilter.ShouldExclude(fullPath))
            throw new ReaderException("Excluded files cannot be duplicated.");

        var parent = Path.GetDirectoryName(fullPath)
            ?? throw new ReaderException("Unable to resolve parent directory.");
        var stem = Path.GetFileNameWithoutExtension(fullPath);
        var ext = Path.GetExtension(fullPath);
        var candidate = Path.Combine(parent, $"{stem} (Copy){ext}");
        var n = 2;
        while (File.Exists(candidate) || Directory.Exists(candidate))
        {
            candidate = Path.Combine(parent, $"{stem} (Copy {n}){ext}");
            n++;
        }

        File.Copy(fullPath, candidate, overwrite: false);
        return candidate;
    }

    internal static IReadOnlyList<string> CopyOrMoveItems(IReadOnlyList<string> sourcePaths, string destinationDir, bool move)
    {
        if (!Directory.Exists(destinationDir))
            throw new DirectoryNotFoundException($"Destination folder not found: {destinationDir}");

        var destFull = Path.GetFullPath(destinationDir);
        var results = new List<string>(sourcePaths.Count);
        foreach (var raw in sourcePaths)
        {
            if (string.IsNullOrWhiteSpace(raw)) continue;
            var srcFull = Path.GetFullPath(raw);
            if (FileExclusionFilter.ShouldExclude(srcFull)) continue;

            var isDir = Directory.Exists(srcFull);
            var isFile = !isDir && File.Exists(srcFull);
            if (!isDir && !isFile) continue;

            var name = Path.GetFileName(srcFull.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
            if (string.IsNullOrEmpty(name)) continue;

            if (isDir)
            {
                var sep = Path.DirectorySeparatorChar;
                if (string.Equals(srcFull, destFull, StringComparison.OrdinalIgnoreCase) ||
                    destFull.StartsWith(srcFull + sep, StringComparison.OrdinalIgnoreCase))
                {
                    throw new ReaderException($"Cannot {(move ? "move" : "copy")} “{name}” into itself or a subfolder.");
                }
            }

            var target = Path.Combine(destFull, name);
            if (move && string.Equals(srcFull, target, StringComparison.OrdinalIgnoreCase))
            {
                results.Add(target);
                continue;
            }

            if (File.Exists(target) || Directory.Exists(target))
            {
                target = EnsureUniquePath(destFull, name, isDir);
            }

            if (move)
            {
                if (isDir) Directory.Move(srcFull, target);
                else File.Move(srcFull, target);
            }
            else
            {
                if (isDir) CopyDirectoryRecursive(srcFull, target);
                else File.Copy(srcFull, target, overwrite: false);
            }
            results.Add(target);
        }
        return results;
    }

    private static void CopyDirectoryRecursive(string sourceDir, string targetDir)
    {
        Directory.CreateDirectory(targetDir);
        foreach (var file in Directory.GetFiles(sourceDir))
        {
            if (FileExclusionFilter.ShouldExclude(file)) continue;
            File.Copy(file, Path.Combine(targetDir, Path.GetFileName(file)), overwrite: false);
        }
        foreach (var sub in Directory.GetDirectories(sourceDir))
        {
            if (FileExclusionFilter.ShouldExclude(sub)) continue;
            CopyDirectoryRecursive(sub, Path.Combine(targetDir, Path.GetFileName(sub)));
        }
    }

    internal static void MoveToRecycleBin(string fullPath)
    {
        if (!File.Exists(fullPath) && !Directory.Exists(fullPath))
            throw new FileNotFoundException("Item could not be found.", fullPath);

        var op = new ShFileOpStruct
        {
            hwnd = 0,
            wFunc = FoDelete,
            pFrom = fullPath + "\0\0",
            pTo = null,
            fFlags = FofAllowUndo | FofNoConfirmation | FofNoErrorUi | FofSilent,
            fAnyOperationsAborted = false,
            hNameMappings = 0,
            lpszProgressTitle = null,
        };

        var rc = SHFileOperation(ref op);
        if (rc != 0 || op.fAnyOperationsAborted)
        {
            throw new ReaderException($"Windows couldn't move this item to the Recycle Bin (code {rc}).");
        }
    }

    private static string EnsureUniquePath(string parentDir, string name, bool isDirectory)
    {
        var candidate = Path.Combine(parentDir, name);
        if (!File.Exists(candidate) && !Directory.Exists(candidate))
            return candidate;

        var stem = isDirectory ? name : Path.GetFileNameWithoutExtension(name);
        var ext = isDirectory ? "" : Path.GetExtension(name);
        var index = 2;
        while (File.Exists(candidate) || Directory.Exists(candidate))
        {
            candidate = Path.Combine(parentDir, $"{stem} ({index}){ext}");
            index++;
        }
        return candidate;
    }
}
