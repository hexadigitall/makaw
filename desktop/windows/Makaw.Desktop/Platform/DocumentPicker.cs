using Microsoft.UI;
using Microsoft.Windows.Storage.Pickers;

namespace Makaw.Desktop.Platform;

internal static class DocumentPicker
{
    internal static async Task<string?> PickDocumentAsync(WindowId owner, bool allowDocx, CancellationToken cancellationToken, bool allowExtra = false)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var picker = new FileOpenPicker(owner)
        {
            SuggestedStartLocation = PickerLocationId.DocumentsLibrary,
        };
        picker.FileTypeFilter.Add(".pdf");
        if (allowDocx) picker.FileTypeFilter.Add(".docx");
        if (allowExtra)
        {
            foreach (var ext in new[]
            {
                ".pdfa", ".pdfx", ".pdfe", ".pdfua", ".fdf", ".xfdf", ".xps", ".oxps", ".djvu", ".ps", ".eps",
                ".doc", ".docm", ".dotx", ".dotm", ".dot", ".odt", ".ott", ".fodt", ".rtf", ".abw", ".zabw",
                ".pages", ".hwp", ".hwpx", ".wpd", ".wps", ".wri", ".lwp", ".kwd", ".sdw", ".sxw", ".stw", ".uot", ".mcw", ".mwd", ".cwk",
                ".epub", ".fb2", ".mobi", ".azw", ".azw3", ".azw4", ".kfx", ".lit", ".lrf", ".lrx", ".pdb", ".prc", ".tcr", ".rb", ".snb",
                ".csv", ".tsv", ".xlsx", ".xlsm", ".xlsb", ".xltx", ".xltm", ".xls", ".xlt",
                ".ods", ".ots", ".fods", ".dif", ".sylk", ".slk", ".gnumeric",
                ".wk1", ".wk3", ".wk4", ".wks", ".123", ".numbers", ".ksp", ".sdc", ".sxc", ".stc", ".uos", ".qpw", ".wb1", ".wb2", ".wb3",
                ".pptx", ".pptm", ".potx", ".potm", ".ppsx", ".ppsm", ".ppt", ".pot", ".pps",
                ".odp", ".otp", ".fodp", ".key", ".sdd", ".sxi", ".sti", ".uop", ".odg",
                ".tex", ".latex", ".bib", ".txt", ".md", ".markdown", ".html", ".htm", ".xhtml", ".mhtml", ".mht",
                ".xml", ".xsl", ".xslt", ".rst", ".adoc", ".asciidoc", ".org", ".wiki", ".mediawiki", ".textile",
                ".pod", ".man", ".roff", ".troff", ".groff", ".docbook", ".dita", ".sgml", ".json", ".log",
                ".pub", ".indd", ".idml", ".qxp", ".pmd", ".scriv", ".fdx", ".fountain", ".celtx", ".one", ".onepkg", ".enex",
                ".eml", ".mbox", ".msg", ".oft", ".ics", ".vcf",
                ".zip", ".cbz", ".cbt", ".cbr", ".cb7", ".cba",
                ".svg", ".dxf", ".vsdx", ".vsdm", ".vsd", ".dwg", ".plt", ".cgm", ".wmf", ".emf", ".xar", ".cdr", ".ai"
            })
            {
                picker.FileTypeFilter.Add(ext);
            }
        }
        var result = await picker.PickSingleFileAsync().AsTask(cancellationToken);
        cancellationToken.ThrowIfCancellationRequested();
        return result?.Path;
    }

    internal static async Task<string?> PickAnyFileAsync(WindowId owner, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var picker = new FileOpenPicker(owner)
        {
            SuggestedStartLocation = PickerLocationId.DocumentsLibrary,
        };
        picker.FileTypeFilter.Add("*");
        var result = await picker.PickSingleFileAsync().AsTask(cancellationToken);
        cancellationToken.ThrowIfCancellationRequested();
        return result?.Path;
    }

    internal static async Task<string?> PickSaveFileAsync(
        WindowId owner,
        string suggestedName,
        string fileTypeLabel,
        string extension,
        CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var picker = new FileSavePicker(owner)
        {
            SuggestedStartLocation = PickerLocationId.DocumentsLibrary,
            SuggestedFileName = suggestedName,
        };
        var normalizedExt = extension.StartsWith('.') ? extension : "." + extension;
        picker.FileTypeChoices.Add(fileTypeLabel, [normalizedExt]);
        var result = await picker.PickSaveFileAsync().AsTask(cancellationToken);
        cancellationToken.ThrowIfCancellationRequested();
        return result?.Path;
    }

    internal static async Task<string?> PickSaveFileWithChoicesAsync(
        WindowId owner,
        string suggestedName,
        IReadOnlyList<(string Label, string Extension)> choices,
        CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var picker = new FileSavePicker(owner)
        {
            SuggestedStartLocation = PickerLocationId.DocumentsLibrary,
            SuggestedFileName = suggestedName,
        };
        foreach (var (label, extension) in choices)
        {
            var normalizedExt = extension.StartsWith('.') ? extension : "." + extension;
            picker.FileTypeChoices.Add(label, [normalizedExt]);
        }
        var result = await picker.PickSaveFileAsync().AsTask(cancellationToken);
        cancellationToken.ThrowIfCancellationRequested();
        return result?.Path;
    }

    internal static async Task<string?> PickImageAsync(WindowId owner, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var picker = new FileOpenPicker(owner)
        {
            SuggestedStartLocation = PickerLocationId.PicturesLibrary,
        };
        foreach (var ext in new[] { ".png", ".jpg", ".jpeg", ".gif", ".bmp", ".webp" })
        {
            picker.FileTypeFilter.Add(ext);
        }
        var result = await picker.PickSingleFileAsync().AsTask(cancellationToken);
        cancellationToken.ThrowIfCancellationRequested();
        return result?.Path;
    }

    internal static async Task<string?> PickFileByExtensionsAsync(
        WindowId owner,
        PickerLocationId location,
        string[] extensions,
        CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var picker = new FileOpenPicker(owner)
        {
            SuggestedStartLocation = location,
        };
        foreach (var ext in extensions)
        {
            picker.FileTypeFilter.Add(ext.StartsWith('.') ? ext : "." + ext);
        }
        var result = await picker.PickSingleFileAsync().AsTask(cancellationToken);
        cancellationToken.ThrowIfCancellationRequested();
        return result?.Path;
    }

    internal static async Task<string?> PickFolderAsync(WindowId owner, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var picker = new FolderPicker(owner)
        {
            SuggestedStartLocation = PickerLocationId.DocumentsLibrary,
        };
        var result = await picker.PickSingleFolderAsync().AsTask(cancellationToken);
        cancellationToken.ThrowIfCancellationRequested();
        return result?.Path;
    }
}
