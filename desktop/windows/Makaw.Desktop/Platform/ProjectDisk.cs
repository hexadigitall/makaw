using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Makaw.Desktop.Domain;
using Microsoft.Win32.SafeHandles;

namespace Makaw.Desktop.Platform;

internal readonly record struct ProjectFileId(uint Volume, ulong Index);
internal sealed record StudioProject(string Root, ProjectFileId Id);
internal sealed record StudioListing(StudioProject Project, FolderListing Folder);
internal sealed record StudioDocument(string Path, ProjectFileId Id, string Digest, StudioText Text);

// WD3C preview adapter: a user-chosen local NTFS directory, never a shell, index or
// synced workspace. Validate by handle before reading, and keep ancestors from ordinary
// rename/deletion while a read or a save is in progress.
internal static class ProjectDisk
{
    private const FileAttributes Disallowed = FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint | FileAttributes.Offline;
    private const uint GenericRead = 0x80000000, ListDirectory = 1, WriteData = 2, ReadAttributes = 0x80;
    private const FileShare ReadWriteDelete = FileShare.Read | FileShare.Write | FileShare.Delete;

    internal static StudioListing OpenProject(string root, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var canonical = Canonical(root);
        var volume = Path.GetPathRoot(canonical)!;
        var drive = new DriveInfo(volume);
        if (drive.DriveType != DriveType.Fixed || !string.Equals(drive.DriveFormat, "NTFS", StringComparison.OrdinalIgnoreCase))
            throw new StudioException(StudioFailure.UnsafeLocation);
        using var guard = new FolderGuard(canonical, canonical, expected: null);
        return new StudioListing(new StudioProject(canonical, guard.ProjectId), FolderBrowser.Read(canonical, canonical, token));
    }

    // Hold the selected directory identity through process creation, not just a preflight Exists call.
    internal static T WithProjectRoot<T>(StudioProject project, Func<string, T> start)
    {
        using var guard = new FolderGuard(project.Root, project.Root, project.Id);
        return start(project.Root);
    }

    internal static FolderListing ReadFolder(StudioProject project, string folder, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var canonical = Canonical(folder);
        using var guard = new FolderGuard(project.Root, canonical, project.Id);
        return FolderBrowser.Read(project.Root, canonical, token);
    }

    internal static StudioDocument ReadFile(StudioProject project, string path, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var canonical = TextPath(path);
        using var guard = new FolderGuard(project.Root, Path.GetDirectoryName(canonical)!, project.Id);
        using var handle = Open(canonical, GenericRead, FileShare.Read);
        var info = VerifyFile(handle, canonical);
        using var file = new FileStream(handle, FileAccess.Read);
        var bytes = ReadBytes(file);
        token.ThrowIfCancellationRequested();
        return new StudioDocument(canonical, info.Identity, Digest(bytes), StudioText.Decode(bytes));
    }

    internal static StudioDocument Save(StudioProject project, StudioDocument snapshot, string normalizedDraft, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var bytes = snapshot.Text.Encode(normalizedDraft);
        var path = TextPath(snapshot.Path);
        var parent = Path.GetDirectoryName(path)!;
        using var guard = new FolderGuard(project.Root, parent, project.Id);
        // Ask for write access but do not write into the original. Deny competing writes
        // while hashing and staging; ReplaceFile requires the target to share delete.
        using var target = Open(path, GenericRead | WriteData, FileShare.Read | FileShare.Delete);
        var original = VerifyFile(target, path);
        if ((original.FileAttributes & FileAttributes.ReadOnly) != 0) throw new UnauthorizedAccessException();
        using var source = new FileStream(target, FileAccess.Read);
        if (snapshot.Id != original.Identity || source.Length > StudioText.ByteLimit || Digest(ReadBytes(source)) != snapshot.Digest)
            throw new StudioException(StudioFailure.Changed);
        if (normalizedDraft == snapshot.Text.Value) return snapshot;

        var temporary = Path.Combine(parent, $".makaw-{Guid.NewGuid():N}.tmp");
        var created = false;
        try
        {
            ProjectFileId writtenId;
            using (var staged = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                created = true;
                writtenId = VerifyFile(staged.SafeFileHandle, temporary).Identity;
                staged.Write(bytes);
                staged.Flush(flushToDisk: true);
            }
            token.ThrowIfCancellationRequested();
            // Recheck the name as close as possible to replacement. ReplaceFile still takes
            // pathnames; a hostile simultaneous rename in this last interval is not qualified.
            using var current = Open(path, ReadAttributes, ReadWriteDelete);
            var actual = VerifyFile(current, path);
            if (actual.Identity != original.Identity) throw new StudioException(StudioFailure.Changed);
            if ((actual.FileAttributes & FileAttributes.ReadOnly) != 0) throw new UnauthorizedAccessException();
            File.Replace(temporary, path, destinationBackupFileName: null, ignoreMetadataErrors: false);
            created = false;
            return new StudioDocument(path, writtenId, Digest(bytes), snapshot.Text with { Value = normalizedDraft });
        }
        finally
        {
            if (created)
            {
                try { File.Delete(temporary); }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                { System.Diagnostics.Debug.WriteLine($"Studio scratch cleanup: 0x{ex.HResult:X8}"); }
            }
        }
    }

    private static string TextPath(string path)
    {
        var canonical = Canonical(path);
        if (!StudioText.Supports(canonical)) throw new StudioException(StudioFailure.Unsupported);
        return canonical;
    }

