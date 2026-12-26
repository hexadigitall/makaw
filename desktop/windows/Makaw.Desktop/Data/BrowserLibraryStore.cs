using System.Globalization;
using Microsoft.Data.Sqlite;

namespace Makaw.Desktop.Data;

public sealed record BrowserBookmark(long Id, string Url, string Title, string Host, string CreatedUtc);
public sealed record BrowserHistoryItem(long Id, string Url, string Title, string Host, string VisitedLabel, string VisitedUtc);

// Separate SQLite store for unified Browser bookmarks and visit history.
internal sealed class BrowserLibraryStore(string profileDirectory)
{
    internal const string FileName = "browser-library.db";
    private const int Schema = 1;
    private const int HistoryLimit = 500;
    private readonly string _database = Path.Combine(profileDirectory, FileName);
    private readonly object _gate = new();

    internal void Initialize()
    {
        lock (_gate)
        {
            try
            {
                if (HasDatabase())
                {
                    using var ro = Open(SqliteOpenMode.ReadOnly);
                    if (Version(ro) == Schema) return;
                }
                CreateOrUpgradeSchema();
            }
            catch (Exception ex) when (IsStorageFailure(ex)) { Report(ex); }
        }
    }

    internal (IReadOnlyList<BrowserBookmark> Bookmarks, IReadOnlyList<BrowserHistoryItem> History) ReadStartupLibrary(int historyLimit = 200)
    {
        lock (_gate)
        {
            try
            {
                if (!HasDatabase())
                {
                    CreateOrUpgradeSchema();
                    return ([], []);
                }

                using var connection = Open(SqliteOpenMode.ReadOnly);
                if (Version(connection) != Schema)
                {
                    connection.Dispose();
                    CreateOrUpgradeSchema();
                    using var reopened = Open(SqliteOpenMode.ReadOnly);
                    if (Version(reopened) != Schema) return ([], []);
                    return (ReadBookmarks(reopened), ReadHistory(reopened, historyLimit));
                }

                return (ReadBookmarks(connection), ReadHistory(connection, historyLimit));
            }
            catch (Exception ex) when (IsStorageFailure(ex)) { Report(ex); return ([], []); }
        }
    }

    internal IReadOnlyList<BrowserBookmark> ReadBookmarks()
    {
        lock (_gate)
        {
            try
            {
                if (!HasDatabase()) return [];
                using var connection = Open(SqliteOpenMode.ReadOnly);
                if (Version(connection) != Schema) return [];
                return ReadBookmarks(connection);
            }
            catch (Exception ex) when (IsStorageFailure(ex)) { Report(ex); return []; }
        }
    }

    private static IReadOnlyList<BrowserBookmark> ReadBookmarks(SqliteConnection connection)
    {
        using var command = connection.CreateCommand();
        command.CommandText = "SELECT id, url, title, created_utc FROM bookmarks ORDER BY id DESC LIMIT 200;";
        using var reader = command.ExecuteReader();
        var list = new List<BrowserBookmark>();
        while (reader.Read())
        {
            var id = reader.GetInt64(0);
            var url = reader.GetString(1);
            var title = CleanText(reader.GetString(2), HostOf(url));
            var created = reader.GetString(3);
            list.Add(new BrowserBookmark(id, url, title, HostOf(url), created));
        }
        return list;
    }

