using System.Security.Cryptography;
using System.Text.Json;
using Makaw.Desktop.Platform;

if (!OperatingSystem.IsWindows() || args.Length != 1)
{
    throw new ArgumentException("Provide one fresh fixture directory below D:\\Makaw-QA on Windows.");
}
var fixture = Path.GetFullPath(args[0]);
if (!fixture.StartsWith(@"D:\Makaw-QA\", StringComparison.OrdinalIgnoreCase) || Path.Exists(fixture) ||
    Path.GetDirectoryName(fixture) is not { } parent || !Directory.Exists(parent))
{
    throw new ArgumentException("Use a fresh fixture directory below D:\\Makaw-QA.");
}
for (var ancestor = new DirectoryInfo(parent); ancestor is not null; ancestor = ancestor.Parent)
{
    if (ancestor.Attributes.HasFlag(FileAttributes.ReparsePoint)) { throw new ArgumentException("Use a real QA directory."); }
}
Directory.CreateDirectory(fixture);
var root = Directory.CreateDirectory(Path.Combine(fixture, "Library")).FullName;
var sub = Directory.CreateDirectory(Path.Combine(root, "Research")).FullName;
var sibling = Directory.CreateDirectory(root + " backup").FullName;
var pdf = Write(root, "Report.PDF");
var text = Write(root, "Notes.txt");
var outside = Write(sibling, "Outside.pdf");
var excluded = new[] { "desktop.ini", "thumbs.db", ".DS_Store", "APP.INI", "index.DB", "transfer.LOG", "staging.tmp", "password-export.csv", ".env", "fixture.pem", "fixture.key" };
foreach (var name in excluded) { Write(root, name); }
var hidden = Write(root, "Hidden.pdf");
File.SetAttributes(hidden, FileAttributes.Hidden);
var system = Write(root, "System.pdf");
File.SetAttributes(system, FileAttributes.System);
Directory.CreateDirectory(Path.Combine(root, "$RECYCLE.BIN"));
var protectedAncestor = Directory.CreateDirectory(Path.Combine(root, "Credentials", "Nested")).FullName;
var link = Path.Combine(root, "Junction substitute");
Directory.CreateSymbolicLink(link, sibling);
var pdfLink = Path.Combine(root, "Linked.pdf");
File.CreateSymbolicLink(pdfLink, outside);
var before = new[] { pdf, text, outside }.ToDictionary(x => x, Sha);
var passed = new List<string>();

Test("stable listing, row capabilities and Windows/private exclusions", () =>
{
    var snapshot = Read(root, root);
    Require(!snapshot.IsPartial && snapshot.Entries.Select(row => row.Name).SequenceEqual(new[] { "Research", "Notes.txt", "Report.PDF" }));
    Require(snapshot.Entries[0] is { IsDirectory: true, CanOpen: true } &&
            snapshot.Entries[1] is { CanOpen: false, Kind: "Other file" } && snapshot.Entries[2] is { CanOpen: true, Kind: "PDF" });
});
Test("root has no Up; child stays inside and reports its empty state", () =>
{
    Require(Read(root, root).Parent is null);
    var current = Read(root, sub);
    Require(current.Parent == root && current.Entries.Count == 0 && !current.IsPartial);
});
Test("reject prefix-sibling, dot-dot, relative and UNC paths", () =>
{
    Reject<UnauthorizedAccessException>(() => Read(root, sibling));
    Reject<UnauthorizedAccessException>(() => Read(root, Path.Combine(root, "..", "Library backup")));
    Reject<NotSupportedException>(() => Read(root, "Research"));
    Reject<NotSupportedException>(() => Read(@"\\example.invalid\disallowed", @"\\example.invalid\disallowed"));
});
Test("reject reparse points and protected ancestors", () =>
{
    Reject<UnauthorizedAccessException>(() => Read(root, link));
    Reject<UnauthorizedAccessException>(() => Read(link, link));
    Reject<UnauthorizedAccessException>(() => Read(protectedAncestor, protectedAncestor));
    Reject<UnauthorizedAccessException>(() => FolderBrowser.CheckPdf(root, new(pdfLink, "Linked.pdf", false)));
    Reject<UnauthorizedAccessException>(() => FolderBrowser.CheckPdf(root, new(outside, "Outside.pdf", false)));
});
Test("validate actual PDF selection; do not open other file types", () =>
{
    FolderBrowser.CheckPdf(root, new(pdf, "Report.PDF", false));
    Reject<NotSupportedException>(() => FolderBrowser.CheckPdf(root, new(text, "Notes.txt", false)));
    Reject<UnauthorizedAccessException>(() => FolderBrowser.CheckPdf(root, new(hidden, "Hidden.pdf", false)));
});
Test("missing directory/file and stale selection are rejected on use", () =>
{
    Reject<IOException>(() => Read(root, Path.Combine(root, "No such folder")));
    Reject<IOException>(() => FolderBrowser.CheckPdf(root, new(Path.Combine(root, "Never created.pdf"), "Never created.pdf", false)));
    var transient = Write(root, "Transient.pdf");
    var selected = Read(root, root).Entries.Single(row => row.Path == transient);
    // Rename a generated fixture only; the adapter must not follow the old path.
    File.Move(transient, Path.Combine(root, "Moved.pdf"));
    Reject<IOException>(() => FolderBrowser.CheckPdf(root, selected));
});
Test("1,000 visible row limit and no recursive enumeration", () =>
{
    var large = Directory.CreateDirectory(Path.Combine(fixture, "Large")).FullName;
    for (var i = 0; i <= FolderBrowser.EntryLimit; i++) { Write(large, $"item-{i:D4}.txt"); }
    var snapshot = Read(large, large);
    Require(snapshot.IsPartial && snapshot.Entries.Count == FolderBrowser.EntryLimit);
    Write(sub, "Nested file.txt");
    Require(Read(root, root).Entries.All(row => row.Name != "Nested file.txt"));
});
Test("inspection limit on excluded rows and cancellation", () =>
{
    var large = Directory.CreateDirectory(Path.Combine(fixture, "Excluded")).FullName;
    for (var i = 0; i < 5_001; i++) { Write(large, $"debug-{i:D4}.log"); }
    var snapshot = Read(large, large);
    Require(snapshot.IsPartial && snapshot.Entries.Count == 0);
    Reject<OperationCanceledException>(() => FolderBrowser.Read(root, root, new CancellationToken(true)));
});
Test("adapter does not change any checked source bytes", () => Require(before.All(pair => Sha(pair.Key) == pair.Value)));

Console.WriteLine(JsonSerializer.Serialize(new { passed, total = passed.Count, fixture, sourceBytesUnchanged = true }));

void Test(string name, Action execute)
{
    try { execute(); passed.Add(name); }
    catch (Exception error) { throw new InvalidOperationException(name, error); }
}
static FolderListing Read(string root, string folder) => FolderBrowser.Read(root, folder, CancellationToken.None);
static string Write(string folder, string name)
{
    var path = Path.Combine(folder, name);
    File.WriteAllText(path, "Generated Files fixture: " + name);
    return path;
}
static string Sha(string path) => Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(path)));
static void Reject<T>(Action action) where T : Exception
{
    try { action(); }
    catch (T) { return; }
    throw new InvalidOperationException($"Expected {typeof(T).Name}.");
}
static void Require(bool value)
{
    if (!value) { throw new InvalidOperationException("Fixture assertion failed."); }
}
