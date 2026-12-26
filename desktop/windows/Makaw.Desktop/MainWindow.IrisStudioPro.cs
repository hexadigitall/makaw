using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Windows.Graphics.Imaging;

namespace Makaw.Desktop;

/// <summary>
/// Iris Studio Pro extensions: Custom reusable editing presets, multi-shot HDR frame merge,
/// dual-channel Batch Production Export (16-bit/uncompressed Print TIFF + 2048px 85% JPEG Web Pack),
/// and seamless handoff of the active image &amp; edit state to Makaw AI Studio.
/// </summary>
public sealed partial class MainWindow
{
    private sealed record IrisSavedPreset(string Name, PhotoEditState State);

    private Control[] RegisterIrisStudioProCommands()
    {
        if (!_unified) return [];

        Add("PhotoBatchMerge", () => _ = ShowIrisBatchMergeDialogAsync(),
            () => IsPhotoStageOpen && !_modalDialogOpen);
        Add("PhotoAskAi", () => _ = AskAiAboutActivePhotoAsync(),
            () => IsPhotoStageOpen && !_modalDialogOpen);

        return [PhotoBatchMergeBtn, PhotoAskAiBtn];
    }

    private string IrisPresetStorePath => Path.Combine(
        string.IsNullOrEmpty(_profilePath) ? Path.GetTempPath() : _profilePath,
        "iris-presets.json");

    private List<IrisSavedPreset> LoadIrisPresets()
    {
        try
        {
            if (File.Exists(IrisPresetStorePath))
            {
                var json = File.ReadAllText(IrisPresetStorePath, Encoding.UTF8);
                return JsonSerializer.Deserialize<List<IrisSavedPreset>>(json) ?? [];
            }
        }
        catch { }
        return [];
    }