    internal bool ToggleBookmark(string url, string title)
    {
        lock (_gate)
        {
            try
            {
                EnsureSchema();
                using var connection = Open(SqliteOpenMode.ReadWrite);
                using var check = connection.CreateCommand();
                check.CommandText = "SELECT id FROM bookmarks WHERE url = $url LIMIT 1;";
                check.Parameters.AddWithValue("$url", url);
                if (check.ExecuteScalar() is not null)
                {
                    using var del = connection.CreateCommand();
                    del.CommandText = "DELETE FROM bookmarks WHERE url = $url;";
                    del.Parameters.AddWithValue("$url", url);
                    del.ExecuteNonQuery();
                    return false;
                }

                using var insert = connection.CreateCommand();
                insert.CommandText = "INSERT INTO bookmarks(url, title, created_utc) VALUES ($url, $title, $ts);";
                insert.Parameters.AddWithValue("$url", url);
                insert.Parameters.AddWithValue("$title", CleanText(title, HostOf(url)));
                insert.Parameters.AddWithValue("$ts", DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture));
                insert.ExecuteNonQuery();
                return true;
            }
            catch (Exception ex) when (IsStorageFailure(ex)) { Report(ex); return false; }
        }
    }

    internal bool RemoveBookmark(string url)
    {
        lock (_gate)
        {
            try
            {
                if (!HasDatabase()) return false;
                using var connection = Open(SqliteOpenMode.ReadWrite);
                using var del = connection.CreateCommand();
                del.CommandText = "DELETE FROM bookmarks WHERE url = $url;";
                del.Parameters.AddWithValue("$url", url);
                return del.ExecuteNonQuery() > 0;
            }
            catch (Exception ex) when (IsStorageFailure(ex)) { Report(ex); return false; }
        }
    }

    internal bool IsBookmarked(string url)
    {
        lock (_gate)
        {
            try
            {
                if (!HasDatabase()) return false;
                using var connection = Open(SqliteOpenMode.ReadOnly);
                if (Version(connection) != Schema) return false;
                using var command = connection.CreateCommand();
                command.CommandText = "SELECT 1 FROM bookmarks WHERE url = $url LIMIT 1;";
                command.Parameters.AddWithValue("$url", url);
                return command.ExecuteScalar() is not null;
            }
            catch (Exception ex) when (IsStorageFailure(ex)) { Report(ex); return false; }
        }
    }

    internal IReadOnlyList<BrowserHistoryItem> ReadHistory(int limit = 200)
    {
        lock (_gate)
        {
            try
            {
                if (!HasDatabase()) return [];
                using var connection = Open(SqliteOpenMode.ReadOnly);
                if (Version(connection) != Schema) return [];
                return ReadHistory(connection, limit);
            }
            catch (Exception ex) when (IsStorageFailure(ex)) { Report(ex); return []; }
        }
    }

    private static IReadOnlyList<BrowserHistoryItem> ReadHistory(SqliteConnection connection, int limit)
    {
        using var command = connection.CreateCommand();
        command.CommandText = "SELECT id, url, title, visited_utc FROM history ORDER BY id DESC LIMIT $limit;";
        command.Parameters.AddWithValue("$limit", Math.Clamp(limit, 1, HistoryLimit));
        using var reader = command.ExecuteReader();
        var list = new List<BrowserHistoryItem>();
        while (reader.Read())
        {
            var id = reader.GetInt64(0);
            var url = reader.GetString(1);
            var host = HostOf(url);
            var title = CleanText(reader.GetString(2), host);
            var utc = reader.GetString(3);
            list.Add(new BrowserHistoryItem(id, url, title, host, FormatVisited(utc), utc));
        }
        return list;
    }

    internal void RecordVisit(string url, string title)
    {
        lock (_gate)
        {
            try
            {
                EnsureSchema();
                var cleanedTitle = CleanText(title, HostOf(url));
                var now = DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture);
                using var connection = Open(SqliteOpenMode.ReadWrite);
                using var latest = connection.CreateCommand();
                latest.CommandText = "SELECT id, url FROM history ORDER BY id DESC LIMIT 1;";
                using var r = latest.ExecuteReader();
                if (r.Read() && string.Equals(r.GetString(1), url, StringComparison.Ordinal))
                {
                    var latestId = r.GetInt64(0);
                    r.Close();
                    using var upd = connection.CreateCommand();
                    upd.CommandText = "UPDATE history SET title = $title, visited_utc = $ts WHERE id = $id;";
                    upd.Parameters.AddWithValue("$title", cleanedTitle);
                    upd.Parameters.AddWithValue("$ts", now);
                    upd.Parameters.AddWithValue("$id", latestId);
                    upd.ExecuteNonQuery();
                    return;
                }
                r.Close();

                using var insert = connection.CreateCommand();
                insert.CommandText = $"""
                    INSERT INTO history(url, title, visited_utc) VALUES ($url, $title, $ts);
                    DELETE FROM history WHERE id NOT IN (SELECT id FROM history ORDER BY id DESC LIMIT {HistoryLimit});
                    """;
                insert.Parameters.AddWithValue("$url", url);
                insert.Parameters.AddWithValue("$title", cleanedTitle);
                insert.Parameters.AddWithValue("$ts", now);
                insert.ExecuteNonQuery();
            }
            catch (Exception ex) when (IsStorageFailure(ex)) { Report(ex); }
        }
    }

    internal void DeleteHistoryItem(long id)
    {
        lock (_gate)
        {
            try
            {
                if (!HasDatabase()) return;
                using var connection = Open(SqliteOpenMode.ReadWrite);
                using var del = connection.CreateCommand();
                del.CommandText = "DELETE FROM history WHERE id = $id;";
                del.Parameters.AddWithValue("$id", id);
                del.ExecuteNonQuery();
            }
            catch (Exception ex) when (IsStorageFailure(ex)) { Report(ex); }
        }
    }

    internal void ClearHistorySince(DateTimeOffset? since)
    {
        if (since is null)
        {
            ClearHistory();
            return;
        }
        lock (_gate)
        {
            try
            {
                if (!HasDatabase()) return;
                var cutoff = since.Value.UtcDateTime.ToString("o", CultureInfo.InvariantCulture);
                using var connection = Open(SqliteOpenMode.ReadWrite);
                using var del = connection.CreateCommand();
                del.CommandText = "DELETE FROM history WHERE visited_utc >= $cutoff;";
                del.Parameters.AddWithValue("$cutoff", cutoff);
                del.ExecuteNonQuery();
            }
            catch (Exception ex) when (IsStorageFailure(ex)) { Report(ex); }
        }
    }

    internal static string ExportBookmarksHtml(IReadOnlyList<BrowserBookmark> bookmarks)
    {
        var sb = new System.Text.StringBuilder();
        sb.AppendLine("<!DOCTYPE NETSCAPE-Bookmark-file-1>");
        sb.AppendLine("<!-- This is an automatically generated file.");
        sb.AppendLine("     It will be read and overwritten.");
        sb.AppendLine("     DO NOT EDIT! -->");
        sb.AppendLine("<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">");
        sb.AppendLine("<TITLE>Makaw Compass Bookmarks</TITLE>");
        sb.AppendLine("<H1>Makaw Compass Bookmarks</H1>");
        sb.AppendLine("<DL><p>");
        foreach (var b in bookmarks)
        {
            var unix = DateTimeOffset.TryParse(b.CreatedUtc, out var dt) ? dt.ToUnixTimeSeconds() : DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            sb.AppendLine($"    <DT><A HREF=\"{System.Net.WebUtility.HtmlEncode(b.Url)}\" ADD_DATE=\"{unix}\">{System.Net.WebUtility.HtmlEncode(b.Title)}</A>");
        }
        sb.AppendLine("</DL><p>");
        return sb.ToString();
    }

    internal void ClearHistory()
    {
        lock (_gate)
        {
            try
            {
                if (!HasDatabase()) return;
                using var connection = Open(SqliteOpenMode.ReadWrite);
                using var del = connection.CreateCommand();
                del.CommandText = "DELETE FROM history;";
                del.ExecuteNonQuery();
            }
            catch (Exception ex) when (IsStorageFailure(ex)) { Report(ex); }
        }
    }

    private void EnsureSchema()
    {
        if (HasDatabase()) return;
        CreateOrUpgradeSchema();
    }

    private void CreateOrUpgradeSchema()
    {
        using var connection = OpenForSchema();
        using var command = connection.CreateCommand();
        command.CommandText = $"""
            CREATE TABLE IF NOT EXISTS bookmarks (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                url TEXT NOT NULL UNIQUE,
                title TEXT NOT NULL,
                created_utc TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                url TEXT NOT NULL,
                title TEXT NOT NULL,
                visited_utc TEXT NOT NULL
            );
            PRAGMA user_version = {Schema};
            """;
        command.ExecuteNonQuery();
    }

    private SqliteConnection OpenForSchema()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(_database)!);
        if (!HasDatabase())
        {
            using var file = new FileStream(_database, FileMode.CreateNew, FileAccess.Write, FileShare.None);
        }
        return Open(SqliteOpenMode.ReadWrite);
    }

    private bool HasDatabase()
    {
        try
        {
            var attributes = File.GetAttributes(_database);
            if ((attributes & (FileAttributes.Directory | FileAttributes.ReparsePoint | FileAttributes.Device)) != 0)
                throw new IOException("Browser library is not an ordinary file.");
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

    private static int Version(SqliteConnection connection)
    {
        using var command = connection.CreateCommand();
        command.CommandText = "PRAGMA user_version;";
        return Convert.ToInt32(command.ExecuteScalar());
    }

    private static string HostOf(string url) =>
        Uri.TryCreate(url, UriKind.Absolute, out var uri) && !string.IsNullOrEmpty(uri.IdnHost) ? uri.IdnHost : url;

    private static string CleanText(string value, string fallback)
    {
        var trimmed = string.Concat(value.Take(160).Where(c => !char.IsControl(c))).Trim();
        return trimmed.Length == 0 ? fallback : trimmed;
    }

    private static string FormatVisited(string utc)
    {
        if (!DateTime.TryParse(utc, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var dt)) return "";
        var local = dt.ToLocalTime();
        var today = DateTime.Now.Date;
        if (local.Date == today) return $"Today · {local:HH:mm}";
        if (local.Date == today.AddDays(-1)) return $"Yesterday · {local:HH:mm}";
        return $"{local:MMM d} · {local:HH:mm}";
    }

    private static bool IsStorageFailure(Exception ex) => ex is IOException or UnauthorizedAccessException or SqliteException;

    private static void Report(Exception ex) =>
        System.Diagnostics.Debug.WriteLine($"Browser library: {ex.GetType().Name} (0x{ex.HResult:X8})");
}
