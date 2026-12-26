using System.Text.Json;
using Makaw.Desktop.Domain;
using Microsoft.Data.Sqlite;

namespace Makaw.Desktop.Data;

internal enum BrowserSessionState { Missing, Available, Unavailable }
internal readonly record struct BrowserSessionRead(BrowserSessionState State, BrowserSession? Session = null);

// A separate SQLite store in the preview profile keeps Browser recovery independent
// of Reader tables, window placement and the WebView2 engine's own profile.
internal sealed class BrowserSessionStore(string profileDirectory)
{
    internal const string FileName = "browser-session.db";
    private const int Schema = 1;
    private const int MaxPayloadBytes = BrowserSession.TabLimit * BrowserAddress.MaxLength * 6 + 128;
    private readonly string _database = Path.Combine(profileDirectory, FileName);

    internal BrowserSessionRead Read()
    {
        try
        {
            if (!HasDatabase()) return new(BrowserSessionState.Missing);
            using var connection = Open(SqliteOpenMode.ReadOnly);
            if (Version(connection) != Schema) return new(BrowserSessionState.Unavailable);
            using var command = connection.CreateCommand();
            command.CommandText = """
                SELECT payload FROM browser_session
                WHERE id = 1 AND typeof(payload) = 'text' AND length(CAST(payload AS BLOB)) <= $limit;
                """;
            command.Parameters.AddWithValue("$limit", MaxPayloadBytes);
            if (command.ExecuteScalar() is string json && Decode(json) is { } session)
                return new(BrowserSessionState.Available, session);
        }
        catch (Exception ex) when (IsStorageFailure(ex) || ex is JsonException) { Report(ex); }
        return new(BrowserSessionState.Unavailable);
    }

    internal bool TrySave(BrowserSession session)
    {
        try
        {
            var create = !HasDatabase();
            if (create)
            {
                // Do not initialize an existing file we don't own or overwrite a failed read.
                using var file = new FileStream(_database, FileMode.CreateNew, FileAccess.Write, FileShare.None);
            }
            using var connection = Open(SqliteOpenMode.ReadWrite);
            using var transaction = connection.BeginTransaction();
            using var command = connection.CreateCommand();
            command.Transaction = transaction;
            var version = Version(connection, transaction);
            if (version != (create ? 0 : Schema)) return false;
            if (create)
            {
                command.CommandText = $"""
                    CREATE TABLE browser_session (
                        id INTEGER PRIMARY KEY CHECK (id = 1),
                        payload TEXT NOT NULL CHECK (length(CAST(payload AS BLOB)) <= {MaxPayloadBytes})
                    );
                    PRAGMA user_version = {Schema};
                    """;
                command.ExecuteNonQuery();
            }
            command.CommandText = """
                INSERT INTO browser_session(id, payload) VALUES (1, $payload)
                ON CONFLICT(id) DO UPDATE SET payload = excluded.payload;
                """;
            command.Parameters.AddWithValue("$payload", JsonSerializer.Serialize(new
            {
                tabs = session.Tabs,
                selected = session.SelectedIndex,
                pinned = session.PinnedIndices,
            }));
            command.ExecuteNonQuery();
            transaction.Commit();
            return true;
        }
        catch (Exception ex) when (IsStorageFailure(ex)) { Report(ex); return false; }
    }

    private bool HasDatabase()
    {
        try
        {
            var attributes = File.GetAttributes(_database);
            if ((attributes & (FileAttributes.Directory | FileAttributes.ReparsePoint | FileAttributes.Device)) != 0)
                throw new IOException("Browser session is not an ordinary file.");
            return true;
        }
        catch (FileNotFoundException) { return false; }
        catch (DirectoryNotFoundException) { return false; }
    }

    private SqliteConnection Open(SqliteOpenMode mode)
    {
        var connection = new SqliteConnection(new SqliteConnectionStringBuilder
        {
            DataSource = _database, Mode = mode, DefaultTimeout = 1, Pooling = false,
        }.ToString());
        try { connection.Open(); return connection; }
        catch { connection.Dispose(); throw; }
    }

    private static int Version(SqliteConnection connection, SqliteTransaction? transaction = null)
    {
        using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = "PRAGMA user_version;";
        return Convert.ToInt32(command.ExecuteScalar());
    }

    private static BrowserSession? Decode(string payload)
    {
        using var document = JsonDocument.Parse(payload, new JsonDocumentOptions { MaxDepth = 3 });
        var root = document.RootElement;
        var propCount = root.ValueKind == JsonValueKind.Object ? root.EnumerateObject().Count() : 0;
        if (propCount is < 2 or > 3 ||
            !root.TryGetProperty("tabs", out var entries) || entries.ValueKind != JsonValueKind.Array ||
            entries.GetArrayLength() is < 1 or > BrowserSession.TabLimit ||
            !root.TryGetProperty("selected", out var selection) || selection.ValueKind != JsonValueKind.Number ||
            !selection.TryGetInt32(out var index)) return null;
        var tabs = new List<string?>();
        foreach (var entry in entries.EnumerateArray())
        {
            if (entry.ValueKind is not (JsonValueKind.Null or JsonValueKind.String)) return null;
            tabs.Add(entry.GetString());
        }
        var pinned = new List<int>();
        if (root.TryGetProperty("pinned", out var pinnedEl) && pinnedEl.ValueKind == JsonValueKind.Array)
        {
            foreach (var p in pinnedEl.EnumerateArray())
            {
                if (p.ValueKind == JsonValueKind.Number && p.TryGetInt32(out var pIdx))
                    pinned.Add(pIdx);
            }
        }
        return BrowserSession.Validate(tabs, index, pinned);
    }

    private static bool IsStorageFailure(Exception ex) => ex is IOException or UnauthorizedAccessException or SqliteException;

    private static void Report(Exception ex) =>
        System.Diagnostics.Debug.WriteLine($"Browser session: {ex.GetType().Name} (0x{ex.HResult:X8})");
}
