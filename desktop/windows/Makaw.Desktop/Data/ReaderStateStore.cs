using Makaw.Desktop.Domain;
using Microsoft.Data.Sqlite;

namespace Makaw.Desktop.Data;

internal sealed class ReaderStateStore(string profileDirectory)
{
    private readonly string _connectionString = new SqliteConnectionStringBuilder
    {
        DataSource = Path.Combine(profileDirectory, "makaw.db"),
        ForeignKeys = true,
        Pooling = false,
    }.ToString();

    public void Initialize()
    {
        Directory.CreateDirectory(profileDirectory);
        using var connection = Open();
        EnsureSchema(connection);
    }

    public (WindowState? Window, List<DocumentState> Recent) ReadStartupState(bool allowDocx = false)
    {
        Directory.CreateDirectory(profileDirectory);
        using var connection = Open();
        EnsureSchema(connection);
        return (ReadWindow(connection), ReadRecent(connection, allowDocx));
    }

    private static void EnsureSchema(SqliteConnection connection)
    {
        using var command = connection.CreateCommand();
        command.CommandText = "PRAGMA user_version;";
        var version = Convert.ToInt32(command.ExecuteScalar());
        if (version == 1)
        {
            return;
        }

        if (version != 0)
        {
            throw new ReaderException("This reading profile needs a newer Makaw Desktop build.");
        }

        using var transaction = connection.BeginTransaction();
        command.Transaction = transaction;
        command.CommandText = """
            CREATE TABLE reader_documents (
                id TEXT PRIMARY KEY, path TEXT NOT NULL, content_hash TEXT NOT NULL,
                page INTEGER NOT NULL CHECK (page >= 1), page_count INTEGER NOT NULL CHECK (page_count >= page),
                last_opened INTEGER NOT NULL
            );
            CREATE INDEX reader_documents_last_opened ON reader_documents(last_opened DESC);
            CREATE TABLE reader_bookmarks (
                document_id TEXT NOT NULL REFERENCES reader_documents(id) ON DELETE CASCADE,
                page INTEGER NOT NULL CHECK (page >= 1), PRIMARY KEY(document_id, page)
            );
            CREATE TABLE desktop_window (
                id INTEGER PRIMARY KEY CHECK (id = 1), x INTEGER NOT NULL, y INTEGER NOT NULL,
                width INTEGER NOT NULL, height INTEGER NOT NULL, maximized INTEGER NOT NULL,
                sidebar_width REAL NOT NULL, inspector_width REAL NOT NULL,
                sidebar_visible INTEGER NOT NULL, inspector_visible INTEGER NOT NULL
            );
            PRAGMA user_version = 1;
            """;
        command.ExecuteNonQuery();
        transaction.Commit();
    }

    public DocumentState? ReadDocument(FileReference source)
    {
        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = "SELECT id, path, content_hash, page, page_count, last_opened FROM reader_documents WHERE id = $id;";
        command.Parameters.AddWithValue("$id", source.Id);
        using var reader = command.ExecuteReader();
        return reader.Read() ? ReadDocument(reader) : null;
    }

    public List<DocumentState> ReadRecent(bool allowDocx = false)
    {
        using var connection = Open();
        return ReadRecent(connection, allowDocx);
    }

    private static List<DocumentState> ReadRecent(SqliteConnection connection, bool allowDocx)
    {
        using var command = connection.CreateCommand();
        command.CommandText = "SELECT id, path, content_hash, page, page_count, last_opened FROM reader_documents ORDER BY last_opened DESC;";
        using var reader = command.ExecuteReader();
        var documents = new List<DocumentState>();
        while (documents.Count < 12 && reader.Read())
        {
            var document = ReadDocument(reader);
            if ((allowDocx || !document.Source.IsDocx) && !FileExclusionFilter.ShouldExclude(document.Source.Path))
            {
                documents.Add(document);
            }
        }

        return documents;
    }

