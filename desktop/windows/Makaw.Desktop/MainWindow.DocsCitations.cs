using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private CitationDocumentState _docsCitations = new(CitationStyle.Apa7th, []);

    private Control[] RegisterDocsCitationsCommands()
    {
        if (!_unified) return [];

        Add("DocsInsertFootnote", () => _ = ShowDocsFootnoteDialogAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);
        Add("DocsInsertComment", () => _ = ShowDocsCommentDialogAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);
        Add("DocsCitationsManager", () => _ = ShowDocsCitationsDialogAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);
        Add("DocsInsertToc", InsertDocsAutoToc, () => _activeDocTool == ActiveDocTool.DocsStudio);
        Add("DocsInsertTitlePage", () => _ = ShowDocsTitlePageDialogAsync(), () => _activeDocTool == ActiveDocTool.DocsStudio && !_modalDialogOpen);

        return
        [
            DocsInsertFootnoteButton,
            DocsInsertCommentButton,
            DocsCitationsManagerButton,
            DocsAutoTocButton,
            DocsTitlePageButton,
        ];
    }

    private async Task<ContentDialogResult> ShowDocsDialogWithRetryAsync(ContentDialog dialog)
    {
        try
        {
            return await dialog.ShowAsync();
        }
        catch (COMException) when (!_closing)
        {
            await Task.Delay(250);
            if (_closing || Root.XamlRoot is null) return ContentDialogResult.None;
            return await dialog.ShowAsync();
        }
    }

    private void ReloadDocsCitationsFromMarkup(string markup)
    {
        var (state, _) = CitationFormatterService.ExtractBibAndBody(markup);
        _docsCitations = state;
    }

    private async Task ShowDocsFootnoteDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var cur = NormalizeCr(DocsEditorBox.Text);
            int NextIdFor(bool endnote)
            {
                var pattern = endnote ? @"\[\^e(\d+)\]" : @"\[\^(\d+)\]";
                return Regex.Matches(cur, pattern)
                    .Select(m => int.TryParse(m.Groups[1].Value, out var n) ? n : 0)
                    .DefaultIfEmpty(0)
                    .Max() + 1;
            }
            var nextId = NextIdFor(endnote: false);

            var noteBox = new TextBox
            {
                Header = $"Footnote [{nextId}] Text",
                PlaceholderText = "Enter scholarly footnote or commentary…",
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                MinWidth = 420,
                MinHeight = 80,
            };
            AutomationProperties.SetAutomationId(noteBox, "DocsFootnoteInput");

            var endnoteToggle = new ToggleButton
            {
                Content = "Endnote (collected at document end)",
                HorizontalAlignment = HorizontalAlignment.Left,
            };
            AutomationProperties.SetAutomationId(endnoteToggle, "DocsFootnoteEndnoteToggle");

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Insert Footnote",
                Content = new StackPanel { Spacing = 10, Children = { noteBox, endnoteToggle } },
                PrimaryButtonText = $"Insert [^{nextId}]",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            endnoteToggle.Checked += (_, _) =>
            {
                var enNext = NextIdFor(endnote: true);
                noteBox.Header = $"Endnote [{enNext}] Text";
                dialog.Title = "Insert Endnote";
                dialog.PrimaryButtonText = $"Insert [^e{enNext}]";
            };
            endnoteToggle.Unchecked += (_, _) =>
            {
                var fnNext = NextIdFor(endnote: false);
                noteBox.Header = $"Footnote [{fnNext}] Text";
                dialog.Title = "Insert Footnote";
                dialog.PrimaryButtonText = $"Insert [^{fnNext}]";
            };
            AutomationProperties.SetAutomationId(dialog, "DocsFootnoteDialog");

            if (await ShowDocsDialogWithRetryAsync(dialog) != ContentDialogResult.Primary) return;
            var noteText = (noteBox.Text ?? "").Replace("\r", " ", StringComparison.Ordinal).Replace("\n", " ", StringComparison.Ordinal).Trim();
            if (noteText.Length == 0) return;

            var isEndnote = endnoteToggle.IsChecked == true;
            var insertId = NextIdFor(isEndnote);
            var refToken = isEndnote ? $"[^e{insertId}]" : $"[^{insertId}]";
            var pos = Math.Clamp(DocsEditorBox.SelectionStart, 0, cur.Length);
            var (bibState, bodyWithoutBib) = CitationFormatterService.ExtractBibAndBody(cur);
            if (pos > bodyWithoutBib.Length) pos = bodyWithoutBib.Length;
            var withRef = string.Concat(bodyWithoutBib.AsSpan(0, pos), refToken, bodyWithoutBib.AsSpan(pos));
            var withDef = $"{withRef.TrimEnd()}\n\n{refToken}: {noteText}";
            var finalMarkup = bibState.Entries.Count > 0 ? CitationFormatterService.InjectBibComment(bibState, withDef) : withDef;

            ApplyUpdatedDocsMarkup(finalMarkup, pos + refToken.Length, $"Inserted {(isEndnote ? "endnote" : "footnote")} {refToken}");
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private async Task ShowDocsCommentDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var cur = NormalizeCr(DocsEditorBox.Text);
            var nextId = Regex.Matches(cur, @"\[\^c(\d+)\]")
                .Select(m => int.TryParse(m.Groups[1].Value, out var n) ? n : 0)
                .DefaultIfEmpty(0)
                .Max() + 1;

            var authorBox = new TextBox
            {
                Header = "Author",
                Text = "Makaw",
                MinWidth = 420,
            };
            AutomationProperties.SetAutomationId(authorBox, "DocsCommentAuthorInput");

            var noteBox = new TextBox
            {
                Header = $"Comment [{nextId}] Text",
                PlaceholderText = "Enter comment for reviewers…",
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                MinWidth = 420,
                MinHeight = 80,
            };
            AutomationProperties.SetAutomationId(noteBox, "DocsCommentInput");

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Insert Comment",
                Content = new StackPanel { Spacing = 10, Children = { authorBox, noteBox } },
                PrimaryButtonText = $"Insert [^c{nextId}]",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "DocsCommentDialog");

            if (await ShowDocsDialogWithRetryAsync(dialog) != ContentDialogResult.Primary) return;
            var noteText = (noteBox.Text ?? "").Replace("\r", " ", StringComparison.Ordinal).Replace("\n", " ", StringComparison.Ordinal).Trim();
            if (noteText.Length == 0) return;
            var author = (authorBox.Text ?? "").Replace("\r", " ", StringComparison.Ordinal).Replace("\n", " ", StringComparison.Ordinal).Replace("|", " ", StringComparison.Ordinal).Trim();
            if (author.Length == 0) author = "Makaw";

            var refToken = $"[^c{nextId}]";
            var pos = Math.Clamp(DocsEditorBox.SelectionStart, 0, cur.Length);
            var (bibState, bodyWithoutBib) = CitationFormatterService.ExtractBibAndBody(cur);
            if (pos > bodyWithoutBib.Length) pos = bodyWithoutBib.Length;
            var withRef = string.Concat(bodyWithoutBib.AsSpan(0, pos), refToken, bodyWithoutBib.AsSpan(pos));
            var withDef = $"{withRef.TrimEnd()}\n\n{refToken}: {author}|{noteText}";
            var finalMarkup = bibState.Entries.Count > 0 ? CitationFormatterService.InjectBibComment(bibState, withDef) : withDef;

            ApplyUpdatedDocsMarkup(finalMarkup, pos + refToken.Length, $"Inserted comment {refToken}");
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private void InsertDocsAutoToc()
    {
        if (_activeDocTool != ActiveDocTool.DocsStudio) return;
        var cur = NormalizeCr(DocsEditorBox.Text);
        var toc = CitationFormatterService.BuildTableOfContentsMarkdown(cur);
        InsertIntoDocsEditor($"\n{toc}\n\n");
        ShowMakawToast("Inserted Table of Contents");
        SetStatus("Inserted Table of Contents from document headings");
    }

    private async Task ShowDocsTitlePageDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            var titleBox = new TextBox { Header = "Topic / Paper Title", Text = Path.GetFileNameWithoutExtension(_docsStudioPath ?? "Untitled Manuscript"), MinWidth = 440 };
            var authorBox = new TextBox { Header = "Student / Author Name(s)", Text = "Jane A. Doe" };
            var idBox = new TextBox { Header = "Matric / Student ID (optional — for Cover Sheets)", PlaceholderText = "e.g., U2026/CS/042" };
            var deptBox = new TextBox { Header = "Department", Text = "Department of Computer Science" };
            var programBox = new TextBox { Header = "Faculty / Program (optional — for Cover Sheets)", PlaceholderText = "e.g., BSc. Computer Science" };
            var yearBox = new TextBox { Header = "Program Year / Level (optional)", PlaceholderText = "e.g., Year 2 (200 Level)" };
            var instBox = new TextBox { Header = "University / Institution", Text = "Makaw Research Institute" };
            var courseBox = new TextBox { Header = "Course Code & Title", Text = "CS 401: Human-Centered Computing" };
            var lectBox = new TextBox { Header = "Lecturer / Instructor", Text = "Dr. Morgan Vance" };
            var dateBox = new TextBox { Header = "Date", Text = DateTime.Now.ToString("MMMM d, yyyy") };

            var presetBox = new ComboBox { Header = "Scholarly / Cover Standard", HorizontalAlignment = HorizontalAlignment.Stretch };
            presetBox.Items.Add(new ComboBoxItem { Content = "APA 7th Edition (Student Title Page)", Tag = "Apa7th" });
            presetBox.Items.Add(new ComboBoxItem { Content = "MLA 9th Edition (First-Page Header)", Tag = "Mla9" });
            presetBox.Items.Add(new ComboBoxItem { Content = "Chicago / Turabian (Title Page)", Tag = "Chicago" });
            presetBox.Items.Add(new ComboBoxItem { Content = "University / Departmental Cover Sheet", Tag = "UniversityCover" });
            presetBox.Items.Add(new ComboBoxItem { Content = "IEEE Two-Column", Tag = "Ieee" });
            presetBox.SelectedIndex = _docsPageLayout.Preset switch
            {
                DocScholarlyPreset.Mla9 => 1,
                DocScholarlyPreset.Chicago => 2,
                DocScholarlyPreset.UniversityCover => 3,
                DocScholarlyPreset.Ieee => 4,
                _ => 0,
            };

            AutomationProperties.SetAutomationId(presetBox, "DocsTitlePagePresetCombo");
            AutomationProperties.SetAutomationId(titleBox, "DocsTitlePageTitleInput");
            AutomationProperties.SetAutomationId(authorBox, "DocsTitlePageAuthorInput");
            AutomationProperties.SetAutomationId(idBox, "DocsTitlePageIdInput");
            AutomationProperties.SetAutomationId(deptBox, "DocsTitlePageDeptInput");
            AutomationProperties.SetAutomationId(programBox, "DocsTitlePageProgramInput");
            AutomationProperties.SetAutomationId(yearBox, "DocsTitlePageYearInput");
            AutomationProperties.SetAutomationId(instBox, "DocsTitlePageInstitutionInput");
            AutomationProperties.SetAutomationId(courseBox, "DocsTitlePageCourseInput");
            AutomationProperties.SetAutomationId(lectBox, "DocsTitlePageLecturerInput");
            AutomationProperties.SetAutomationId(dateBox, "DocsTitlePageDateInput");

            var panel = new StackPanel { Spacing = 8 };
            panel.Children.Add(presetBox);
            panel.Children.Add(titleBox);
            panel.Children.Add(authorBox);
            panel.Children.Add(idBox);
            panel.Children.Add(deptBox);
            panel.Children.Add(programBox);
            panel.Children.Add(yearBox);
            panel.Children.Add(instBox);
            panel.Children.Add(courseBox);
            panel.Children.Add(lectBox);
            panel.Children.Add(dateBox);

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Academic Title Page & Cover Sheet Builder",
                Content = new ScrollViewer { MaxHeight = 500, Content = panel },
                PrimaryButtonText = "Insert Title Page",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "DocsTitlePageDialog");

            if (await ShowDocsDialogWithRetryAsync(dialog) != ContentDialogResult.Primary) return;

            var chosenTag = (presetBox.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "Apa7th";
            var preset = Enum.TryParse<DocScholarlyPreset>(chosenTag, out var p) ? p : DocScholarlyPreset.Apa7th;
            var block = CitationFormatterService.BuildAcademicTitlePageMarkdown(preset, new AcademicTitleMetadata(
                Title: titleBox.Text ?? "",
                StudentName: authorBox.Text ?? "",
                StudentId: idBox.Text ?? "",
                Department: deptBox.Text ?? "",
                FacultyOrProgram: programBox.Text ?? "",
                ProgramYear: yearBox.Text ?? "",
                Institution: instBox.Text ?? "",
                Course: courseBox.Text ?? "",
                Lecturer: lectBox.Text ?? "",
                DateText: dateBox.Text ?? ""));

            var targetLayout = DocPageLayout.ForPreset(preset);
            if (preset == DocScholarlyPreset.Mla9)
            {
                var surname = CitationFormatterService.ExtractPrimaryLastName(authorBox.Text ?? "");
                if (!string.IsNullOrWhiteSpace(surname))
                    targetLayout = targetLayout with { HeaderText = surname };
            }
            ApplyDocsPageLayout(targetLayout);
            var cur = NormalizeCr(DocsEditorBox.Text).TrimStart();
            var next = string.IsNullOrWhiteSpace(cur) ? block : $"{block}\n\n{cur}";
            ApplyUpdatedDocsMarkup(next, 0, $"Inserted {preset} title page");
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private async Task ShowDocsCitationsDialogAsync()
    {
        if (_modalDialogOpen || _closing || Root.XamlRoot is not { } root) return;
        _modalDialogOpen = true;
        try
        {
            ReloadDocsCitationsFromMarkup(NormalizeCr(DocsEditorBox.Text));
            var entries = _docsCitations.Entries.ToList();
            var activeStyle = _docsCitations.Style;

            var styleCombo = new ComboBox { Header = "Citation Style", HorizontalAlignment = HorizontalAlignment.Stretch };
            styleCombo.Items.Add(new ComboBoxItem { Content = "APA 7th Edition", Tag = "Apa7th" });
            styleCombo.Items.Add(new ComboBoxItem { Content = "MLA 9th Edition", Tag = "Mla9" });
            styleCombo.Items.Add(new ComboBoxItem { Content = "Chicago Notes & Bibliography", Tag = "Chicago" });
            styleCombo.Items.Add(new ComboBoxItem { Content = "IEEE Numbered [1]", Tag = "Ieee" });
            styleCombo.SelectedIndex = (int)activeStyle;
            AutomationProperties.SetAutomationId(styleCombo, "DocsCitationsStyleCombo");

            var keyBox = new TextBox { Header = "Cite Key", PlaceholderText = "e.g. smith2025", Text = $"ref{entries.Count + 1}" };
            var authorBox = new TextBox { Header = "Author(s)", PlaceholderText = "Alex R. Smith and Jane A. Doe" };
            var yearBox = new TextBox { Header = "Year", PlaceholderText = "2025", Width = 90 };
            var titleBox = new TextBox { Header = "Title", PlaceholderText = "Article or book title" };
            var venueBox = new TextBox { Header = "Journal / Publisher", PlaceholderText = "Journal of Systems" };
            var doiBox = new TextBox { Header = "DOI or URL (optional)", PlaceholderText = "10.1037/0000165-000" };
            AutomationProperties.SetAutomationId(authorBox, "DocsCitationAuthorInput");
            AutomationProperties.SetAutomationId(titleBox, "DocsCitationTitleInput");

            var bibBox = new TextBox
            {
                Header = "Import BibTeX (@article{...})",
                PlaceholderText = "@article{key, author={...}, title={...}, journal={...}, year={2025}}",
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                MinHeight = 68,
            };
            AutomationProperties.SetAutomationId(bibBox, "DocsBibtexImportInput");

            var listPanel = new StackPanel { Spacing = 6 };
            ContentDialog? dialog = null;

            void RebuildList()
            {
                listPanel.Children.Clear();
                if (entries.Count == 0)
                {
                    listPanel.Children.Add(new TextBlock { Text = "No saved references yet. Add manually or import BibTeX above.", Opacity = 0.72, TextWrapping = TextWrapping.Wrap });
                    return;
                }
                for (var i = 0; i < entries.Count; i++)
                {
                    var idx = i;
                    var entry = entries[idx];
                    var row = new Border
                    {
                        Background = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawCardBrush"],
                        BorderBrush = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["MakawBorderBrush"],
                        BorderThickness = new Thickness(1),
                        CornerRadius = new CornerRadius(6),
                        Padding = new Thickness(10, 8, 10, 8),
                    };
                    var stack = new StackPanel { Spacing = 4 };
                    var formatted = CitationFormatterService.FormatBibliographyEntry(entry, activeStyle, idx + 1);
                    stack.Children.Add(new TextBlock { Text = $"@{entry.Key} — {formatted}", TextWrapping = TextWrapping.Wrap, FontSize = 12 });

                    var btnRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
                    var citeBtn = new Button { Content = "Insert Cite", Padding = new Thickness(8, 3, 8, 3) };
                    citeBtn.Click += (_, _) =>
                    {
                        var inline = CitationFormatterService.FormatInlineCitation(entry, activeStyle, idx + 1);
                        _docsCitations = new CitationDocumentState(activeStyle, entries.ToArray());
                        SyncCitationsCommentOnly();
                        InsertIntoDocsEditor(inline);
                        SetStatus($"Inserted citation {inline}");
                        dialog?.Hide();
                    };
                    btnRow.Children.Add(citeBtn);
                    if (activeStyle == CitationStyle.Chicago)
                    {
                        var fnBtn = new Button { Content = "Insert Footnote", Padding = new Thickness(8, 3, 8, 3) };
                        fnBtn.Click += (_, _) =>
                        {
                            var curTxt = NormalizeCr(DocsEditorBox.Text);
                            var nextFnId = Regex.Matches(curTxt, @"\[\^(\d+)\]")
                                .Select(m => int.TryParse(m.Groups[1].Value, out var n) ? n : 0)
                                .DefaultIfEmpty(0).Max() + 1;
                            var noteBody = CitationFormatterService.FormatChicagoFootnote(entry);
                            _docsCitations = new CitationDocumentState(activeStyle, entries.ToArray());
                            var (_, bodyNoBib) = CitationFormatterService.ExtractBibAndBody(curTxt);
                            var pos = Math.Clamp(DocsEditorBox.SelectionStart, 0, bodyNoBib.Length);
                            var token = $"[^{nextFnId}]";
                            var withRef = string.Concat(bodyNoBib.AsSpan(0, pos), token, bodyNoBib.AsSpan(pos));
                            var updatedFn = CitationFormatterService.InjectBibComment(_docsCitations, $"{withRef.TrimEnd()}\n\n{token}: {noteBody}");
                            ApplyUpdatedDocsMarkup(updatedFn, pos + token.Length, $"Inserted Chicago footnote {token}");
                            dialog?.Hide();
                        };
                        btnRow.Children.Add(fnBtn);
                    }
                    var delBtn = new Button { Content = "Remove", Padding = new Thickness(8, 3, 8, 3) };
                    delBtn.Click += (_, _) => { entries.RemoveAt(idx); RebuildList(); };
                    btnRow.Children.Add(delBtn);
                    stack.Children.Add(btnRow);
                    row.Child = stack;
                    listPanel.Children.Add(row);
                }
            }

            styleCombo.SelectionChanged += (_, _) =>
            {
                if (styleCombo.SelectedItem is ComboBoxItem ci && Enum.TryParse<CitationStyle>(ci.Tag?.ToString(), out var st))
                {
                    activeStyle = st;
                    RebuildList();
                }
            };

            var addManualBtn = new Button { Content = "+ Add Source" };
            AutomationProperties.SetAutomationId(addManualBtn, "DocsCitationAddButton");
            addManualBtn.Click += (_, _) =>
            {
                if (string.IsNullOrWhiteSpace(titleBox.Text) && string.IsNullOrWhiteSpace(authorBox.Text)) return;
                entries.Add(new BibEntry(
                    Key: string.IsNullOrWhiteSpace(keyBox.Text) ? $"ref{entries.Count + 1}" : keyBox.Text.Trim(),
                    EntryType: "article",
                    Author: authorBox.Text?.Trim() ?? "",
                    Title: titleBox.Text?.Trim() ?? "",
                    Year: yearBox.Text?.Trim() ?? "2025",
                    JournalOrPublisher: venueBox.Text?.Trim() ?? "",
                    DoiOrUrl: doiBox.Text?.Trim() ?? ""));
                keyBox.Text = $"ref{entries.Count + 1}";
                authorBox.Text = "";
                titleBox.Text = "";
                venueBox.Text = "";
                doiBox.Text = "";
                RebuildList();
            };

            var importBibBtn = new Button { Content = "Import BibTeX" };
            AutomationProperties.SetAutomationId(importBibBtn, "DocsCitationImportBibButton");
            importBibBtn.Click += (_, _) =>
            {
                var parsed = CitationFormatterService.ParseBibTeX(bibBox.Text ?? "");
                if (parsed.Count == 0) return;
                entries.AddRange(parsed);
                bibBox.Text = "";
                RebuildList();
            };

            RebuildList();

            var topGrid = new StackPanel { Spacing = 8, MinWidth = 500 };
            topGrid.Children.Add(styleCombo);

            var r1 = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            r1.Children.Add(keyBox);
            r1.Children.Add(yearBox);
            topGrid.Children.Add(r1);
            topGrid.Children.Add(authorBox);
            topGrid.Children.Add(titleBox);
            topGrid.Children.Add(venueBox);
            topGrid.Children.Add(doiBox);
            topGrid.Children.Add(addManualBtn);

            topGrid.Children.Add(bibBox);
            topGrid.Children.Add(importBibBtn);
            topGrid.Children.Add(new TextBlock { Text = "Document Bibliography", FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 6, 0, 0) });
            topGrid.Children.Add(listPanel);

            dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = Root.ActualTheme,
                Title = "Citations & Bibliography Manager",
                Content = new ScrollViewer { MaxHeight = 480, Content = topGrid },
                PrimaryButtonText = "Save & Insert Bibliography",
                SecondaryButtonText = "Save Library",
                CloseButtonText = "Close",
                DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "DocsCitationsDialog");

            var res = await dialog.ShowAsync();
            _docsCitations = new CitationDocumentState(activeStyle, entries.ToArray());
            if (res == ContentDialogResult.Primary)
            {
                var sortedEntries = activeStyle == CitationStyle.Ieee
                    ? entries.ToList()
                    : entries.OrderBy(e => CitationFormatterService.ExtractPrimaryLastName(e.Author), StringComparer.OrdinalIgnoreCase).ToList();
                var heading = activeStyle switch
                {
                    CitationStyle.Mla9 => "## Works Cited",
                    CitationStyle.Chicago => "## Bibliography",
                    _ => "## References",
                };
                var sb = new StringBuilder();
                if (activeStyle != CitationStyle.Ieee) sb.AppendLine("<!-- pagebreak -->").AppendLine();
                sb.AppendLine(heading).AppendLine();
                for (var i = 0; i < sortedEntries.Count; i++)
                {
                    sb.AppendLine(CitationFormatterService.FormatBibliographyEntry(sortedEntries[i], activeStyle, i + 1)).AppendLine();
                }
                var (_, cleanBody) = CitationFormatterService.ExtractBibAndBody(NormalizeCr(DocsEditorBox.Text));
                var updated = $"{cleanBody.TrimEnd()}\n\n{sb.ToString().TrimEnd()}";
                updated = CitationFormatterService.InjectBibComment(_docsCitations, updated);
                ApplyUpdatedDocsMarkup(updated, updated.Length, $"Inserted {sortedEntries.Count} reference(s)");
            }
            else if (res == ContentDialogResult.Secondary)
            {
                SyncCitationsCommentOnly();
                SetStatus($"Saved {_docsCitations.Entries.Count} reference(s)");
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private void SyncCitationsCommentOnly()
    {
        var cur = NormalizeCr(DocsEditorBox.Text);
        var next = CitationFormatterService.InjectBibComment(_docsCitations, cur);
        ApplyUpdatedDocsMarkup(next, DocsEditorBox.SelectionStart, null);
    }

    private void ApplyUpdatedDocsMarkup(string nextMarkup, int selectionPos, string? toast)
    {
        var cur = DocsEditorBox.Text ?? "";
        if (cur != _docsUndoSnapshot)
        {
            _docsUndo.Push(_docsUndoSnapshot);
            _docsUndoSnapshot = cur;
        }
        _docsStudioAssigning = true;
        DocsEditorBox.Text = nextMarkup;
        _docsStudioAssigning = false;
        DocsEditorBox.SelectionStart = Math.Clamp(selectionPos, 0, DocsEditorBox.Text.Length);
        DocsEditorBox.SelectionLength = 0;
        RenderDocsStudioPreview();
        SyncDocToDocsProWebView(force: true);
        UpdateDocsStudioStats();
        RefreshCommands();
        if (!string.IsNullOrEmpty(toast))
        {
            ShowMakawToast(toast);
            SetStatus(toast);
        }
    }
}
