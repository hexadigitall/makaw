using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace Makaw.Desktop.Platform;

internal static class LocalMusicFile
{
    // Keep one read-only handle through decoding; prevent a rename or a different
    // target from inheriting a selected library row between check and open.
    internal static FileStream Open(string selectedRoot, string path) =>
        OpenCore(selectedRoot, path, FileShare.Read);

    internal static FileStream OpenReadShared(string selectedRoot, string path) =>
        OpenCore(selectedRoot, path, FileShare.ReadWrite);

    private static FileStream OpenCore(string selectedRoot, string path, FileShare share)
    {
        FolderBrowser.CheckFile(selectedRoot, path);
        var stream = new FileStream(path, FileMode.Open, FileAccess.Read, share, 64 * 1024, FileOptions.Asynchronous);
        try
        {
            var final = new StringBuilder(32768);
            var length = GetFinalPathNameByHandle(stream.SafeFileHandle, final, (uint)final.Capacity, 0);
            if (length == 0 || length >= final.Capacity ||
                !string.Equals(final.ToString(), @"\\?\" + path, StringComparison.OrdinalIgnoreCase))
            {
                throw new UnauthorizedAccessException("The selected audio path changed. Refresh the folder.");
            }
            FolderBrowser.CheckFile(selectedRoot, path);
            return stream;
        }
        catch
        {
            stream.Dispose();
            throw;
        }
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandle(SafeFileHandle handle, StringBuilder path, uint size, uint flags);
}