    private static string Canonical(string path)
    {
        if (path.Length < 3 || !char.IsAsciiLetter(path[0]) || path[1] != ':' || path[2] != '\\' ||
            path.AsSpan(2).IndexOfAny(':', '/', '\0') >= 0)
            throw new StudioException(StudioFailure.UnsafeLocation);
        var canonical = Path.TrimEndingDirectorySeparator(path);
        if (Path.GetFullPath(canonical) != canonical || canonical[3..].Split('\\').Any(part => part.EndsWith('.') || part.EndsWith(' ')))
            throw new StudioException(StudioFailure.UnsafeLocation);
        return char.ToUpperInvariant(canonical[0]) + canonical[1..];
    }

    private static byte[] ReadBytes(FileStream source)
    {
        if (source.Length > StudioText.ByteLimit) throw new StudioException(StudioFailure.TooLarge);
        var bytes = new byte[(int)source.Length];
        source.ReadExactly(bytes);
        if (source.ReadByte() != -1) throw new StudioException(StudioFailure.Changed);
        return bytes;
    }

    private static string Digest(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes));

    private sealed class FolderGuard : IDisposable
    {
        private readonly List<SafeFileHandle> _handles = [];
        internal ProjectFileId ProjectId { get; }

        internal FolderGuard(string project, string folder, ProjectFileId? expected)
        {
            var prefix = Path.EndsInDirectorySeparator(project) ? project : project + '\\';
            if (folder != project && !folder.StartsWith(prefix, StringComparison.Ordinal))
                throw new StudioException(StudioFailure.UnsafeLocation);
            var components = new Stack<DirectoryInfo>();
            for (DirectoryInfo? node = new(folder); node is not null; node = node.Parent) components.Push(node);
            try
            {
                foreach (var node in components)
                {
                    var name = Path.TrimEndingDirectorySeparator(node.FullName);
                    if (node.Parent is not null && FileExclusionFilter.ShouldExclude(node.Name))
                        throw new StudioException(StudioFailure.UnsafeLocation);
                    // Attribute-only handles do not participate in NTFS sharing;
                    // request directory read access so an ordinary rename/delete is denied.
                    var handle = Open(name, ListDirectory, FileShare.Read | FileShare.Write);
                    _handles.Add(handle);
                    var info = Verify(handle, name);
                    if ((info.FileAttributes & FileAttributes.Directory) == 0) throw new StudioException(StudioFailure.UnsafeLocation);
                    if (name == project) ProjectId = info.Identity;
                }
                if (ProjectId == default || (expected is { } id && ProjectId != id)) throw new StudioException(StudioFailure.Changed);
            }
            catch { Dispose(); throw; }
        }

        public void Dispose()
        {
            for (var i = _handles.Count - 1; i >= 0; i--) _handles[i].Dispose();
            _handles.Clear();
        }
    }

    private static FileInfoByHandle VerifyFile(SafeFileHandle handle, string path)
    {
        var info = Verify(handle, path);
        if ((info.FileAttributes & FileAttributes.Directory) != 0 || info.NumberOfLinks != 1)
            throw new StudioException(StudioFailure.UnsafeLocation);
        return info;
    }

    private static FileInfoByHandle Verify(SafeFileHandle handle, string path)
    {
        if (!GetFileInformationByHandle(handle, out var info)) throw OpenError();
        // Windows can mark a drive root hidden/system; this does not make it a relink.
        var disallowed = path.Length == 3 ? FileAttributes.ReparsePoint | FileAttributes.Offline : Disallowed;
        if ((info.FileAttributes & disallowed) != 0) throw new StudioException(StudioFailure.UnsafeLocation);
        var actual = new StringBuilder(path.Length + 10);
        var length = GetFinalPathNameByHandle(handle, actual, (uint)actual.Capacity, 0);
        if (length == 0) throw OpenError();
        if (length >= (uint)actual.Capacity || !string.Equals(actual.ToString(), @"\\?\" + path, StringComparison.Ordinal))
            throw new StudioException(StudioFailure.UnsafeLocation);
        return info;
    }

    private static SafeFileHandle Open(string path, uint access, FileShare share)
    {
        const uint openExisting = 3, backupSemantics = 0x02000000, openReparsePoint = 0x00200000;
        var handle = CreateFile(@"\\?\" + path, access, share, 0, openExisting, backupSemantics | openReparsePoint, 0);
        if (!handle.IsInvalid) return handle;
        var error = OpenError();
        handle.Dispose();
        throw error;
    }

    private static Exception OpenError()
    {
        var code = Marshal.GetLastWin32Error();
        return code switch
        {
            2 => new FileNotFoundException(),
            3 => new DirectoryNotFoundException(),
            5 or 19 => new UnauthorizedAccessException(),
            _ => new IOException(new Win32Exception(code).Message, unchecked((int)0x80070000) | code),
        };
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct FileInfoByHandle
    {
        internal FileAttributes FileAttributes;
        private uint creationLow, creationHigh, accessLow, accessHigh, writeLow, writeHigh, volume, sizeHigh, sizeLow;
        internal uint NumberOfLinks;
        private uint indexHigh, indexLow;
        internal ProjectFileId Identity => new(volume, ((ulong)indexHigh << 32) | indexLow);
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = false, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(string fileName, uint access, FileShare share, nint security, uint mode, uint flags, nint template);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInfoByHandle info);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandle(SafeFileHandle handle, StringBuilder path, uint length, uint flags);
}
