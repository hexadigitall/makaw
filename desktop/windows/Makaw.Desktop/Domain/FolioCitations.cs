using System.Text.Json;

namespace Makaw.Desktop.Domain;

internal enum CitationStyle
{
    Apa7th,
    Mla9,
    Chicago,
    Ieee,
}

internal sealed record BibEntry(
    string Key,
    string EntryType,
    string Author,
    string Title,
    string Year,
    string JournalOrPublisher = "",
    string Volume = "",
    string Issue = "",
    string Pages = "",
    string DoiOrUrl = "");

internal sealed record DocxFootnote(int Id, string Text, bool IsEndnote = false);

internal sealed record DocxComment(int Id, string Author, string Text);

internal sealed record CitationDocumentState(
    CitationStyle Style,
    IReadOnlyList<BibEntry> Entries)
{
    internal string ToJson() => JsonSerializer.Serialize(this);

    internal static CitationDocumentState FromJson(string? json)
    {
        if (string.IsNullOrWhiteSpace(json))
            return new CitationDocumentState(CitationStyle.Apa7th, []);
        try
        {
            return JsonSerializer.Deserialize<CitationDocumentState>(json) ?? new CitationDocumentState(CitationStyle.Apa7th, []);
        }
        catch (JsonException)
        {
            return new CitationDocumentState(CitationStyle.Apa7th, []);
        }
    }
}
