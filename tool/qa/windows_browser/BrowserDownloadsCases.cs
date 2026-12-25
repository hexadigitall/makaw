using System.ComponentModel;
using System.Diagnostics;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;

if (args.Length != 1 || !OperatingSystem.IsWindows()) throw new ArgumentException("Expected a fresh D: Windows test directory.");
var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(args[0]));
if (!root.StartsWith(@"D:\Makaw-QA\", StringComparison.OrdinalIgnoreCase) || Directory.Exists(root))
    throw new ArgumentException("Use a fresh subdirectory of D:\\Makaw-QA.");
Directory.CreateDirectory(root);
var bytes = Enumerable.Range(0, 7831).Select(i => (byte)i).ToArray();
var checkedCases = 0;

void Pass(string name) { checkedCases++; Console.WriteLine($"PASS {name}"); }
static void Require(bool condition, string text) { if (!condition) throw new InvalidOperationException(text); }
static void Denied(Action action, string? message = null)
{
    try { action(); }
    catch (Exception ex) when ((ex is IOException or ArgumentException or Win32Exception or UnauthorizedAccessException) &&
        (message is null || ex.Message.Contains(message, StringComparison.Ordinal))) { return; }
    throw new InvalidOperationException("Expected denial: " + message);
}
string Folder(string name) => Directory.CreateDirectory(Path.Combine(root, name)).FullName;
static bool Empty(string path) => !Directory.EnumerateFileSystemEntries(path).Any();

Require(BrowserDownloadName.FromSuggestedPath(@"C:\SiteControlled\Sample café (1).zip") == "Sample café (1).zip" &&
    BrowserDownloadName.FromSuggestedPath("/untrusted/folder/Report.pdf") == "Report.pdf", "Only the validated leaf can be used.");
Pass("Only a safe, Unicode-capable leaf survives the engine suggestion");
foreach (var name in new[] { "", "..", "../other", "C:drive.txt", "file.txt:stream", "bad\\name", "trailing. ", "trim.txt.",
    "LPT¹.log.txt", "lpt2 .zip", "aux.txt", "conin$.txt", "note\u202Etxt.exe", "note\u0001.txt", ".env", "desktop.ini",
    "password-list.csv", "fixture.pem", "partial.crdownload", new string('a', 129) })
    Require(!BrowserDownloadName.IsAllowed(name), $"Unsafe name accepted: {name}");
Pass("Device names, alternate streams, path segments, metadata and invisible formatting are rejected");

foreach (var path in new[] { @"\\127.0.0.1\name", @"\\?\D:\Makaw-QA", "D:Makaw-QA", root + ":stream", root + @"\..\Makaw-QA", root + @"\alias." })
    Denied(() => DownloadDestination.Create(path, "sample.bin"));
Require(Empty(root), "An invalid location was touched.");
Pass("Remote, device, drive-relative, stream and normalization variants are denied before writing");

var output = Folder("known");
var lease = DownloadDestination.Create(output, "known.bin");
Require(!File.Exists(lease.FinalPath) && Path.GetFileName(lease.StagedPath) == "known.bin", "The preview exposed a final path before completion.");
File.WriteAllBytes(lease.StagedPath, bytes);
File.WriteAllText(lease.StagedPath + ":Zone.Identifier", "[ZoneTransfer]\r\nZoneId=3\r\n");
lease.Commit(bytes.Length, bytes.Length);
Require(await lease.DiscardAsync() && File.ReadAllBytes(lease.FinalPath).SequenceEqual(bytes) &&
    File.ReadAllText(lease.FinalPath + ":Zone.Identifier").Contains("ZoneId=3") && Directory.GetFileSystemEntries(output).Length == 1,
    "Publication changed bytes/security metadata or left staging content.");
Pass("Completed bytes and a synthetic NTFS zone stream survive atomic publication");

Denied(() => DownloadDestination.Create(output, "KNOWN.BIN"), "already exists");
Require(File.ReadAllBytes(lease.FinalPath).SequenceEqual(bytes) && Directory.GetFileSystemEntries(output).Length == 1, "Existing file changed.");
Pass("Case-insensitive same-name conflict is rejected before staging without changing the original");

var race = DownloadDestination.Create(Folder("race"), "race.bin");
File.WriteAllBytes(race.StagedPath, bytes);
File.WriteAllText(race.FinalPath, "created while the download was in flight");
Denied(() => race.Commit(bytes.Length, bytes.Length), "already exists");
Require(await race.DiscardAsync() && File.ReadAllText(race.FinalPath) == "created while the download was in flight" &&
    Directory.GetFileSystemEntries(Path.GetDirectoryName(race.FinalPath)!).Length == 1, "Conflict changed the source or left partial bytes.");
Pass("A destination created during transfer is never overwritten");

var incomplete = DownloadDestination.Create(Folder("incomplete"), "short.bin");
File.WriteAllBytes(incomplete.StagedPath, bytes[..1024]);
Denied(() => incomplete.Commit(1024, bytes.Length), "could not be verified");
Denied(() => incomplete.Commit(1023, -1), "could not be verified");
Require(await incomplete.DiscardAsync() && !File.Exists(incomplete.FinalPath) && Empty(Path.GetDirectoryName(incomplete.FinalPath)!), "Partial data escaped staging.");
Pass("Incomplete transfer or incorrect engine byte count leaves no final file or stage");

var unknown = DownloadDestination.Create(Folder("unknown-size"), "empty.txt");
File.WriteAllBytes(unknown.StagedPath, []);
unknown.Commit(0, -1);
Require(await unknown.DiscardAsync() && File.Exists(unknown.FinalPath) && new FileInfo(unknown.FinalPath).Length == 0, "Exact zero-byte body with unknown length was not saved.");
Pass("Unknown length still uses disk byte verification and accepts a complete empty body");

var cancelled = DownloadDestination.Create(Folder("cancel"), "cancel.bin");
File.WriteAllBytes(cancelled.StagedPath + ".crdownload", bytes[..128]);
File.WriteAllText(Path.Combine(Path.GetDirectoryName(cancelled.FinalPath)!, "sibling.txt"), "must stay");
Require(await cancelled.DiscardAsync() && !File.Exists(cancelled.FinalPath) &&
    Directory.GetFileSystemEntries(Path.GetDirectoryName(cancelled.FinalPath)!).Single().EndsWith("sibling.txt"), "Cancellation touched unrelated bytes.");
Pass("Cancelling removes only the owned staging directory and leaves siblings intact");

var missing = Path.Combine(root, "missing-parent");
Denied(() => DownloadDestination.Create(missing, "missing.bin"));
Require(!Directory.Exists(missing), "A revoked/nonexistent save folder was recreated.");
Pass("A vanished save directory is not recreated");

var impossible = Folder(new string('m', 80));
Denied(() => DownloadDestination.Create(impossible, new string('n', 120) + ".bin"), "too long");
Require(Empty(impossible), "Long path left staging content.");
Pass("A path that cannot safely fit the staging suffix is rejected");

var anchorParent = Folder("anchored-parent");
var anchorFolder = Directory.CreateDirectory(Path.Combine(anchorParent, "selected")).FullName;
var anchored = DownloadDestination.Create(anchorFolder, "pinned.bin");
var movedParent = anchorParent + "-moved";
try
{
    Denied(() => Directory.Move(anchorParent, movedParent));
    Denied(() => Directory.Move(anchorFolder, anchorFolder + "-moved"));
    Require(Directory.Exists(anchorFolder) && !Directory.Exists(movedParent), "Destination identity changed during its lease.");
}
finally { Require(await anchored.DiscardAsync(), "Stage did not clean up."); }
Directory.Move(anchorParent, movedParent);
Require(Directory.Exists(Path.Combine(movedParent, "selected")), "Folder remained locked after finishing.");
Pass("Selected local folder and its ancestor are pinned during a transfer and released on cleanup");

var profile = Folder("journal-profile");
var journalPath = Path.Combine(profile, "download-stages.txt");
var journal = new DownloadStageJournal(profile);
var journaledFolder = Folder("journaled");
var journaled = DownloadDestination.Create(journaledFolder, "clean.bin", journal);
Require(File.Exists(journalPath) && File.ReadAllText(journalPath).Contains(journaled.StagePath, StringComparison.OrdinalIgnoreCase),
    "Active stage was not recorded in the write-ahead journal.");
File.WriteAllBytes(journaled.StagedPath, bytes);
journaled.Commit(bytes.Length, bytes.Length);
Require(await journaled.DiscardAsync() && !File.Exists(journalPath) && File.ReadAllBytes(journaled.FinalPath).SequenceEqual(bytes),
    "Completed download left an active journal record.");
Pass("Normal journaled download records stage while active and clears journal on completion");

var orphanFolder = Folder("orphan-parent");
var sibling = Path.Combine(orphanFolder, "keep.txt");
File.WriteAllText(sibling, "sibling stays intact");
var orphanStage = Path.Combine(orphanFolder, ".makaw-download-" + Guid.NewGuid().ToString("N"));
Directory.CreateDirectory(orphanStage);
File.WriteAllBytes(Path.Combine(orphanStage, "partial.bin.crdownload"), bytes[..512]);
journal.Record(orphanStage);
Require(journal.RecoverOrphans() == 1 && !Directory.Exists(orphanStage) &&
    File.ReadAllText(sibling) == "sibling stays intact" && !File.Exists(journalPath),
    "Orphan staging directory was not cleanly removed without touching siblings.");
Pass("Recorded abnormal-exit orphan stage is removed on restart while preserving sibling files");

var untrustedFolder = Folder("untrusted");
var nestedStage = Path.Combine(untrustedFolder, ".makaw-download-" + Guid.NewGuid().ToString("N"));
var nestedDir = Directory.CreateDirectory(Path.Combine(nestedStage, "sub")).FullName;
var nestedFile = Path.Combine(nestedDir, "keep.txt");
File.WriteAllText(nestedFile, "do not recurse");
var notOwnedDir = Directory.CreateDirectory(Path.Combine(untrustedFolder, "not-makaw-stage")).FullName;
var notOwnedFile = Path.Combine(notOwnedDir, "keep.txt");
File.WriteAllText(notOwnedFile, "keep");
journal.Record("relative\\stage");
journal.Record(@"\\127.0.0.1\share\.makaw-download-" + Guid.NewGuid().ToString("N"));
journal.Record(notOwnedDir);
journal.Record(nestedStage);
Require(journal.RecoverOrphans() == 0 && File.Exists(nestedFile) && File.Exists(notOwnedFile) && !File.Exists(journalPath),
    "Untrusted or nested journal entries were deleted or left retrying.");
Pass("Untrusted paths, wrong prefixes, and nested directories are refused and dropped from the journal");

var junctionTarget = Directory.CreateDirectory(Path.Combine(Folder("junction-target"), "real")).FullName;
var targetFile = Path.Combine(junctionTarget, "target.txt");
File.WriteAllText(targetFile, "target survives");
var junctionStage = Path.Combine(Folder("junction-parent"), ".makaw-download-" + Guid.NewGuid().ToString("N"));
using (var mklink = Process.Start(new ProcessStartInfo("cmd.exe", $"/c mklink /J \"{junctionStage}\" \"{junctionTarget}\"")
{
    CreateNoWindow = true,
    UseShellExecute = false,
})!)
{
    mklink.WaitForExit(5000);
    Require(mklink.ExitCode == 0, "Could not create test directory junction.");
}
try
{
    journal.Record(junctionStage);
    Require(journal.RecoverOrphans() == 0 && File.ReadAllText(targetFile) == "target survives" &&
        Directory.Exists(junctionStage) && !File.Exists(journalPath),
        "Reparse-point stage was followed or target bytes were altered.");
}
finally
{
    if (Directory.Exists(junctionStage)) Directory.Delete(junctionStage, recursive: false);
}
Pass("Junction reparse point in journal is refused without touching target files");

File.WriteAllLines(journalPath, ["", "   ", "corrupt\\path\\entry", Path.Combine(untrustedFolder, ".makaw-download-" + Guid.NewGuid().ToString("N"))]);
Require(journal.RecoverOrphans() == 0 && !File.Exists(journalPath) && journal.RecoverOrphans() == 0,
    "Corrupt or missing journal entries failed recovery or left stale journal state.");
Pass("Corrupt and missing journal entries recover safely and clear the journal");

Console.WriteLine($"{checkedCases}/17 download destination cases passed.");
