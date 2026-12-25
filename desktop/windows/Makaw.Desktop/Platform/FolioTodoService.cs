using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record TodoTaskItem(
    string Id,
    string Title,
    bool IsCompleted,
    string Priority,
    string DueDate,
    string Notes,
    string CreatedUtc);

internal sealed class TodoListModel
{
    public string Id { get; set; } = "";
    public string Title { get; set; } = "Tasks";
    public List<TodoTaskItem> Tasks { get; set; } = [];
    public string UpdatedUtc { get; set; } = "";
}

internal static partial class FolioTodoStore
{
    private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };

    private static string StorePath(string profile) => Path.Combine(profile, "folio-todos.json");

    internal static List<TodoListModel> Load(string profile)
    {
        if (string.IsNullOrWhiteSpace(profile)) return [];
        var path = StorePath(profile);
        if (!File.Exists(path)) return [];
        try
        {
            var raw = File.ReadAllText(path, Encoding.UTF8);
            var lists = JsonSerializer.Deserialize<List<TodoListModel>>(raw);
            if (lists is null) return [];
            foreach (var list in lists)
            {
                list.Tasks ??= [];
            }
            return lists;
        }
        catch
        {
            return [];
        }
    }

    internal static void Save(string profile, IReadOnlyList<TodoListModel> lists)
    {
        if (string.IsNullOrWhiteSpace(profile)) return;
        Directory.CreateDirectory(profile);
        var path = StorePath(profile);
        var temp = Path.Combine(profile, $".folio-todos-{Guid.NewGuid():N}.tmp");
        try
        {
            var json = JsonSerializer.Serialize(lists, JsonOpts);
            File.WriteAllText(temp, json, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
            File.Move(temp, path, overwrite: true);
        }
        catch
        {
            try { if (File.Exists(temp)) File.Delete(temp); } catch { }
            throw;
        }
    }

    internal static TodoListModel CreateList(string profile, string title)
    {
        var clean = string.IsNullOrWhiteSpace(title) ? "Untitled List" : title.Trim();
        var lists = Load(profile);
        var created = new TodoListModel
        {
            Id = Guid.NewGuid().ToString("N")[..12],
            Title = clean,
            Tasks = [],
            UpdatedUtc = NowUtc(),
        };
        lists.Add(created);
        Save(profile, lists);
        return created;
    }

    internal static TodoListModel RenameList(string profile, string listId, string newTitle)
    {
        var clean = newTitle.Trim();
        if (string.IsNullOrEmpty(clean)) throw new ReaderException("List title cannot be empty.");
        var lists = Load(profile);
        var list = FindList(lists, listId);
        list.Title = clean;
        list.UpdatedUtc = NowUtc();
        Save(profile, lists);
        return list;
    }

    internal static void DeleteList(string profile, string listId)
    {
        var lists = Load(profile);
        if (lists.RemoveAll(l => l.Id == listId) > 0)
        {
            Save(profile, lists);
        }
    }

    internal static TodoTaskItem AddTask(
        string profile,
        string listId,
        string title,
        string priority = "Normal",
        string dueDate = "",
        string notes = "")
    {
        var clean = title.Trim();
        if (string.IsNullOrEmpty(clean)) throw new ReaderException("Task title cannot be empty.");
        var lists = Load(profile);
        var list = FindList(lists, listId);
        var item = new TodoTaskItem(
            Guid.NewGuid().ToString("N")[..12],
            clean,
            false,
            NormalizePriority(priority),
            (dueDate ?? "").Trim(),
            (notes ?? "").Trim(),
            NowUtc());
        list.Tasks.Add(item);
        list.UpdatedUtc = NowUtc();
        Save(profile, lists);
        return item;
    }

    internal static TodoTaskItem ToggleTask(string profile, string listId, string taskId)
    {
        var lists = Load(profile);
        var list = FindList(lists, listId);
        var idx = FindTaskIndex(list, taskId);
        var cur = list.Tasks[idx];
        var updated = cur with { IsCompleted = !cur.IsCompleted };
        list.Tasks[idx] = updated;
        list.UpdatedUtc = NowUtc();
        Save(profile, lists);
        return updated;
    }

    internal static TodoTaskItem UpdateTask(
        string profile,
        string listId,
        string taskId,
        string title,
        string priority,
        string dueDate,
        string notes)
    {
        var clean = title.Trim();
        if (string.IsNullOrEmpty(clean)) throw new ReaderException("Task title cannot be empty.");
        var lists = Load(profile);
        var list = FindList(lists, listId);
        var idx = FindTaskIndex(list, taskId);
        var cur = list.Tasks[idx];
        var updated = cur with
        {
            Title = clean,
            Priority = NormalizePriority(priority),
            DueDate = (dueDate ?? "").Trim(),
            Notes = (notes ?? "").Trim(),
        };
        list.Tasks[idx] = updated;
        list.UpdatedUtc = NowUtc();
        Save(profile, lists);
        return updated;
    }

    internal static void DeleteTask(string profile, string listId, string taskId)
    {
        var lists = Load(profile);
        var list = FindList(lists, listId);
        if (list.Tasks.RemoveAll(t => t.Id == taskId) > 0)
        {
            list.UpdatedUtc = NowUtc();
            Save(profile, lists);
        }
    }

    internal static bool MoveTask(string profile, string listId, string taskId, int delta)
    {
        if (delta == 0) return false;
        var lists = Load(profile);
        var list = FindList(lists, listId);
        var idx = FindTaskIndex(list, taskId);
        var target = idx + delta;
        if (target < 0 || target >= list.Tasks.Count) return false;
        (list.Tasks[idx], list.Tasks[target]) = (list.Tasks[target], list.Tasks[idx]);
        list.UpdatedUtc = NowUtc();
        Save(profile, lists);
        return true;
    }

    internal static int ClearCompleted(string profile, string listId)
    {
        var lists = Load(profile);
        var list = FindList(lists, listId);
        var removed = list.Tasks.RemoveAll(t => t.IsCompleted);
        if (removed > 0)
        {
            list.UpdatedUtc = NowUtc();
            Save(profile, lists);
        }
        return removed;
    }

    internal static string ExportListToMarkdown(TodoListModel list)
    {
        var sb = new StringBuilder();
        sb.Append("# ").AppendLine(string.IsNullOrWhiteSpace(list.Title) ? "Todo List" : list.Title.Trim());
        sb.AppendLine();
        foreach (var t in list.Tasks)
        {
            sb.Append(t.IsCompleted ? "- [x] " : "- [ ] ").Append(t.Title);
            if (!string.Equals(t.Priority, "Normal", StringComparison.OrdinalIgnoreCase))
            {
                sb.Append($" [{t.Priority}]");
            }
            if (!string.IsNullOrWhiteSpace(t.DueDate))
            {
                sb.Append($" (due: {t.DueDate})");
            }
            sb.AppendLine();
            if (!string.IsNullOrWhiteSpace(t.Notes))
            {
                sb.Append("  > ").AppendLine(t.Notes);
            }
        }
        return sb.ToString();
    }

    internal static void ExportListToMarkdownFile(string outputPath, TodoListModel list)
    {
        if (string.IsNullOrWhiteSpace(outputPath) || FileExclusionFilter.ShouldExclude(outputPath))
            throw new ReaderException("This export path is excluded by Makaw's security rules.");
        var dir = Path.GetDirectoryName(Path.GetFullPath(outputPath));
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
        File.WriteAllText(outputPath, ExportListToMarkdown(list), new UTF8Encoding(false));
    }

    internal static TodoListModel ImportChecklistFromMarkdown(string title, string markdown)
    {
        var lines = (markdown ?? "").Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');
        var listTitle = string.IsNullOrWhiteSpace(title) ? "Imported Todos" : title.Trim();
        var tasks = new List<TodoTaskItem>();
        foreach (var raw in lines)
        {
            var trimmed = raw.Trim();
            if (trimmed.StartsWith("# ", StringComparison.Ordinal) && string.IsNullOrWhiteSpace(title))
            {
                listTitle = trimmed[2..].Trim();
                continue;
            }
            var m = ChecklistLineRegex().Match(trimmed);
            if (!m.Success) continue;
            var done = string.Equals(m.Groups["chk"].Value, "x", StringComparison.OrdinalIgnoreCase);
            var body = m.Groups["text"].Value.Trim();
            if (body.Length == 0) continue;
            var priority = "Normal";
            var due = "";
            var pm = PriorityTagRegex().Match(body);
            if (pm.Success)
            {
                priority = NormalizePriority(pm.Groups[1].Value);
                body = PriorityTagRegex().Replace(body, "").Trim();
            }
            var dm = DueTagRegex().Match(body);
            if (dm.Success)
            {
                due = dm.Groups[1].Value.Trim();
                body = DueTagRegex().Replace(body, "").Trim();
            }
            tasks.Add(new TodoTaskItem(
                Guid.NewGuid().ToString("N")[..12],
                body,
                done,
                priority,
                due,
                "",
                NowUtc()));
        }

        return new TodoListModel
        {
            Id = Guid.NewGuid().ToString("N")[..12],
            Title = listTitle,
            Tasks = tasks,
            UpdatedUtc = NowUtc(),
        };
    }

    private static TodoListModel FindList(List<TodoListModel> lists, string listId) =>
        lists.FirstOrDefault(l => l.Id == listId)
        ?? throw new ReaderException("Selected todo list no longer exists.");

    private static int FindTaskIndex(TodoListModel list, string taskId)
    {
        var idx = list.Tasks.FindIndex(t => t.Id == taskId);
        if (idx < 0) throw new ReaderException("Selected todo task no longer exists.");
        return idx;
    }

    private static string NormalizePriority(string? p) => (p ?? "").Trim().ToLowerInvariant() switch
    {
        "high" or "urgent" => "High",
        "low" => "Low",
        _ => "Normal",
    };

    private static string NowUtc() => DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture);

    [GeneratedRegex(@"^[-*]\s*\[(?<chk>[ xX])\]\s+(?<text>.+)$")]
    private static partial Regex ChecklistLineRegex();

    [GeneratedRegex(@"\[(High|Normal|Low)\]", RegexOptions.IgnoreCase)]
    private static partial Regex PriorityTagRegex();

    [GeneratedRegex(@"\(due:\s*([^)]+)\)", RegexOptions.IgnoreCase)]
    private static partial Regex DueTagRegex();
}