    private void SaveIrisPresets(List<IrisSavedPreset> presets)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(IrisPresetStorePath)!);
            File.WriteAllText(IrisPresetStorePath, JsonSerializer.Serialize(presets), new UTF8Encoding(false));
        }
        catch { }
    }

    private async Task ShowIrisBatchMergeDialogAsync()
    {
        if (Root.XamlRoot is not { } root || _activePhoto is not { } photo || _photoCollection is not { } col || _modalDialogOpen)
            return;

        _photoRenderTimer?.Stop();
        CommitPendingSliderBaseline();

        var presets = LoadIrisPresets();
        var presetNameBox = new TextBox
        {
            Header = "Save current adjustments as preset",
            Text = "Studio Editorial",
            Width = 260,
        };
        AutomationProperties.SetAutomationId(presetNameBox, "IrisPresetNameBox");

        var savePresetBtn = new Button { Content = "Save Preset", VerticalAlignment = VerticalAlignment.Bottom };
        AutomationProperties.SetAutomationId(savePresetBtn, "IrisSavePresetBtn");

        var presetCombo = new ComboBox
        {
            Header = "Saved presets",
            Width = 260,
            PlaceholderText = "Select saved preset…",
        };
        AutomationProperties.SetAutomationId(presetCombo, "IrisPresetCombo");

        var applyPresetBtn = new Button { Content = "Apply Preset", VerticalAlignment = VerticalAlignment.Bottom };
        AutomationProperties.SetAutomationId(applyPresetBtn, "IrisApplyPresetBtn");

        void RefreshPresetCombo()
        {
            presetCombo.ItemsSource = presets.Select(p => p.Name).ToArray();
            if (presets.Count > 0 && presetCombo.SelectedIndex < 0)
                presetCombo.SelectedIndex = 0;
        }
        RefreshPresetCombo();

        var outBox = new TextBox
        {
            Header = "Batch deliverable folder (Print TIFF + Web Pack JPEG)",
            Text = Path.Combine(col.Root, "Batch-Export"),
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(outBox, "IrisBatchOutBox");

        var hdrBtn = new Button
        {
            Content = "Merge 3 Frames (HDR)",
            Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawSecondaryButtonStyle"],
        };
        AutomationProperties.SetAutomationId(hdrBtn, "IrisHdrMergeBtn");

        var batchBtn = new Button
        {
            Content = "Run Dual-Channel Batch",
            Style = (Style)Microsoft.UI.Xaml.Application.Current.Resources["MakawPrimaryButtonStyle"],
        };
        AutomationProperties.SetAutomationId(batchBtn, "IrisBatchExportBtn");

        var statusText = new TextBlock
        {
            Text = $"Folder: {col.Photos.Count} image(s) · Active watermark: \"{_photoEditState.WatermarkText}\"",
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(statusText, "IrisBatchStatusText");

        savePresetBtn.Click += (_, _) =>
        {
            var name = (presetNameBox.Text ?? "").Trim();
            if (name.Length == 0) { statusText.Text = "Enter a preset name."; return; }
            presets.RemoveAll(p => string.Equals(p.Name, name, StringComparison.OrdinalIgnoreCase));
            presets.Insert(0, new IrisSavedPreset(name, _photoEditState));
            SaveIrisPresets(presets);
            RefreshPresetCombo();
            presetCombo.SelectedIndex = 0;
            statusText.Text = $"Saved preset '{name}' ({presets.Count} total).";
        };

        applyPresetBtn.Click += (_, _) =>
        {
            var idx = presetCombo.SelectedIndex;
            if (idx < 0 || idx >= presets.Count) { statusText.Text = "Select a saved preset first."; return; }
            var chosen = presets[idx];
            ApplyPhotoEditMutation(_ => chosen.State);
            statusText.Text = $"Applied preset '{chosen.Name}'.";
        };

        hdrBtn.Click += async (_, _) =>
        {
            var candidates = col.Photos
                .Where(p => !Path.GetFileName(p.Path).StartsWith("HDR-Merged-", StringComparison.OrdinalIgnoreCase))
                .Take(3)
                .ToList();
            if (candidates.Count < 2)
            {
                statusText.Text = "Need at least 2 images in the open folder to perform HDR merge.";
                return;
            }
            hdrBtn.IsEnabled = false;
            batchBtn.IsEnabled = false;
            statusText.Text = $"Merging {candidates.Count} exposures via Mertens HDR fusion…";
            try
            {
                var buffers = new List<PhotoPixelBuffer>(candidates.Count);
                foreach (var c in candidates)
                    buffers.Add(await DecodePhotoPixelsAsync(col.Root, c.Path, maxDimension: 2048));
                var merged = await Task.Run(() => PhotoEditorEngine.MergeHdrFrames(buffers));
                var outName = $"HDR-Merged-{DateTime.Now:yyyyMMdd-HHmmss}.png";
                var outPath = Path.Combine(col.Root, outName);
                await EncodePhotoBufferToFileAsync(merged, outPath, BitmapEncoder.PngEncoderId, null);
                statusText.Text = $"HDR merged: {outName} ({merged.Width}×{merged.Height})";
                ShowMakawToast($"Created {outName}");
                _ = LoadPhotosAsync(col.Root, outPath, _lifetime.Token);
            }
            catch (Exception ex)
            {
                statusText.Text = $"HDR merge failed: {ex.Message}";
            }
            finally
            {
                hdrBtn.IsEnabled = true;
                batchBtn.IsEnabled = true;
            }
        };

        batchBtn.Click += async (_, _) =>
        {
            var baseOut = (outBox.Text ?? "").Trim().Trim('"');
            if (string.IsNullOrEmpty(baseOut)) { statusText.Text = "Specify a batch deliverable folder."; return; }
            var items = col.Photos
                .Where(p => !Path.GetFileName(p.Path).StartsWith("HDR-Merged-", StringComparison.OrdinalIgnoreCase))
                .ToList();
            if (items.Count == 0) { statusText.Text = "No source photos in folder."; return; }

            hdrBtn.IsEnabled = false;
            batchBtn.IsEnabled = false;
            statusText.Text = $"Exporting {items.Count} image(s) to Print-Master-TIFF & Web-Portfolio-Pack…";
            try
            {
                var printDir = Path.Combine(baseOut, "Print-Master-TIFF");
                var webDir = Path.Combine(baseOut, "Web-Portfolio-Pack");
                Directory.CreateDirectory(printDir);
                Directory.CreateDirectory(webDir);

                var effectiveState = _photoAngle != 0 && _photoEditState.RotationDegrees == 0
                    ? _photoEditState with { RotationDegrees = (int)_photoAngle }
                    : _photoEditState;

                var exported = 0;
                foreach (var item in items)
                {
                    var fullSrc = await DecodePhotoPixelsAsync(col.Root, item.Path, maxDimension: 4096);
                    var (edited, webResized) = await Task.Run(() =>
                    {
                        var e = PhotoEditorEngine.ApplyEdits(fullSrc, effectiveState);
                        var w = PhotoEditorEngine.ResizeToMaxEdge(e, 2048);
                        return (e, w);
                    });
                    var stem = Path.GetFileNameWithoutExtension(item.Path);
                    await EncodePhotoBufferToFileAsync(edited, Path.Combine(printDir, $"{stem}.tif"), BitmapEncoder.TiffEncoderId, null);
                    await EncodePhotoBufferToFileAsync(webResized, Path.Combine(webDir, $"{stem}.jpg"), BitmapEncoder.JpegEncoderId, 0.85f);
                    exported++;
                }

                statusText.Text = $"Batch exported {exported} Print TIFF + {exported} Web JPEG (85%, <=2048px) files.";
                ShowMakawToast($"Batch exported {exported * 2} files");
            }
            catch (Exception ex)
            {
                statusText.Text = $"Batch export failed: {ex.Message}";
            }
            finally
            {
                hdrBtn.IsEnabled = true;
                batchBtn.IsEnabled = true;
            }
        };

        var rowSave = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        rowSave.Children.Add(presetNameBox);
        rowSave.Children.Add(savePresetBtn);

        var rowApply = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        rowApply.Children.Add(presetCombo);
        rowApply.Children.Add(applyPresetBtn);

        var rowActions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        rowActions.Children.Add(hdrBtn);
        rowActions.Children.Add(batchBtn);

        var panel = new StackPanel { Spacing = 10, MinWidth = 460 };
        panel.Children.Add(rowSave);
        panel.Children.Add(rowApply);
        panel.Children.Add(outBox);
        panel.Children.Add(rowActions);
        panel.Children.Add(statusText);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Iris Studio Pro — Presets, Multi-Shot HDR & Batch Export",
            Content = panel,
            CloseButtonText = "Close",
            DefaultButton = ContentDialogButton.Close,
        };
        AutomationProperties.SetAutomationId(dlg, "IrisBatchMergeDialog");

        _modalDialogOpen = true;
        try
        {
            await dlg.ShowAsync();
        }
        catch (COMException) { }
        finally
        {
            _modalDialogOpen = false;
            RefreshCommands();
        }
    }

    private async Task AskAiAboutActivePhotoAsync()
    {
        if (_activePhoto is not { } photo || _closing) return;
        try
        {
            var att = await AiContextIngestionService.LoadFileAsync(photo.Path, _lifetime.Token);
            var sb = new StringBuilder(att.ExtractedContext);
            sb.AppendLine();
            sb.AppendLine("[Active Iris Studio Edit State]");
            sb.AppendLine($"Filter={_photoEditState.Filter}, Crop={_photoEditState.Crop}, Rotation={_photoEditState.RotationDegrees}, AutoEnhance={_photoEditState.AutoEnhance}");
            sb.AppendLine($"Exposure={_photoEditState.Exposure:0}, Highlights={_photoEditState.Highlights:0}, Shadows={_photoEditState.Shadows:0}, Contrast={_photoEditState.Contrast:0}, Vibrance={_photoEditState.Vibrance:0}, Warmth={_photoEditState.Warmth:0}");
            sb.AppendLine($"Sharpen={_photoEditState.Sharpen:0}, Vignette={_photoEditState.Vignette:0}, Background={_photoEditState.BackgroundMode}, Watermark='{_photoEditState.WatermarkText}'");

            var enriched = att with { ExtractedContext = sb.ToString() };
            if (AiToolPanel.Visibility != Visibility.Visible) ToggleAiToolPanel();
            AddPendingAttachment(enriched);
            AiToolInput.Text = "Review this Iris photo and its current non-destructive edit adjustments, then provide technical color, histogram, and retouching critique:";
            AiToolInput.Select(AiToolInput.Text.Length, 0);
            AiToolContextLabel.Text = $"Attached Iris photo ({Path.GetFileName(photo.Path)}) — press Send.";
            AiToolInput.Focus(FocusState.Programmatic);
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            ShowMakawToast($"Could not attach photo for AI review: {ex.Message}");
        }
    }
}
