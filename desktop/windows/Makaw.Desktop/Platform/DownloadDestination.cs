using System.ComponentModel;
using System.Runtime.InteropServices;
using Makaw.Desktop.Domain;
using Microsoft.Win32.SafeHandles;

namespace Makaw.Desktop.Platform;

internal sealed class DownloadLocationException(string message) : IOException(message);

// A single transfer owns this lease. WebView2 writes under a newly created sibling
// directory, with the final leaf name/extension, so NTFS publication is a rename,
// not a copy. This also preserves any security streams attached by the engine.
internal sealed class DownloadDestination
{
    private const string Prefix = ".makaw-download-";
    private readonly List<SafeFileHandle> _directories = [];
    private readonly string _stage;
    private readonly DownloadStageJournal? _journal;
    private bool _stageCreated;

    private DownloadDestination(string folder, string name, DownloadStageJournal? journal)
    {
        FinalPath = Path.Combine(folder, name);
        _stage = Path.Combine(folder, Prefix + Guid.NewGuid().ToString("N"));
        StagedPath = Path.Combine(_stage, name);
        _journal = journal;
    }

    internal string FinalPath { get; }
    internal string StagedPath { get; }
    internal string StagePath => _stage;

    internal static DownloadDestination Create(string folder, string name, DownloadStageJournal? journal = null)
    {
        if (!BrowserDownloadName.IsAllowed(name)) throw new DownloadLocationException("This filename is not supported.");
        var full = ValidateLocalNtfsPath(folder);

        var lease = new DownloadDestination(full, ResolveUniqueName(full, name), journal);
        if (lease.StagedPath.Length + ".crdownload".Length >= 260)
            throw new DownloadLocationException("The save path is too long. Choose a folder closer to the drive root.");
        try
        {
            var ancestors = new Stack<string>();
            for (DirectoryInfo? dir = new(full); dir is not null; dir = dir.Parent) ancestors.Push(dir.FullName);
            // No delete sharing while in use: the selected directory chain cannot
            // be switched out by an ordinary rename. Inspect each no-follow handle.
            foreach (var ancestor in ancestors) lease._directories.Add(HoldDirectory(ancestor));
            RequireVacant(lease.FinalPath);
            journal?.Record(lease._stage);
            if (!CreateDirectoryW(lease._stage, IntPtr.Zero)) throw new Win32Exception(Marshal.GetLastWin32Error());
            lease._stageCreated = true;
            lease._directories.Add(lease._stageHandle = HoldDirectory(lease._stage));
            File.SetAttributes(lease._stage, File.GetAttributes(lease._stage) | FileAttributes.Hidden);
            return lease;
        }
        catch
        {
            bool cleaned;
            try { cleaned = lease.Discard(); }
            finally { lease.ReleaseHandles(); }
            if (!cleaned)
                throw new DownloadLocationException("Couldn't prepare the location or remove its staging folder. Inspect the chosen folder before retrying.");
            throw;
        }
    }

    internal void Commit(long received, long total)
    {
        // Never publish bytes until WebView2 reports Completed and the staging file
        // independently matches the reported count (and the expected size if known).
        var file = new FileInfo(StagedPath);
        if (!file.Exists || (file.Attributes & (FileAttributes.ReparsePoint | FileAttributes.Directory)) != 0 ||
            received < 0 || file.Length != received || (total >= 0 && total != received))
            throw new DownloadLocationException("The saved bytes could not be verified. No file was saved.");
        RequireVacant(FinalPath);
        // Intentionally no MOVEFILE_REPLACE_EXISTING and no MOVEFILE_COPY_ALLOWED.
        if (!MoveFileExW(StagedPath, FinalPath, 0))
        {
            var error = Marshal.GetLastWin32Error();
            if (error is 80 or 183) throw Conflict();
            throw new Win32Exception(error);
        }
    }

