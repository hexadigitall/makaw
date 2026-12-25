using System.Runtime.InteropServices;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private FolderListing? _folder;
    private bool CanBrowseFiles => CanWork && _panel == ShellPanel.Files;

    private Control[] RegisterFilesCommands()
    {
        Add("Files", ShowFiles, () => CanWork);
        Add("PickFolder", StartFolderPicker, () => CanWork, VirtualKey.O, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);
        Add("ParentFolder", () =>
        {
            if (_folder is { Parent: { } parent } listing) { StartFolderRead(listing.Root, parent, listing.Path); }
        }, () => CanBrowseFiles && _folder?.Parent is not null);
        Add("RefreshFolder", () =>
        {
            if (_folder is { } listing) { StartFolderRead(listing.Root, listing.Path, SelectedFolderEntry?.Path); }
        }, () => CanBrowseFiles && _folder is not null);
        Add("OpenFolderItem", OpenFolderItem, () => CanBrowseFiles && SelectedFolderEntry?.CanOpen(_docxPreview) == true);
        return [OpenFolderMenu, HomeOpenFolder, FilesReader, FilesChoose, FilesUp, FilesRefresh, FilesOpen];
    }

    private FolderEntry? SelectedFolderEntry => FilesList.SelectedItem as FolderEntry;

    private void ShowFiles()
    {
        ShowPanel(ShellPanel.Files);
        FocusFiles();
    }

    private void FocusFiles()
    {
        if (_panel != ShellPanel.Files) { return; }
        if (SelectedFolderEntry is { } selected) { FilesList.ScrollIntoView(selected); }
        if (_folder?.Entries.Count > 0 && FilesList.Focus(FocusState.Programmatic)) { return; }
        FilesChoose.Focus(FocusState.Programmatic);
    }

    private void StartFolderPicker()
    {
        var previous = Root.XamlRoot is { } root ? FocusManager.GetFocusedElement(root) as Control : null;
        var loaded = false;
        StartWork(async token =>
        {
            string? path;
            try { path = await DocumentPicker.PickFolderAsync(AppWindow.Id, token); }
            catch (Exception ex) when (ex is COMException or UnauthorizedAccessException)
            {
                token.ThrowIfCancellationRequested();
                ShowIssue("Windows couldn’t open the folder picker. Try Open Folder again.");
                return;
            }

            if (path is not null) { loaded = await ReadFolderAsync(path, path, null, token); }
        }, () =>
        {
            if (loaded) { FocusFiles(); }
            else { RestorePickerFocus(previous, _panel == ShellPanel.Home ? HomeOpenFolder : null); }
        });
    }

    private void StartFolderRead(string root, string path, string? select) =>
        StartWork(async token => { await ReadFolderAsync(root, path, select, token); }, FocusFiles);

    private async Task<bool> ReadFolderAsync(string root, string path, string? select, CancellationToken token)
    {
        SetStatus("Reading folder…");
        FolderListing snapshot;
        try { snapshot = await Task.Run(() => FolderBrowser.Read(root, path, token, _docxPreview), token); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException or ArgumentException)
        {
            token.ThrowIfCancellationRequested();
            ShowIssue(ex switch
            {
                FileNotFoundException or DirectoryNotFoundException => "This folder is no longer available. Choose another folder or refresh.",
                UnauthorizedAccessException => "Makaw can’t browse this folder. Check its permissions or choose another folder.",
                NotSupportedException or ArgumentException => "Choose a supported folder on a local drive.",
                _ => "Makaw couldn’t read this folder. Try again or choose another folder.",
            });
            return false;
        }

        token.ThrowIfCancellationRequested();
        _folder = snapshot;
        FilesLocation.Text = snapshot.Path;
        ToolTipService.SetToolTip(FilesLocation, snapshot.Path);
        FilesList.ItemsSource = snapshot.Entries;
        FilesList.SelectedItem = snapshot.Entries.FirstOrDefault(row => string.Equals(row.Path, select, StringComparison.OrdinalIgnoreCase));
        FilesEmpty.Visibility = snapshot.Entries.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        FilesEmpty.Text = snapshot.IsPartial ? "No visible items in this partial listing." : "This folder has no visible files or subfolders.";
        FilesSummary.Text = snapshot.IsPartial
            ? $"Partial listing: {snapshot.Entries.Count} visible items. Choose a smaller folder for a complete listing."
            : $"{snapshot.Entries.Count} visible items. Open folders and {(_docxPreview ? "PDFs and DOCX files" : "PDFs")}; other files are shown for reference.";
        ShowPanel(ShellPanel.Files);
        UpdateTitleNavigation();
        SetStatus(snapshot.IsPartial ? "Folder listing is partial" : "Folder ready");
        return true;
    }

    private void OpenFolderItem()
    {
        if (_folder is not { } listing || SelectedFolderEntry is not { } entry) { return; }
        if (entry.IsDirectory)
        {
            StartFolderRead(listing.Root, entry.Path, null);
            return;
        }

        StartWork(async token =>
        {
            if (_docxPreview && entry.IsDocx)
            {
                await OpenAsync(entry.Path, token, listing.Root);
                return;
            }

            try { await Task.Run(() => FolderBrowser.CheckPdf(listing.Root, entry), token); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException)
            {
                token.ThrowIfCancellationRequested();
                ShowIssue("This PDF is missing or no longer accessible. Refresh the folder and try again.");
                return;
            }

            token.ThrowIfCancellationRequested();
            await OpenAsync(entry.Path, token);
        }, FocusFiles);
    }

    private void OnFilesSelectionChanged(object sender, SelectionChangedEventArgs args) => RefreshCommands();

    private void OnFilesKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key == VirtualKey.Enter)
        {
            Execute("OpenFolderItem");
            args.Handled = true;
        }
    }

    private void OnFilesDoubleTapped(object sender, DoubleTappedRoutedEventArgs args)
    {
        if (args.OriginalSource is FrameworkElement { DataContext: FolderEntry entry } && entry == SelectedFolderEntry)
        {
            Execute("OpenFolderItem");
            args.Handled = true;
        }
    }
}
