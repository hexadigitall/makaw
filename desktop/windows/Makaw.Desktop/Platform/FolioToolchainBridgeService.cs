using System.Diagnostics;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record FolioBridgeTool(
    string Id,
    string DisplayName,
    bool Installed,
    string? ExecutablePath,
    string SupportedFormats);

/// <summary>
/// Strictly opt-in local CLI converter bridge for legacy/proprietary formats (LibreOffice soffice, Calibre ebook-convert,
/// Ghostscript gswin64c with -dSAFER, and 7-Zip 7z). Kept separate from TerminalEcosystem's 21-tool baseline.
/// </summary>
internal static class FolioToolchainBridgeService
{
    private static readonly (string Id, string DisplayName, string[] Candidates, string Formats)[] Specs =
    [
        ("soffice", "LibreOffice Headless (soffice.exe)",
            ["soffice.exe", @"LibreOffice\program\soffice.exe"],
            ".hwp, .wpd, .wps, .wri, .lwp, .pages, .numbers, .key, .123, .sdc, .qpw, .sdd, .pub, .vsd, .cdr"),
        ("ebook-convert", "Calibre CLI (ebook-convert.exe)",
            ["ebook-convert.exe", @"Calibre2\ebook-convert.exe"],
            ".kfx (DRM-free), .lit, .lrf, .rb, .snb"),
        ("gswin64c", "Ghostscript (gswin64c.exe)",
            ["gswin64c.exe", "gswin32c.exe"],
            ".ps, .eps -> PDF"),
        ("7z", "7-Zip CLI (7z.exe)",
            ["7z.exe", @"7-Zip\7z.exe"],
            ".cbr, .cb7, .onepkg extraction"),
    ];

    internal static IReadOnlyList<FolioBridgeTool> DetectBridgeTools()
    {
        var list = new List<FolioBridgeTool>(Specs.Length);
        foreach (var (id, name, candidates, formats) in Specs)
        {
            var found = FindExecutable(candidates);
            list.Add(new FolioBridgeTool(id, name, found is not null, found, formats));
        }
        return list;
    }

    internal static IReadOnlyList<string> BuildConversionArguments(
        string toolId,
        string inputPath,
        string outputDir,
        string targetExt)
    {
        var cleanInput = Path.GetFullPath(inputPath);
        if (FileExclusionFilter.ShouldExclude(cleanInput))
            throw new ReaderException("This input file is excluded by Makaw’s privacy rules.");

        var cleanDir = Path.GetFullPath(outputDir);
        var normExt = targetExt.Trim().TrimStart('.').ToLowerInvariant();
        if (string.IsNullOrEmpty(normExt) || !normExt.All(char.IsLetterOrDigit))
            throw new ReaderException($"Invalid conversion target extension '{targetExt}'.");

        var outFile = Path.Combine(cleanDir, Path.GetFileNameWithoutExtension(cleanInput) + "." + normExt);
        if (FileExclusionFilter.ShouldExclude(outFile))
            throw new ReaderException("The conversion output path is excluded by Makaw’s privacy rules.");

        return toolId switch
        {
            "soffice" => ["--headless", "--norestore", "--convert-to", normExt, "--outdir", cleanDir, cleanInput],
            "ebook-convert" => [cleanInput, outFile],
            "gswin64c" => ["-dBATCH", "-dNOPAUSE", "-dSAFER", "-sDEVICE=pdfwrite", $"-sOutputFile={outFile}", cleanInput],
            "7z" => ["x", "-y", $"-o{cleanDir}", cleanInput],
            _ => throw new ReaderException($"Unknown bridge tool '{toolId}'."),
        };
    }

    internal static async Task<string> RunConversionAsync(
        string toolId,
        string inputPath,
        string outputDir,
        string targetExt,
        CancellationToken cancellationToken)
    {
        var tool = DetectBridgeTools().FirstOrDefault(t => t.Id == toolId);
        if (tool is null || !tool.Installed || string.IsNullOrEmpty(tool.ExecutablePath))
            throw new ReaderException($"{toolId} was not found on PATH or standard install folders. Install it optionally to bridge proprietary formats.");

        Directory.CreateDirectory(outputDir);
        var args = BuildConversionArguments(toolId, inputPath, outputDir, targetExt);

        var psi = new ProcessStartInfo(tool.ExecutablePath)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        foreach (var a in args) psi.ArgumentList.Add(a);

        using var proc = Process.Start(psi)
            ?? throw new ReaderException($"Failed to start {tool.DisplayName}.");

        using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeoutCts.CancelAfter(TimeSpan.FromSeconds(60));
        var stdoutTask = proc.StandardOutput.ReadToEndAsync(timeoutCts.Token);
        var stderrTask = proc.StandardError.ReadToEndAsync(timeoutCts.Token);
        await proc.WaitForExitAsync(timeoutCts.Token);

        var err = await stderrTask;
        _ = await stdoutTask;
        if (proc.ExitCode != 0)
            throw new ReaderException($"{tool.DisplayName} exited with code {proc.ExitCode}: {err.Trim()}");

        var expectedOut = Path.Combine(
            Path.GetFullPath(outputDir),
            Path.GetFileNameWithoutExtension(inputPath) + "." + targetExt.TrimStart('.'));
        if (toolId == "7z") return outputDir;
        if (!File.Exists(expectedOut))
            throw new ReaderException($"{tool.DisplayName} completed without creating {Path.GetFileName(expectedOut)}.");
        return expectedOut;
    }

    private static string? FindExecutable(string[] candidates)
    {
        var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
        var pathDirs = pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        string[] roots =
        [
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        ];

        foreach (var cand in candidates)
        {
            if (cand.Contains('\\'))
            {
                foreach (var r in roots)
                {
                    if (string.IsNullOrEmpty(r)) continue;
                    var p = Path.Combine(r, cand);
                    if (File.Exists(p)) return p;
                }
            }
            else
            {
                foreach (var d in pathDirs)
                {
                    try
                    {
                        var p = Path.Combine(d, cand);
                        if (File.Exists(p)) return p;
                    }
                    catch { }
                }
            }
        }
        return null;
    }
}
