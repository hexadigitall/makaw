using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Makaw.Desktop.QA;
using Microsoft.UI.Dispatching;
using Microsoft.Windows.AppLifecycle;
using Package = Windows.ApplicationModel.Package;
using Windows.ApplicationModel.Activation;
using Windows.Storage;

namespace Makaw.Desktop;

internal enum QaProof { None, ConPty, WebView2 }
internal enum QaPreview { None, Unified, Browser, BrowserSession, BrowserDownloads, Music, Studio, StudioTerminal, Docx }

internal static class Program
{

    [STAThread]
    public static void Main(string[] args)
    {
        Makaw.Desktop.Platform.StartupTrace.Mark("main.enter");
        WinRT.ComWrappersSupport.InitializeComWrappers();
        Makaw.Desktop.Platform.StartupTrace.Mark("main.afterComWrappers");
        var profile = ResolveProfile();
        Makaw.Desktop.Platform.StartupTrace.Mark("main.afterProfile");
        var key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(profile.ToUpperInvariant())))[..24];
        var activation = AppInstance.GetCurrent().GetActivatedEventArgs();
        Makaw.Desktop.Platform.StartupTrace.Mark("main.afterActivatedArgs");
        var instance = AppInstance.FindOrRegisterForKey($"Makaw.Desktop.QA.{key}");
        Makaw.Desktop.Platform.StartupTrace.Mark("main.afterAppInstance");
        if (!instance.IsCurrent)
        {
            _ = AllowSetForegroundWindow(instance.ProcessId);
            Task.Run(async () => await instance.RedirectActivationToAsync(activation))
                .WaitAsync(TimeSpan.FromSeconds(10)).GetAwaiter().GetResult();
            return;
        }

        var request = ReadProofRequest(activation.Data is ILaunchActivatedEventArgs launch ? launch.Arguments : null);
        if (request == QaProof.None && args.Length == 1) { request = ReadProofRequest(args[0]); }
        var proof = CanRunProof(request, profile) ? request : QaProof.None;
        var preview = GetStagedPreview(profile);
        Makaw.Desktop.Platform.StartupTrace.Mark("main.afterStagedPreview");
        var initialFile = (preview is QaPreview.None or QaPreview.Unified) && request == QaProof.None
            ? NormalizeLaunchFile(GetActivatedFile(activation) ?? (args.Length == 1 ? args[0] : null))
            : null;
        Microsoft.UI.Xaml.Application.Start(_ =>
        {
            SynchronizationContext.SetSynchronizationContext(
                new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
            new App(instance, profile, initialFile, proof, preview);
        });

        // Flush/close all pooled SQLite handles cleanly before process teardown.
        Microsoft.Data.Sqlite.SqliteConnection.ClearAllPools();

        // Prevent a Windows.Data.Pdf.dll + NVIDIA D3D11 (nvwgf2umx_cfg) loader-lock stall
        // during LdrShutdownProcess -> Windows_Data_Pdf!DllMain -> execute_onexit_table
        // after Application.Start has completed clean window/storage/terminal teardown.
        if (GetModuleHandle("Windows.Data.Pdf.dll") != IntPtr.Zero)
        {
            _ = TerminateProcess(GetCurrentProcess(), 0);
        }
    }

    internal static string? NormalizeLaunchFile(string? candidate)
    {
        if (string.IsNullOrWhiteSpace(candidate)) return null;
        var trimmed = candidate.Trim().Trim('"');
        if (trimmed.Length == 0) return null;
        if (Environment.ProcessPath is { } exe && string.Equals(trimmed, exe, StringComparison.OrdinalIgnoreCase)) return null;
        if (trimmed.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) return null;
        return trimmed;
    }

    internal static string? GetActivatedFile(AppActivationArguments activation)
    {
        if (activation.Data is IFileActivatedEventArgs file)
        {
            return NormalizeLaunchFile(file.Files.OfType<StorageFile>().FirstOrDefault()?.Path);
        }

        if (activation.Data is not ILaunchActivatedEventArgs launch || string.IsNullOrWhiteSpace(launch.Arguments) ||
            ReadProofRequest(launch.Arguments) != QaProof.None)
        {
            return null;
        }

        var argv = CommandLineToArgvW("Makaw.Desktop.exe " + launch.Arguments, out var count);
        if (argv == IntPtr.Zero)
        {
            return null;
        }

        try
        {
            return count == 2 ? NormalizeLaunchFile(Marshal.PtrToStringUni(Marshal.ReadIntPtr(argv, IntPtr.Size))) : null;
        }
        finally
        {
            _ = LocalFree(argv);
        }
    }

    private static QaProof ReadProofRequest(string? argument) => argument?.Trim() switch
    {
        "--qa-conpty" => QaProof.ConPty,
        "--qa-webview2" => QaProof.WebView2,
        _ => QaProof.None,
    };

    private static QaPreview GetStagedPreview(string profile)
    {
        if (!IsPackagedProcess()) return QaPreview.Unified;
        try
        {
            var id = Package.Current.Id.Name;
            if (id == "Hexadigitall.Makaw.Desktop") return QaPreview.Unified;
            if (!string.Equals(ReadStagedProfile(), profile, StringComparison.OrdinalIgnoreCase)) return QaPreview.None;
            return id switch
            {
                "Hexadigitall.Makaw.DesktopBrowserQA" => QaPreview.Browser,
                "Hexadigitall.Makaw.DesktopBrowserSessionQA" => QaPreview.BrowserSession,
                "Hexadigitall.Makaw.DesktopBrowserDownloadsQA" => QaPreview.BrowserDownloads,
                "Hexadigitall.Makaw.DesktopMusicQA" => QaPreview.Music,
                "Hexadigitall.Makaw.DesktopDocxQA" => QaPreview.Docx,
                "Hexadigitall.Makaw.DesktopStudioQA" => QaPreview.Studio,
                "Hexadigitall.Makaw.DesktopStudioTerminalQA" => QaPreview.StudioTerminal,
                _ => QaPreview.None,
            };
        }
        catch (InvalidOperationException) { return QaPreview.Unified; }
    }

    private static bool CanRunProof(QaProof request, string profile)
    {
        if (request == QaProof.None) { return false; }
        var (identity, marker) = request switch
        {
            QaProof.ConPty => ("Hexadigitall.Makaw.DesktopConPtyQA", "enable-conpty-proof"),
            QaProof.WebView2 => ("Hexadigitall.Makaw.DesktopWebView2QA", WebView2Proof.PlanFile),
            _ => throw new ArgumentOutOfRangeException(nameof(request)),
        };
        try
        {
            return Package.Current.Id.Name == identity && ReadStagedProfile() is { } staged &&
                string.Equals(staged, profile, StringComparison.OrdinalIgnoreCase) && File.Exists(Path.Combine(profile, marker));
        }
        catch (InvalidOperationException) { return false; } // An unpackaged launch cannot run a package probe.
    }

    private static string ResolveProfile()
    {
        if (NormalizeProfile(Environment.GetEnvironmentVariable("MAKAW_DESKTOP_QA_PROFILE")) is { } env) return env;
        if (ReadStagedProfile() is { } staged) return staged;
        var folder = "Desktop";
        try
        {
            if (Package.Current.Id.Name.EndsWith("QA", StringComparison.Ordinal)) folder = "DesktopQA";
        }
        catch (InvalidOperationException) { }
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Makaw", folder);
    }

    private static string? ReadStagedProfile()
    {
        var marker = Path.Combine(AppContext.BaseDirectory, "qa-profile.txt");
        return File.Exists(marker) ? NormalizeProfile(File.ReadAllText(marker).Trim()) : null;
    }

    private static string? NormalizeProfile(string? path) => !string.IsNullOrWhiteSpace(path) && Path.IsPathFullyQualified(path)
        ? Path.TrimEndingDirectorySeparator(Path.GetFullPath(path)) : null;

    private static bool IsPackagedProcess()
    {
        var length = 0;
        var result = GetCurrentPackageFullName(ref length, null);
        return result != 15700; // APPMODEL_ERROR_NO_PACKAGE when running unpackaged/portable.
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetCurrentPackageFullName(ref int packageFullNameLength, StringBuilder? packageFullName);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool AllowSetForegroundWindow(uint processId);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr CommandLineToArgvW(string commandLine, out int count);

    [DllImport("kernel32.dll")]
    private static extern IntPtr LocalFree(IntPtr handle);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr GetModuleHandle(string lpModuleName);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetCurrentProcess();

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool TerminateProcess(IntPtr hProcess, uint uExitCode);
}