    internal bool Discard()
    {
        try
        {
            if (!_stageCreated)
            {
                _journal?.Remove(_stage);
                return true;
            }
            if (_stageHandle is null) _directories.Add(_stageHandle = HoldDirectory(_stage));
            if ((File.GetAttributes(_stage) & FileAttributes.ReparsePoint) != 0) return false;
            foreach (var entry in Directory.EnumerateFileSystemEntries(_stage))
            {
                // This is a fresh, app-owned directory; never recurse, follow a
                // link, or remove anything from the user-chosen directory itself.
                if ((File.GetAttributes(entry) & (FileAttributes.ReparsePoint | FileAttributes.Directory)) != 0) return false;
                File.Delete(entry);
            }
            // Windows won't remove the staging directory while our lease is open.
            ReleaseStageHandle();
            Directory.Delete(_stage, recursive: false);
            _stageCreated = false;
            _journal?.Remove(_stage);
            return true;
        }
        catch (Win32Exception ex) when (ex.NativeErrorCode is 2 or 3) { _stageCreated = false; _journal?.Remove(_stage); return true; }
        catch (DirectoryNotFoundException) { _stageCreated = false; _journal?.Remove(_stage); return true; }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or Win32Exception) { return false; }
        finally
        {
            // Exceptions from locked files may be transient; hold the chain until
            // the final cleanup attempt is finished by the caller.
            if (!_stageCreated) ReleaseHandles();
        }
    }

    internal static bool IsOwnedStageLeaf(string leaf)
    {
        if (leaf.Length != Prefix.Length + 32 || !leaf.StartsWith(Prefix, StringComparison.Ordinal)) return false;
        foreach (var ch in leaf.AsSpan(Prefix.Length))
        {
            if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f'))) return false;
        }
        return true;
    }

    internal static StageRecoveryResult TryRecoverStage(string stagePath)
    {
        string full;
        try { full = ValidateLocalNtfsPath(stagePath); }
        catch (Exception ex) when (ex is DownloadLocationException or ArgumentException or NotSupportedException)
        {
            return StageRecoveryResult.Refused;
        }

        var leaf = Path.GetFileName(full);
        var parent = Path.GetDirectoryName(full);
        if (parent is null || parent.Length < 3 || !IsOwnedStageLeaf(leaf))
            return StageRecoveryResult.Refused;

        for (var attempt = 0; attempt < 5; attempt++)
        {
            var handles = new List<SafeFileHandle>();
            SafeFileHandle? stageHandle = null;
            try
            {
                var ancestors = new Stack<string>();
                for (DirectoryInfo? dir = new(parent); dir is not null; dir = dir.Parent) ancestors.Push(dir.FullName);
                foreach (var ancestor in ancestors) handles.Add(HoldDirectory(ancestor));
                stageHandle = HoldDirectory(full);
                foreach (var entry in Directory.EnumerateFileSystemEntries(full))
                {
                    if ((File.GetAttributes(entry) & (FileAttributes.ReparsePoint | FileAttributes.Directory)) != 0)
                        return StageRecoveryResult.Refused;
                }
                foreach (var entry in Directory.EnumerateFileSystemEntries(full))
                    File.Delete(entry);
                stageHandle.Dispose();
                stageHandle = null;
                Directory.Delete(full, recursive: false);
                return StageRecoveryResult.Cleaned;
            }
            catch (Win32Exception ex) when (ex.NativeErrorCode is 2 or 3) { return StageRecoveryResult.Missing; }
            catch (DirectoryNotFoundException) { return StageRecoveryResult.Missing; }
            catch (DownloadLocationException) { return StageRecoveryResult.Refused; }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or Win32Exception)
            {
                if (attempt == 4) return StageRecoveryResult.Locked;
            }
            finally
            {
                stageHandle?.Dispose();
                foreach (var handle in handles) handle.Dispose();
            }
            Thread.Sleep(150);
        }
        return StageRecoveryResult.Locked;
    }

    private static string ResolveUniqueName(string folder, string fileName)
    {
        var candidate = Path.Combine(folder, fileName);
        if (!File.Exists(candidate) && !Directory.Exists(candidate)) return fileName;
        var stem = Path.GetFileNameWithoutExtension(fileName);
        var ext = Path.GetExtension(fileName);
        for (var i = 1; i <= 500; i++)
        {
            var next = $"{stem} ({i}){ext}";
            if (!File.Exists(Path.Combine(folder, next)) && !Directory.Exists(Path.Combine(folder, next)))
                return next;
        }
        return $"{stem}-{Guid.NewGuid():N}{ext}";
    }

    private static string ValidateLocalNtfsPath(string path)
    {
        // Exclude UNC, device paths, alternate streams, drive-relative paths and
        // normalization tricks while supporting local Fixed/Removable drives (NTFS, exFAT, FAT32, ReFS).
        if (path.Length < 3 || !char.IsAsciiLetter(path[0]) || path[1] != ':' || path[2] != '\\' ||
            path.Contains('/') || path.AsSpan(2).Contains(':')) throw LocalFolderError();
        var original = Path.TrimEndingDirectorySeparator(path);
        var full = Path.TrimEndingDirectorySeparator(Path.GetFullPath(path));
        if (!string.Equals(original, full, StringComparison.OrdinalIgnoreCase) || full[3..].Split('\\').Any(part =>
            part.EndsWith('.') || part.EndsWith(' ') || BrowserDownloadName.IsDeviceName(part))) throw LocalFolderError();
        var drive = new DriveInfo(Path.GetPathRoot(full)!);
        if (drive.DriveType is not (DriveType.Fixed or DriveType.Removable) || !drive.IsReady)
            throw LocalFolderError();
        return full;
    }

    internal async Task<bool> DiscardAsync()
    {
        try
        {
            for (var i = 0; i < 10; i++)
            {
                if (Discard()) return true;
                await Task.Delay(120).ConfigureAwait(false);
            }
            return false;
        }
        finally { ReleaseHandles(); }
    }

    private void ReleaseStageHandle()
    {
        // _stageHandle is included last only when its open succeeded.
        if (_stageHandle is not { } handle) return;
        _stageHandle = null;
        _directories.Remove(handle);
        handle.Dispose();
    }

    private SafeFileHandle? _stageHandle;

    private void ReleaseHandles()
    {
        foreach (var handle in _directories) handle.Dispose();
        _directories.Clear();
        _stageHandle = null;
    }

    private static void RequireVacant(string path)
    {
        try { _ = File.GetAttributes(path); }
        catch (FileNotFoundException) { return; }
        throw Conflict();
    }

    private static DownloadLocationException Conflict() => new("A file or folder with this name already exists. Nothing was replaced.");
    private static DownloadLocationException LocalFolderError() => new("Choose an ordinary folder on a local NTFS drive, not a link or network location.");

    private static SafeFileHandle HoldDirectory(string path)
    {
        const uint listDirectory = 1, readAttributes = 0x80, openExisting = 3, openReparsePoint = 0x00200000, backupSemantics = 0x02000000;
        // Read-attributes alone doesn't participate in NTFS delete sharing.
        var handle = CreateFileW(path, listDirectory | readAttributes, FileShare.Read | FileShare.Write, IntPtr.Zero,
            openExisting, openReparsePoint | backupSemantics, IntPtr.Zero);
        if (handle.IsInvalid)
        {
            var error = Marshal.GetLastWin32Error();
            handle.Dispose();
            throw new Win32Exception(error);
        }
        // FILE_ATTRIBUTE_TAG_INFO (9): two DWORDs, no variable-length payload.
        if (!GetFileInformationByHandleEx(handle, 9, out var tag, 8))
        {
            var error = Marshal.GetLastWin32Error();
            handle.Dispose();
            throw new Win32Exception(error);
        }
        if ((tag.Attributes & FileAttributes.Directory) == 0 || (tag.Attributes & FileAttributes.ReparsePoint) != 0)
        {
            handle.Dispose();
            throw LocalFolderError();
        }
        return handle;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct AttributeTagInfo { public FileAttributes Attributes; public uint Tag; }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, FileShare share, IntPtr security,
        uint creation, uint flags, IntPtr template);
    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandleEx(SafeFileHandle file, int kind, out AttributeTagInfo info, uint size);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CreateDirectoryW(string path, IntPtr security);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool MoveFileExW(string source, string destination, uint flags);
}