    public void SavePosition(DocumentState document)
    {
        if (FileExclusionFilter.ShouldExclude(document.Source.Path))
        {
            throw new ReaderException("This file cannot be added to Recent.");
        }

        using var connection = Open();
        using var transaction = connection.BeginTransaction();
        using var command = connection.CreateCommand();
        command.Transaction = transaction;
        // A new source at the same path cannot inherit the old content's anchors.
        command.CommandText = """
            DELETE FROM reader_bookmarks WHERE document_id = $id AND EXISTS (
                SELECT 1 FROM reader_documents WHERE id = $id AND content_hash <> $hash
            );
            INSERT INTO reader_documents(id, path, content_hash, page, page_count, last_opened)
            VALUES ($id, $path, $hash, $page, $count, $opened)
            ON CONFLICT(id) DO UPDATE SET path = excluded.path, content_hash = excluded.content_hash,
                page = excluded.page, page_count = excluded.page_count, last_opened = excluded.last_opened;
            """;
        command.Parameters.AddWithValue("$id", document.Source.Id);
        command.Parameters.AddWithValue("$path", document.Source.Path);
        command.Parameters.AddWithValue("$hash", document.ContentHash);
        command.Parameters.AddWithValue("$page", document.Page);
        command.Parameters.AddWithValue("$count", document.PageCount);
        command.Parameters.AddWithValue("$opened", document.LastOpened);
        command.ExecuteNonQuery();
        transaction.Commit();
    }

    public List<int> ReadBookmarks(DocumentState document)
    {
        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = """
            SELECT b.page FROM reader_bookmarks b JOIN reader_documents d ON b.document_id = d.id
            WHERE d.id = $id AND d.content_hash = $hash ORDER BY b.page;
            """;
        command.Parameters.AddWithValue("$id", document.Source.Id);
        command.Parameters.AddWithValue("$hash", document.ContentHash);
        using var reader = command.ExecuteReader();
        var pages = new List<int>();
        while (reader.Read())
        {
            pages.Add(reader.GetInt32(0));
        }

        return pages;
    }

    public void SetBookmark(DocumentState document, bool enabled)
    {
        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = enabled
            ? """
                INSERT OR IGNORE INTO reader_bookmarks(document_id, page)
                SELECT id, $page FROM reader_documents WHERE id = $id AND content_hash = $hash;
                """
            : """
                DELETE FROM reader_bookmarks WHERE page = $page AND document_id IN (
                    SELECT id FROM reader_documents WHERE id = $id AND content_hash = $hash
                );
                """;
        command.Parameters.AddWithValue("$id", document.Source.Id);
        command.Parameters.AddWithValue("$hash", document.ContentHash);
        command.Parameters.AddWithValue("$page", document.Page);
        command.ExecuteNonQuery();
    }

    public bool RemoveDocument(string documentId)
    {
        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = "DELETE FROM reader_documents WHERE id = $id;";
        command.Parameters.AddWithValue("$id", documentId);
        return command.ExecuteNonQuery() > 0;
    }

    public WindowState? ReadWindow()
    {
        using var connection = Open();
        return ReadWindow(connection);
    }

    private static WindowState? ReadWindow(SqliteConnection connection)
    {
        using var command = connection.CreateCommand();
        command.CommandText = """
            SELECT x, y, width, height, maximized, sidebar_width, inspector_width,
                sidebar_visible, inspector_visible FROM desktop_window WHERE id = 1;
            """;
        using var row = command.ExecuteReader();
        return row.Read() ? new WindowState(row.GetInt32(0), row.GetInt32(1), row.GetInt32(2),
            row.GetInt32(3), row.GetBoolean(4), row.GetDouble(5), row.GetDouble(6),
            row.GetBoolean(7), row.GetBoolean(8)) : null;
    }

    public void SaveWindow(WindowState state)
    {
        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = """
            INSERT OR REPLACE INTO desktop_window VALUES (1, $x, $y, $width, $height, $maximized,
                $sidebar_width, $inspector_width, $sidebar_visible, $inspector_visible);
            """;
        command.Parameters.AddWithValue("$x", state.X);
        command.Parameters.AddWithValue("$y", state.Y);
        command.Parameters.AddWithValue("$width", state.Width);
        command.Parameters.AddWithValue("$height", state.Height);
        command.Parameters.AddWithValue("$maximized", state.Maximized);
        command.Parameters.AddWithValue("$sidebar_width", state.SidebarWidth);
        command.Parameters.AddWithValue("$inspector_width", state.InspectorWidth);
        command.Parameters.AddWithValue("$sidebar_visible", state.SidebarVisible);
        command.Parameters.AddWithValue("$inspector_visible", state.InspectorVisible);
        command.ExecuteNonQuery();
    }

    private SqliteConnection Open()
    {
        var connection = new SqliteConnection(_connectionString);
        try
        {
            connection.Open();
            return connection;
        }
        catch
        {
            connection.Dispose();
            throw;
        }
    }

    private static DocumentState ReadDocument(SqliteDataReader reader) => new(
        new FileReference(reader.GetString(0), reader.GetString(1)), reader.GetString(2),
        reader.GetInt32(3), reader.GetInt32(4), reader.GetInt64(5));
}
