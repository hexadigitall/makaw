using Makaw.Desktop.Data;
using Makaw.Desktop.Domain;
using Microsoft.Data.Sqlite;

if (args.Length != 1 || !Directory.Exists(args[0]) || Path.GetPathRoot(Path.GetFullPath(args[0])) != @"D:\")
    throw new ArgumentException("Pass an existing D: receipts directory.");
var root = Path.GetFullPath(args[0]);
const string alpha = "https://example.test/alpha";
const string beta = "http://127.0.0.1:51001/beta";
var passed = 0;

Check("regular order and selected index survive removing private tabs", () =>
    Snapshot(BrowserSession.Capture([new(alpha), new("https://private.test/", true), new(null), new(beta)], 3), [alpha, null, beta], 2));
Check("private-only and private selection do not save private slots", () =>
{
    Snapshot(BrowserSession.Capture([new("https://private.test/", true)], 0), [null], 0);
    Snapshot(BrowserSession.Capture([new("https://private.test/", true), new(beta)], 0), [beta], 0);
});
Check("cap, selection bounds and canonical order are validated", () =>
{
    var tabs = Enumerable.Repeat(new BrowserTabAnchor(alpha), 14).ToArray();
    Snapshot(BrowserSession.Capture(tabs, 13), Enumerable.Repeat<string?>(alpha, 8).ToArray(), 0);
    Assert(BrowserSession.Validate([alpha], 1) is null && BrowserSession.Validate([alpha], -1) is null);
    Assert(BrowserSession.Validate([], 0) is null && BrowserSession.Validate(Enumerable.Repeat<string?>(alpha, 9).ToArray(), 0) is null);
    Assert(BrowserSession.Validate(["https://EXAMPLE.test/alpha"], 0) is null);
    Assert(BrowserSession.Destination("https://EXAMPLE.test/alpha") == alpha);
});
Check("only eligible committed, bounded HTTP(S) destinations", () =>
{
    string?[] refused = [null, "google-like draft", "file:///D:/path", "javascript:alert(1)", "http://example.test/", "https://u:pw@example.test/",
        "https://@example.test/", "https://example.test/?token=fixture", "https://example.test/#state", "https://example.test/?",
        "https://example.test/#", "https://example.test/\r\n", "https://example.test\\x", "https://example.test/" + new string('x', 2048)];
    foreach (var rejected in refused)
    {
        Assert(BrowserSession.Destination(rejected) is null);
        if (rejected is not null) Assert(BrowserSession.Validate([rejected], 0) is null);
    }
    Assert(BrowserSession.Destination("https://example.test/path%3Fsegment%23literal") == "https://example.test/path%3Fsegment%23literal");
    Assert(BrowserSession.Destination(beta) == beta);
    Snapshot(BrowserSession.Capture([new(alpha), new("https://example.test/?token=fixture")], 1), [alpha, null], 1);
});
Check("missing is read-only and the Reader database is untouched", () =>
{
    var (profile, store, database) = Profile("missing");
    var other = Path.Combine(profile, "makaw.db");
    RunSql(other, "CREATE TABLE reader_probe (x TEXT); INSERT INTO reader_probe VALUES ('keep');");
    var original = File.ReadAllBytes(other);
    Assert(store.Read().State == BrowserSessionState.Missing && !File.Exists(database));
    Assert(store.TrySave(BrowserSession.Capture([new(beta)], 0)));
    Assert(File.ReadAllBytes(other).SequenceEqual(original));
});
Check("safe replace deletes closed tabs and preserves a selected blank", () =>
{
    var (profile, store, _) = Profile("roundtrip");
    Assert(store.TrySave(BrowserSession.Capture([new(alpha), new(beta), new(null)], 1)));
    Snapshot(new BrowserSessionStore(profile).Read().Session, [alpha, beta, null], 1);
    Assert(store.TrySave(BrowserSession.Capture([new(alpha), new(null)], 1)));
    Snapshot(new BrowserSessionStore(profile).Read().Session, [alpha, null], 1);
});
Check("malformed payload, type, untrusted target and excessive rows are rejected", () =>
{
    var (_, store, database) = Profile("malformed");
    Assert(store.TrySave(BrowserSession.Capture([new(alpha)], 0)));
    foreach (var json in new[] { "{", "{}", """{"tabs":[false],"selected":0}""", """{"tabs":["http://outside.test/"],"selected":0}""",
        """{"tabs":[null,null,null,null,null,null,null,null,null],"selected":0}""", """{"tabs":[null],"selected":2}""",
        """{"tabs":[null],"tabs":[null]}""", """{"tabs":[null],"selected":0,"title":"secret"}""" })
    {
        RunSql(database, "UPDATE browser_session SET payload = $value;", json);
        Assert(store.Read().State == BrowserSessionState.Unavailable);
    }
});
Check("oversized external payload and incompatible versions fail closed", () =>
{
    var (_, store, database) = Profile("version");
    RunSql(database, "CREATE TABLE browser_session (id INTEGER PRIMARY KEY, payload TEXT); PRAGMA user_version = 1;");
    RunSql(database, "INSERT INTO browser_session VALUES (1, $value);", new string('v', 100000));
    Assert(store.Read().State == BrowserSessionState.Unavailable);
    RunSql(database, "PRAGMA user_version = 93;");
    var original = File.ReadAllBytes(database);
    Assert(store.Read().State == BrowserSessionState.Unavailable && !store.TrySave(BrowserSession.Capture([new(alpha)], 0)));
    Assert(File.ReadAllBytes(database).SequenceEqual(original));
});
Check("corrupt files and non-file targets are never replaced", () =>
{
    var (_, store, source) = Profile("corrupt");
    var invalid = "not sqlite"u8.ToArray();
    File.WriteAllBytes(source, invalid);
    Assert(store.Read().State == BrowserSessionState.Unavailable && !store.TrySave(BrowserSession.Capture([new(beta)], 0)));
    Assert(File.ReadAllBytes(source).SequenceEqual(invalid));
    var (_, blocked, directory) = Profile("directory");
    Directory.CreateDirectory(directory);
    Assert(blocked.Read().State == BrowserSessionState.Unavailable && !blocked.TrySave(BrowserSession.Capture([new(beta)], 0)));
    Assert(Directory.Exists(directory));
});
Check("an exclusive OS lock fails without destructive recovery and read works after unlock", () =>
{
    var (_, store, database) = Profile("denied");
    Assert(store.TrySave(BrowserSession.Capture([new(alpha)], 0)));
    using (File.Open(database, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
    {
        Assert(store.Read().State == BrowserSessionState.Unavailable);
        Assert(!store.TrySave(BrowserSession.Capture([new(beta)], 0)));
    }
    Snapshot(store.Read().Session, [alpha], 0);
});
Console.WriteLine($"Browser session host: {passed}/10 passed");

void Check(string name, Action test)
{
    test();
    passed++;
    Console.WriteLine($"PASS {passed:00}: {name}");
}
static void Assert(bool ok) { if (!ok) throw new InvalidOperationException("Browser session assertion failed."); }
static void Snapshot(BrowserSession? actual, string?[] expected, int selected) =>
    Assert(actual is not null && actual.SelectedIndex == selected && actual.Tabs.SequenceEqual(expected));
(string Path, BrowserSessionStore Store, string Database) Profile(string name)
{
    var dir = Path.Combine(root, name);
    Assert(!Directory.Exists(dir));
    Directory.CreateDirectory(dir);
    return (dir, new BrowserSessionStore(dir), Path.Combine(dir, BrowserSessionStore.FileName));
}
static void RunSql(string path, string sql, string? value = null)
{
    using var connection = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = path, Pooling = false }.ToString());
    connection.Open();
    using var command = connection.CreateCommand();
    command.CommandText = sql;
    if (value is not null) command.Parameters.AddWithValue("$value", value);
    command.ExecuteNonQuery();
}
