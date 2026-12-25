using Makaw.Desktop.Platform;

namespace Makaw.Desktop.Application;

// One explicitly chosen project and one buffer for the preview. No disk-backed drafts,
// implicit saves, project restore, or Recent entry until the corresponding gates exist.
internal sealed class StudioWorkspace
{
    internal StudioProject? Project { get; private set; }
    internal FolderListing? Folder { get; private set; }
    internal StudioDocument? Document { get; private set; }
    internal string Draft { get; private set; } = "";
    internal bool IsDirty => Document is { } document && Draft != document.Text.Value;

    internal void SetProject(StudioListing listing)
    {
        Project = listing.Project;
        Folder = listing.Folder;
        SetDocument(null);
    }

    internal void ClearProject()
    {
        Project = null;
        Folder = null;
        SetDocument(null);
    }

    internal void SetFolder(FolderListing listing) => Folder = listing;

    internal void SetDocument(StudioDocument? document)
    {
        Document = document;
        Draft = document?.Text.Value ?? "";
    }

    internal void Edit(string normalized)
    {
        if (Document is not null) Draft = normalized;
    }
}
