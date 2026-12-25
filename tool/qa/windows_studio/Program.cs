using System.Runtime.InteropServices;
using System.Text;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;

if (args.Length != 1 || !Path.IsPathFullyQualified(args[0]) ||
    !Path.GetFullPath(args[0]).StartsWith(@"D:\Makaw-QA\", StringComparison.OrdinalIgnoreCase) ||
    Directory.Exists(args[0]) || File.Exists(args[0]))
    throw new ArgumentException("Supply one fresh D:/Makaw-QA receipt directory.");
var run = Path.GetFullPath(args[0]);
Directory.CreateDirectory(run);
var root = Directory.CreateDirectory(Path.Combine(run, "Project Æ — notes")).FullName;
var folder = Directory.CreateDirectory(Path.Combine(root, "src files")).FullName;
var outside = Directory.CreateDirectory(Path.Combine(run, "Outside")).FullName;
var outsideFile = Path.Combine(outside, "Sample.cs");
var sibling = Path.Combine(folder, "Sibling.txt");
File.WriteAllText(outsideFile, "Do not modify.\n");
File.WriteAllText(sibling, "Keep the sibling.\n");
File.WriteAllText(Path.Combine(root, ".env"), "synthetic, not a credential");
File.WriteAllText(Path.Combine(root, "password-sample.csv"), "synthetic, not a credential");
File.WriteAllText(Path.Combine(root, "desktop.ini"), "fixture");
var bom = new UTF8Encoding(true, true);
var checks = new List<string>();

void Pass(string message) { checks.Add(message); Console.WriteLine($"PASS {checks.Count}: {message}"); }
void Require(bool condition, string message = "Assertion failed.") { if (!condition) throw new Exception(message); }
void Equal(string path, byte[] expected) => Require(File.ReadAllBytes(path).SequenceEqual(expected), $"Bytes differ for {Path.GetFileName(path)}.");
void Reject<T>(Action action, StudioFailure? reason = null) where T : Exception
{
    try { action(); }
    catch (T ex) when (reason is null || (ex as StudioException)?.Reason == reason) { return; }
    throw new Exception($"Expected {typeof(T).Name} ({reason})");
}

var listing = ProjectDisk.OpenProject(root, default);
var project = listing.Project;
Require(listing.Folder.Entries.Select(row => row.Name).SequenceEqual(new[] {"src files"}));
Require(ProjectDisk.ReadFolder(project, folder, default).Parent == root);
Pass("Unicode/space project and child navigation; metadata and credential labels excluded");
var path = Path.Combine(folder, "Notes é.txt");
File.WriteAllText(path, "One\r\nα two", bom);
var baseline = File.ReadAllBytes(path);
var document = ProjectDisk.ReadFile(project, path, default);
Require(document.Text is { Value: "One\nα two", HasBom: true, UsesCrLf: true });
var noOp = ProjectDisk.Save(project, document, document.Text.Value, default);
Require(noOp == document); Equal(path, baseline);
Pass("BOM/CRLF open and no-op preserve every byte");
var after1 = ProjectDisk.Save(project, document, "One\nβ changed", default);
Equal(path, [..bom.GetPreamble(), ..bom.GetBytes("One\r\nβ changed")]);
Require(after1 == ProjectDisk.ReadFile(project, path, default));
var after2 = ProjectDisk.Save(project, after1, "Three\nβ changed\n", default);
Equal(path, [..bom.GetPreamble(), ..bom.GetBytes("Three\r\nβ changed\r\n")]);
Require(after2 == ProjectDisk.ReadFile(project, path, default));
Pass("Two consecutive staged replacements preserve BOM, CRLF, Unicode and explicit final newline");
var lf = Path.Combine(folder, "Empty.md");
File.WriteAllBytes(lf, []);
var lfBase = ProjectDisk.ReadFile(project, lf, default);
_ = ProjectDisk.Save(project, lfBase, "# First\nSecond", default);
Equal(lf, Encoding.UTF8.GetBytes("# First\nSecond"));
Pass("Empty start and UTF-8/LF save without inserting a final newline");
var matchingTime = File.GetLastWriteTimeUtc(path);
var external = (byte[])File.ReadAllBytes(path).Clone();
external[3] = (byte)'X'; File.WriteAllBytes(path, external); File.SetLastWriteTimeUtc(path, matchingTime);
Reject<StudioException>(() => ProjectDisk.Save(project, after2, "Do not override", default), StudioFailure.Changed);
Equal(path, external);
Pass("External byte change with matching length/mtime is a conflict, not an overwrite");
var current = ProjectDisk.ReadFile(project, path, default);
File.Move(path, path + ".old"); File.WriteAllBytes(path, external);
Reject<StudioException>(() => ProjectDisk.Save(project, current, "Do not override", default), StudioFailure.Changed);
Equal(path, external); Equal(path + ".old", external);
Pass("Replacement with identical bytes is still a file identity conflict");
current = ProjectDisk.ReadFile(project, path, default);
File.SetAttributes(path, File.GetAttributes(path) | FileAttributes.ReadOnly);
try { Reject<UnauthorizedAccessException>(() => ProjectDisk.Save(project, current, "Do not override", default)); }
finally { File.SetAttributes(path, File.GetAttributes(path) & ~FileAttributes.ReadOnly); }
Equal(path, external);
using (File.Open(path, FileMode.Open, FileAccess.ReadWrite, FileShare.Read))
    Reject<IOException>(() => ProjectDisk.Save(project, current, "Do not override", default));
Equal(path, external);
Pass("Readonly and another writer both refuse save without changing the source");
File.Move(path, path + ".moved");
Reject<FileNotFoundException>(() => ProjectDisk.Save(project, current, "Do not recreate", default));
Require(!File.Exists(path)); Equal(path + ".moved", external);
Pass("Moved file is not recreated by Save");
Reject<StudioException>(() => ProjectDisk.ReadFolder(project, outside, default), StudioFailure.UnsafeLocation);
Reject<StudioException>(() => ProjectDisk.ReadFile(project, outsideFile, default), StudioFailure.UnsafeLocation);
Reject<StudioException>(() => ProjectDisk.ReadFile(project, Path.Combine(root, "password-sample.csv"), default), StudioFailure.Unsupported);
Reject<StudioException>(() => ProjectDisk.ReadFile(project, outsideFile + ":draft.txt", default), StudioFailure.UnsafeLocation);
Pass("Out-of-project paths, excluded files and alternate-stream paths cannot be opened");
var linked = Path.Combine(folder, "Linked.cs");
Require(Native.CreateHardLink(linked, outsideFile, 0), "Could not create isolated hard link fixture.");
Reject<StudioException>(() => ProjectDisk.ReadFile(project, linked, default), StudioFailure.UnsafeLocation);
Equal(outsideFile, Encoding.UTF8.GetBytes("Do not modify.\n"));
Pass("Hard-linked file refused; outside fixture unchanged");
var redirect = Path.Combine(folder, "Redirect");
Directory.CreateSymbolicLink(redirect, outside);
Require(!ProjectDisk.ReadFolder(project, folder, default).Entries.Any(row => row.Path == redirect));
Reject<StudioException>(() => ProjectDisk.ReadFolder(project, redirect, default), StudioFailure.UnsafeLocation);
Reject<StudioException>(() => ProjectDisk.ReadFile(project, Path.Combine(redirect, "Sample.cs"), default), StudioFailure.UnsafeLocation);
Equal(outsideFile, Encoding.UTF8.GetBytes("Do not modify.\n"));
Pass("Directory relink not listed and rejected on direct traversal/load; outside fixture unchanged");
foreach (var (name, bytes, reason) in new (string, byte[], StudioFailure)[]
{
    ("Binary.txt", [0xFF, 0, 0x8F], StudioFailure.InvalidText),
    ("Mixed.txt", "A\r\nB\n"u8.ToArray(), StudioFailure.InvalidText),
    ("Large.txt", new byte[StudioText.ByteLimit + 1], StudioFailure.TooLarge),
})
{
    var invalid = Path.Combine(folder, name); File.WriteAllBytes(invalid, bytes);
    Reject<StudioException>(() => ProjectDisk.ReadFile(project, invalid, default), reason); Equal(invalid, bytes);
}
var savedLf = ProjectDisk.ReadFile(project, lf, default);
Reject<StudioException>(() => ProjectDisk.Save(project, savedLf, new string('é', StudioText.ByteLimit), default), StudioFailure.TooLarge);
Reject<StudioException>(() => ProjectDisk.Save(project, savedLf, "a\0b", default), StudioFailure.InvalidText);
Equal(lf, "# First\nSecond"u8.ToArray());
Pass("Unsupported bytes/newlines and oversized inputs are refused without converting a source");
using (var cancel = new CancellationTokenSource())
{
    cancel.Cancel();
    Reject<OperationCanceledException>(() => ProjectDisk.Save(project, savedLf, "Cancelled", cancel.Token));
}
Require(!Directory.EnumerateFiles(folder, ".makaw-*.tmp").Any()); Equal(sibling, "Keep the sibling.\n"u8.ToArray());
Pass("Cancellation leaves source, sibling and scratch-file state intact");
Directory.Move(root, root + " Previous"); Directory.CreateDirectory(root);
Reject<StudioException>(() => ProjectDisk.ReadFolder(project, root, default), StudioFailure.Changed);
Pass("An externally renamed/replaced project must be picked again");
Console.WriteLine($"{checks.Count}/{checks.Count} checks passed.");

internal static class Native
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    internal static extern bool CreateHardLink(string newName, string target, nint security);
}
