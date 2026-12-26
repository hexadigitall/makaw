using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Graphics.Imaging;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private AudioEqualizerProfile _audioEqProfile = new();
    private bool _audioEqLoaded;

    private bool _photoEditOpen;
    private bool _photoCompareOriginal;
    private bool _updatingPhotoEditUi;
    private PhotoPixelBuffer? _photoSourcePixels;
    private PhotoEditState _photoEditState = new();
    private readonly PhotoEditHistory _photoEditHistory = new();
    private int _photoRenderGeneration;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _photoRenderTimer;
    private PhotoEditState? _photoSliderBaseline;

    private void DisposeIrisAndEqResources()
    {
        _photoRenderTimer?.Stop();
        _photoSliderBaseline = null;
        _photoSourcePixels = null;
    }

    private Control[] RegisterIrisAndEqCommands()
    {
        if (!_unified) return [];

        Add("MusicEqualizer", () => _ = ShowAudioEqualizerDialogAsync(),
            () => _unified && !_closing && !_modalDialogOpen);
        Add("PhotoOpenFolderDialog", () => _ = ShowIrisFolderDialogAsync(),
            () => _unified && CanWork && !_modalDialogOpen);
        Add("PhotoEditToggle", TogglePhotoEditPanel,
            () => IsPhotoStageOpen);
        Add("PhotoFlipH", () => ApplyPhotoEditMutation(s => s with { FlipHorizontal = !s.FlipHorizontal }),
            () => IsPhotoStageOpen);
        Add("PhotoFlipV", () => ApplyPhotoEditMutation(s => s with { FlipVertical = !s.FlipVertical }),
            () => IsPhotoStageOpen);
        Add("PhotoAddHighlight", () => AddPhotoAnnotation(PhotoAnnotationKind.HighlightRect),
            () => IsPhotoStageOpen);
        Add("PhotoAddOutline", () => AddPhotoAnnotation(PhotoAnnotationKind.OutlineBox),
            () => IsPhotoStageOpen);
        Add("PhotoAddBlur", () => AddPhotoAnnotation(PhotoAnnotationKind.BlurRegion),
            () => IsPhotoStageOpen);
        Add("PhotoClearAnnotations", () => ApplyPhotoEditMutation(s => s with { Annotations = null }),
            () => IsPhotoStageOpen && _photoEditState.Annotations is { Length: > 0 });
        Add("PhotoAutoEnhance", () => ApplyPhotoEditMutation(s => s with { AutoEnhance = !s.AutoEnhance }),
            () => IsPhotoStageOpen);
        Add("PhotoRemoveBgCutout", () =>
        {
            if (!_photoEditOpen) TogglePhotoEditPanel();
            ApplyPhotoEditMutation(s => s with
            {
                BackgroundMode = s.BackgroundMode == PhotoBackgroundMode.TransparentCutout
                    ? PhotoBackgroundMode.Off
                    : PhotoBackgroundMode.TransparentCutout,
            });
        }, () => IsPhotoStageOpen);
        Add("PhotoOcrExtract", () => _ = ShowWindowsOcrDialogAsync(allPdfPages: false),
            () => IsPhotoStageOpen && !_modalDialogOpen);
        Add("PhotoEditUndo", UndoPhotoEdit,
            () => IsPhotoStageOpen && _photoEditHistory.CanUndo);
        Add("PhotoEditRedo", RedoPhotoEdit,
            () => IsPhotoStageOpen && _photoEditHistory.CanRedo);
        Add("PhotoEditReset", ResetAllPhotoEdits,
            () => IsPhotoStageOpen && !_photoEditState.IsIdentity);
        Add("PhotoCompare", TogglePhotoCompare,
            () => IsPhotoStageOpen);
        Add("PhotoExportCopy", () => _ = ShowPhotoExportDialogAsync(),
            () => IsPhotoStageOpen && !_modalDialogOpen);

        EnsureAudioEqLoaded();

        return
        [
            MusicEqButton,
            PhotoBrowsePathButton,
            PhotoEditToggleButton,
            PhotoOcrButton,
            PhotoAutoEnhanceToggle,
            PhotoStudioOcrBtn,
            PhotoExportCopyButton,
            PhotoEditRotateBtn,
            PhotoFlipHBtn,
            PhotoFlipVBtn,
            PhotoAddHighlightBtn,
            PhotoAddOutlineBtn,
            PhotoAddBlurBtn,
            PhotoClearAnnotationsBtn,
            PhotoEditUndoBtn,
            PhotoEditRedoBtn,
            PhotoCompareToggle,
            PhotoEditResetBtn,
            PhotoExportSaveBtn,
        ];
    }

    // ---------- 1. Iris Folder Path Picker ----------

    private async Task ShowIrisFolderDialogAsync()
    {
        if (Root.XamlRoot is not { } root || _modalDialogOpen) return;

        var pathBox = new TextBox
        {
            Header = "Photos folder path to open in Iris",
            PlaceholderText = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures),
            Text = _photoCollection?.Root ?? "",
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(pathBox, "IrisFolderPathBox");

        var browseBtn = new Button { Content = "Browse Windows Folder…" };
        AutomationProperties.SetAutomationId(browseBtn, "IrisFolderWindowsPickerButton");
        var status = new TextBlock
        {
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(status, "IrisFolderStatus");

        browseBtn.Click += async (_, _) =>
        {
            try
            {
                var picked = await DocumentPicker.PickFolderAsync(AppWindow.Id, _lifetime.Token);
                if (!string.IsNullOrEmpty(picked))
                {
                    pathBox.Text = picked;
                    status.Text = "";
                }
            }
            catch (Exception ex)
            {
                status.Text = $"Folder picker unavailable: {ex.Message}";
            }
        };

        var panel = new StackPanel { Spacing = 10, MinWidth = 440 };
        panel.Children.Add(pathBox);
        panel.Children.Add(browseBtn);
        panel.Children.Add(status);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Open Folder in Iris",
            Content = panel,
            PrimaryButtonText = "Open Folder",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "IrisFolderDialog");

        string? chosenFolder = null;
        dlg.PrimaryButtonClick += (_, args) =>
        {
            var candidate = pathBox.Text.Trim().Trim('"');
            if (string.IsNullOrEmpty(candidate) || !Directory.Exists(candidate))
            {
                status.Text = "Enter an existing local folder path or click Browse Windows Folder…";
                args.Cancel = true;
                return;
            }
            chosenFolder = Path.GetFullPath(candidate);
        };

        _modalDialogOpen = true;
        try
        {
            if (await dlg.ShowAsync() != ContentDialogResult.Primary || string.IsNullOrEmpty(chosenFolder)) return;
        }
        finally { _modalDialogOpen = false; }

        _autoLoadedPhotos = true;
        if (_panel != ShellPanel.Gallery) ShowGallery();
        if (IsPhotoStageOpen) ClosePhotoLightbox();
        await LoadPhotosAsync(chosenFolder, null, _lifetime.Token);
        ShowMakawToast($"Iris opened: {Path.GetFileName(chosenFolder)}");
    }

    // ---------- 2. Iris Non-Destructive Photo Studio ----------

    private void ResetPhotoStudioForNewPhoto(bool closePanel)
    {
        ++_photoRenderGeneration;
        _photoRenderTimer?.Stop();
        _photoSliderBaseline = null;
        _photoSourcePixels = null;
        _photoEditState = new PhotoEditState();
        _photoEditHistory.Clear();
        _photoCompareOriginal = false;
        if (closePanel)
        {
            _photoEditOpen = false;
            PhotoEditPanel.Visibility = Visibility.Collapsed;
            PhotoEditCol.Width = new GridLength(0);
        }
        SyncPhotoEditControls();
        RefreshCommands();
    }

    private void CommitPendingSliderBaseline()
    {
        if (_photoSliderBaseline is not { } baseline) return;
        _photoSliderBaseline = null;
        if (!Equals(baseline, _photoEditState))
        {
            _photoEditHistory.Push(baseline);
        }
    }

    private void TogglePhotoEditPanel()
    {
        if (!IsPhotoStageOpen) return;
        _photoEditOpen = !_photoEditOpen;
        PhotoEditPanel.Visibility = _photoEditOpen ? Visibility.Visible : Visibility.Collapsed;
        PhotoEditCol.Width = _photoEditOpen ? new GridLength(296) : new GridLength(0);
        PhotoEditToggleButton.IsChecked = _photoEditOpen;
        if (_photoEditOpen && _photoAngle != 0)
        {
            var folded = ((_photoEditState.RotationDegrees + (int)_photoAngle) % 360 + 360) % 360;
            _photoEditState = _photoEditState with { RotationDegrees = folded };
            _photoAngle = 0;
            PhotoRotateTransform.Angle = 0;
            _ = RenderPhotoPreviewAsync();
        }
        else if (_photoEditOpen && !_photoEditState.IsIdentity)
        {
            PhotoRotateTransform.Angle = 0;
            _ = RenderPhotoPreviewAsync();
        }
        else if (!_photoEditOpen && _photoEditState.IsIdentity)
        {
            PhotoRotateTransform.Angle = _photoAngle;
        }
        SyncPhotoEditControls();
        RefreshCommands();
    }

    private void SyncPhotoEditControls()
    {
        _updatingPhotoEditUi = true;
        try
        {
            PhotoEditToggleButton.IsChecked = _photoEditOpen;
            PhotoAutoEnhanceToggle.IsChecked = _photoEditState.AutoEnhance;
            PhotoCompareToggle.IsChecked = _photoCompareOriginal;
            PhotoFilterCombo.SelectedIndex = (int)_photoEditState.Filter;
            PhotoBgModeCombo.SelectedIndex = (int)_photoEditState.BackgroundMode;
            PhotoBgToleranceSlider.Value = _photoEditState.BackgroundTolerance;
            PhotoCropCombo.SelectedIndex = (int)_photoEditState.Crop;
            PhotoExposureSlider.Value = _photoEditState.Exposure;
            PhotoHighlightsSlider.Value = _photoEditState.Highlights;
            PhotoShadowsSlider.Value = _photoEditState.Shadows;
            PhotoBrightnessSlider.Value = _photoEditState.Brightness;
            PhotoContrastSlider.Value = _photoEditState.Contrast;
            PhotoSaturationSlider.Value = _photoEditState.Saturation;
            PhotoVibranceSlider.Value = _photoEditState.Vibrance;
            PhotoWarmthSlider.Value = _photoEditState.Warmth;
            PhotoTintSlider.Value = _photoEditState.Tint;
            PhotoSkinSmoothSlider.Value = _photoEditState.SkinSmooth;
            PhotoSharpenSlider.Value = _photoEditState.Sharpen;
            PhotoVignetteSlider.Value = _photoEditState.Vignette;
            PhotoGrainSlider.Value = _photoEditState.Grain;
            PhotoStraightenSlider.Value = _photoEditState.StraightenDegrees;
            if ((PhotoWatermarkInput.Text ?? "") != (_photoEditState.WatermarkText ?? ""))
            {
                PhotoWatermarkInput.Text = _photoEditState.WatermarkText ?? "";
            }

            if (_photoCompareOriginal)
            {
                PhotoEditStatus.Text = "Comparing: Original untouched photo";
            }
            else if (_photoEditState.IsIdentity)
            {
                PhotoEditStatus.Text = "Original · Non-destructive";
            }
            else
            {
                var parts = new List<string>();
                if (_photoEditState.AutoEnhance) parts.Add("Auto");
                if (_photoEditState.BackgroundMode != PhotoBackgroundMode.Off)
                    parts.Add(_photoEditState.BackgroundMode == PhotoBackgroundMode.TransparentCutout ? "Cutout (PNG)" : _photoEditState.BackgroundMode.ToString());
                if (_photoEditState.Filter != PhotoFilterPreset.None) parts.Add(_photoEditState.Filter.ToString());
                if (_photoEditState.Crop != PhotoCropPreset.Original) parts.Add(_photoEditState.Crop.ToString());
                var rot = ((_photoEditState.RotationDegrees % 360) + 360) % 360;
                if (rot != 0) parts.Add($"{rot}°");
                if (Math.Abs(_photoEditState.StraightenDegrees) >= 0.05) parts.Add($"{_photoEditState.StraightenDegrees:0.#}° Tilt");
                if (_photoEditState.FlipHorizontal) parts.Add("Flip H");
                if (_photoEditState.FlipVertical) parts.Add("Flip V");
                if (_photoEditState.SkinSmooth > 0.5) parts.Add("Smooth");
                if (_photoEditState.Sharpen > 0.5) parts.Add("Sharp");
                if (_photoEditState.Annotations is { Length: > 0 } anns) parts.Add($"{anns.Length} mark(s)");
                PhotoEditStatus.Text = parts.Count > 0 ? $"Edited · {string.Join(" · ", parts)}" : "Edited tone adjustments";
            }
        }
        finally { _updatingPhotoEditUi = false; }
    }

    private void OnPhotoFilterChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_updatingPhotoEditUi || !_unified || !IsPhotoStageOpen) return;
        var idx = Math.Clamp(PhotoFilterCombo.SelectedIndex, 0, Enum.GetValues<PhotoFilterPreset>().Length - 1);
        var filter = (PhotoFilterPreset)idx;
        if (_photoEditState.Filter != filter) ApplyPhotoEditMutation(s => s with { Filter = filter });
    }

    private void OnPhotoBgModeChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_updatingPhotoEditUi || !_unified || !IsPhotoStageOpen) return;
        var idx = Math.Clamp(PhotoBgModeCombo.SelectedIndex, 0, Enum.GetValues<PhotoBackgroundMode>().Length - 1);
        var mode = (PhotoBackgroundMode)idx;
        if (_photoEditState.BackgroundMode != mode) ApplyPhotoEditMutation(s => s with { BackgroundMode = mode });
    }

    private void OnPhotoCropChanged(object sender, SelectionChangedEventArgs args)
    {
        if (_updatingPhotoEditUi || !_unified || !IsPhotoStageOpen) return;
        var idx = Math.Clamp(PhotoCropCombo.SelectedIndex, 0, Enum.GetValues<PhotoCropPreset>().Length - 1);
        var crop = (PhotoCropPreset)idx;
        if (_photoEditState.Crop != crop) ApplyPhotoEditMutation(s => s with { Crop = crop });
    }

    private void OnPhotoWatermarkChanged(object sender, TextChangedEventArgs args)
    {
        if (_updatingPhotoEditUi || !_unified || !IsPhotoStageOpen) return;
        var text = PhotoWatermarkInput.Text ?? "";
        if ((_photoEditState.WatermarkText ?? "") != text)
        {
            ApplyPhotoEditMutation(s => s with { WatermarkText = text }, recordHistory: false);
        }
    }

    private void OnPhotoEditSliderChanged(object sender, RangeBaseValueChangedEventArgs args)
    {
        if (_updatingPhotoEditUi || !_unified || !IsPhotoStageOpen) return;
        _photoSliderBaseline ??= _photoEditState;
        var next = _photoEditState with
        {
            Exposure = PhotoExposureSlider.Value,
            Highlights = PhotoHighlightsSlider.Value,
            Shadows = PhotoShadowsSlider.Value,
            Brightness = PhotoBrightnessSlider.Value,
            Contrast = PhotoContrastSlider.Value,
            Saturation = PhotoSaturationSlider.Value,
            Vibrance = PhotoVibranceSlider.Value,
            Warmth = PhotoWarmthSlider.Value,
            Tint = PhotoTintSlider.Value,
            SkinSmooth = PhotoSkinSmoothSlider.Value,
            Sharpen = PhotoSharpenSlider.Value,
            Vignette = PhotoVignetteSlider.Value,
            Grain = PhotoGrainSlider.Value,
            StraightenDegrees = PhotoStraightenSlider.Value,
            BackgroundTolerance = PhotoBgToleranceSlider.Value,
        };
        if (Equals(next, _photoEditState)) return;
        _photoEditState = next;
        _photoCompareOriginal = false;
        PhotoRotateTransform.Angle = 0;
        SyncPhotoEditControls();
        RefreshCommands();

        if (_photoRenderTimer is null)
        {
            _photoRenderTimer = DispatcherQueue.CreateTimer();
            _photoRenderTimer.Interval = TimeSpan.FromMilliseconds(55);
            _photoRenderTimer.IsRepeating = false;
            _photoRenderTimer.Tick += (_, _) =>
            {
                _photoRenderTimer.Stop();
                CommitPendingSliderBaseline();
                RefreshCommands();
                _ = RenderPhotoPreviewAsync();
            };
        }
        _photoRenderTimer.Start();
    }

    private void AddPhotoAnnotation(PhotoAnnotationKind kind)
    {
        var count = _photoEditState.Annotations?.Length ?? 0;
        var offset = (count % 4) * 0.05;
        var item = kind switch
        {
            PhotoAnnotationKind.HighlightRect => new PhotoAnnotation(PhotoAnnotationKind.HighlightRect, 0.20 + offset, 0.22 + offset, 0.50, 0.18, 250, 204, 21, 110),
            PhotoAnnotationKind.BlurRegion => new PhotoAnnotation(PhotoAnnotationKind.BlurRegion, 0.18 + offset, 0.28 + offset, 0.48, 0.22, 0, 0, 0, 255),
            _ => new PhotoAnnotation(PhotoAnnotationKind.OutlineBox, 0.14 + offset, 0.14 + offset, 0.64, 0.64, 56, 189, 248, 255),
        };
        ApplyPhotoEditMutation(s => s with { Annotations = [.. (s.Annotations ?? []), item] });
    }

    private void ApplyPhotoEditMutation(Func<PhotoEditState, PhotoEditState> mutator, bool recordHistory = true)
    {
        if (!IsPhotoStageOpen) return;
        _photoRenderTimer?.Stop();
        if (recordHistory) CommitPendingSliderBaseline();
        var next = mutator(_photoEditState);
        if (Equals(next, _photoEditState)) return;
        if (recordHistory) _photoEditHistory.Push(_photoEditState);
        _photoEditState = next;
        _photoCompareOriginal = false;
        PhotoRotateTransform.Angle = 0;
        SyncPhotoEditControls();
        RefreshCommands();
        _ = RenderPhotoPreviewAsync();
    }

    private void UndoPhotoEdit()
    {
        _photoRenderTimer?.Stop();
        CommitPendingSliderBaseline();
        if (_photoEditHistory.Undo(_photoEditState) is not { } prev) return;
        _photoEditState = prev;
        _photoCompareOriginal = false;
        SyncPhotoEditControls();
        RefreshCommands();
        _ = RenderPhotoPreviewAsync();
    }

    private void RedoPhotoEdit()
    {
        _photoRenderTimer?.Stop();
        CommitPendingSliderBaseline();
        if (_photoEditHistory.Redo(_photoEditState) is not { } next) return;
        _photoEditState = next;
        _photoCompareOriginal = false;
        SyncPhotoEditControls();
        RefreshCommands();
        _ = RenderPhotoPreviewAsync();
    }

    private void ResetAllPhotoEdits()
    {
        _photoRenderTimer?.Stop();
        CommitPendingSliderBaseline();
        if (_photoEditState.IsIdentity) return;
        _photoEditHistory.Push(_photoEditState);
        _photoEditState = new PhotoEditState();
        _photoAngle = 0;
        _photoCompareOriginal = false;
        PhotoRotateTransform.Angle = 0;
        SyncPhotoEditControls();
        RefreshCommands();
        _ = RenderPhotoPreviewAsync();
    }

    private void TogglePhotoCompare()
    {
        _photoCompareOriginal = !_photoCompareOriginal;
        SyncPhotoEditControls();
        _ = RenderPhotoPreviewAsync();
    }

    private static async Task<PhotoPixelBuffer> DecodePhotoPixelsAsync(string root, string path, int maxDimension)
    {
        using var file = LocalMusicFile.Open(root, path);
        using var stream = file.AsRandomAccessStream();
        var decoder = await BitmapDecoder.CreateAsync(stream);
        var rawW = decoder.PixelWidth;
        var rawH = decoder.PixelHeight;
        var orientedW = decoder.OrientedPixelWidth;
        var orientedH = decoder.OrientedPixelHeight;
        var rotated90 = orientedW != rawW && orientedH != rawH;
        var transform = new BitmapTransform();
        if (maxDimension > 0 && Math.Max(rawW, rawH) > maxDimension)
        {
            var scale = maxDimension / (double)Math.Max(rawW, rawH);
            transform.ScaledWidth = Math.Max(1u, (uint)Math.Round(rawW * scale));
            transform.ScaledHeight = Math.Max(1u, (uint)Math.Round(rawH * scale));
            transform.InterpolationMode = BitmapInterpolationMode.Fant;
        }
        var scaledW = (int)(transform.ScaledWidth > 0 ? transform.ScaledWidth : rawW);
        var scaledH = (int)(transform.ScaledHeight > 0 ? transform.ScaledHeight : rawH);
        var targetW = rotated90 ? scaledH : scaledW;
        var targetH = rotated90 ? scaledW : scaledH;
        var provider = await decoder.GetPixelDataAsync(
            BitmapPixelFormat.Bgra8,
            BitmapAlphaMode.Premultiplied,
            transform,
            ExifOrientationMode.RespectExifOrientation,
            ColorManagementMode.ColorManageToSRgb);
        var pixels = provider.DetachPixelData();
        return new PhotoPixelBuffer(targetW, targetH, pixels);
    }

    private async Task RenderPhotoPreviewAsync()
    {
        if (_activePhoto is not { } photo || _photoCollection is not { } col || _closing) return;
        var gen = ++_photoRenderGeneration;
        try
        {
            _photoSourcePixels ??= await DecodePhotoPixelsAsync(col.Root, photo.Path, maxDimension: 1400);
            if (gen != _photoRenderGeneration || _closing || _activePhoto != photo) return;

            var result = await Task.Run(() => PhotoEditorEngine.ApplyEdits(_photoSourcePixels, _photoEditState));
            if (gen != _photoRenderGeneration || _closing || _activePhoto != photo) return;

            var wb = new WriteableBitmap(result.Width, result.Height);
            using (var pixelStream = wb.PixelBuffer.AsStream())
            {
                pixelStream.Write(result.Bgra32, 0, result.Bgra32.Length);
            }
            wb.Invalidate();
            PhotoLightboxImage.Source = wb;

            if (_photoCompareOriginal)
            {
                var origState = new PhotoEditState(
                    RotationDegrees: _photoEditState.RotationDegrees,
                    FlipHorizontal: _photoEditState.FlipHorizontal,
                    FlipVertical: _photoEditState.FlipVertical,
                    Crop: _photoEditState.Crop,
                    StraightenDegrees: _photoEditState.StraightenDegrees);
                var origRes = await Task.Run(() => PhotoEditorEngine.ApplyEdits(_photoSourcePixels, origState));
                if (gen != _photoRenderGeneration || _closing || _activePhoto != photo) return;
                var origWb = new WriteableBitmap(origRes.Width, origRes.Height);
                using (var oStream = origWb.PixelBuffer.AsStream())
                {
                    oStream.Write(origRes.Bgra32, 0, origRes.Bgra32.Length);
                }
                origWb.Invalidate();
                PhotoOriginalImage.Source = origWb;
            }
            else
            {
                PhotoOriginalImage.Source = null;
            }
            UpdatePhotoSplitCurtainVisual();
            if (_photoInfoOpen) _ = RefreshPhotoInfoInspectorAsync();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or COMException) { }
    }

    private async Task ShowPhotoExportDialogAsync()
    {
        if (Root.XamlRoot is not { } root || _activePhoto is not { } photo || _photoCollection is not { } col || _modalDialogOpen)
            return;

        _photoRenderTimer?.Stop();
        CommitPendingSliderBaseline();

        var formatCombo = new ComboBox
        {
            Header = "Export format",
            ItemsSource = new[]
            {
                "PNG (Lossless & Alpha Cutout)",
                "JPEG (92% High Quality)",
                "JPEG Web Pack (85% Quality)",
                "TIFF (Print Master Archive)",
                "BMP",
            },
            SelectedIndex = 0,
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(formatCombo, "PhotoExportFormatCombo");

        var scaleValues = new[] { 0, -2, 2048, 1280, 800 };
        var scaleCombo = new ComboBox
        {
            Header = "Resize Export Dimension",
            ItemsSource = new[]
            {
                "Original 100%",
                "Upscale 2× (High-Res)",
                "Large (2048 px max edge)",
                "Web (1280 px max edge)",
                "Compact (800 px max edge)",
            },
            SelectedIndex = 0,
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(scaleCombo, "PhotoExportScaleCombo");

        var pathBox = new TextBox
        {
            Header = "Save edited copy as (original stays untouched)",
            Text = PhotoEditorEngine.BuildDefaultExportPath(photo.Path, ".png"),
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(pathBox, "PhotoExportPathBox");

        formatCombo.SelectionChanged += (_, _) =>
        {
            var ext = formatCombo.SelectedIndex switch
            {
                1 or 2 => ".jpg",
                3 => ".tif",
                4 => ".bmp",
                _ => ".png",
            };
            var cur = pathBox.Text.Trim();
            if (!string.IsNullOrEmpty(cur))
            {
                pathBox.Text = Path.ChangeExtension(cur, ext);
            }
        };

        var browseBtn = new Button { Content = "Browse…" };
        AutomationProperties.SetAutomationId(browseBtn, "PhotoExportBrowseButton");
        var status = new TextBlock
        {
            Text = _photoEditState.IsIdentity
                ? "No edits applied — will export an exact lossless copy."
                : "Will apply your current filter, crop, rotation & annotations non-destructively.",
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(status, "PhotoExportStatus");

        browseBtn.Click += async (_, _) =>
        {
            var ext = formatCombo.SelectedIndex switch { 1 or 2 => ".jpg", 3 => ".tif", 4 => ".bmp", _ => ".png" };
            try
            {
                var picked = await DocumentPicker.PickSaveFileAsync(
                    AppWindow.Id,
                    Path.GetFileName(pathBox.Text.Trim()),
                    "Image File",
                    ext,
                    _lifetime.Token);
                if (!string.IsNullOrEmpty(picked))
                {
                    pathBox.Text = picked;
                    status.Text = "";
                }
            }
            catch { }
        };

        var panel = new StackPanel { Spacing = 10, MinWidth = 460 };
        panel.Children.Add(formatCombo);
        panel.Children.Add(scaleCombo);
        panel.Children.Add(pathBox);
        panel.Children.Add(browseBtn);
        panel.Children.Add(status);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Save Lossless Photo Copy",
            Content = panel,
            PrimaryButtonText = "Save Copy",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "PhotoExportDialog");

        string? validatedOut = null;
        var chosenFmt = 0;
        var chosenMaxEdge = 0;
        dlg.PrimaryButtonClick += (_, args) =>
        {
            try
            {
                var candidate = pathBox.Text.Trim().Trim('"');
                PhotoEditorEngine.ValidateExportPath(photo.Path, candidate);
                validatedOut = Path.GetFullPath(candidate);
                chosenFmt = formatCombo.SelectedIndex;
                chosenMaxEdge = scaleValues[Math.Clamp(scaleCombo.SelectedIndex, 0, scaleValues.Length - 1)];
            }
            catch (ReaderException ex)
            {
                status.Text = ex.Message;
                args.Cancel = true;
            }
        };

        _modalDialogOpen = true;
        try
        {
            if (await dlg.ShowAsync() != ContentDialogResult.Primary || string.IsNullOrEmpty(validatedOut)) return;
        }
        finally { _modalDialogOpen = false; }

        try
        {
            var fullSource = await DecodePhotoPixelsAsync(col.Root, photo.Path, maxDimension: 0);
            var effectiveState = _photoAngle != 0 && _photoEditState.RotationDegrees == 0
                ? _photoEditState with { RotationDegrees = (int)_photoAngle }
                : _photoEditState;
            var rendered = await Task.Run(() =>
            {
                var edited = PhotoEditorEngine.ApplyEdits(fullSource, effectiveState);
                if (chosenMaxEdge == -2) return PhotoEditorEngine.Upscale2x(edited);
                return chosenMaxEdge > 0 ? PhotoEditorEngine.ResizeToMaxEdge(edited, chosenMaxEdge) : edited;
            });

            var (encoderId, jpegQuality) = chosenFmt switch
            {
                1 => (BitmapEncoder.JpegEncoderId, (float?)0.92f),
                2 => (BitmapEncoder.JpegEncoderId, (float?)0.85f),
                3 => (BitmapEncoder.TiffEncoderId, (float?)null),
                4 => (BitmapEncoder.BmpEncoderId, (float?)null),
                _ => (BitmapEncoder.PngEncoderId, (float?)null),
            };

            await EncodePhotoBufferToFileAsync(rendered, validatedOut, encoderId, jpegQuality);

            SetPhotoMessage($"Saved copy: {Path.GetFileName(validatedOut)} ({rendered.Width}×{rendered.Height})");
            ShowMakawToast($"Saved copy: {Path.GetFileName(validatedOut)}");
            if (string.Equals(Path.GetDirectoryName(validatedOut), col.Root, StringComparison.OrdinalIgnoreCase))
            {
                _ = LoadPhotosAsync(col.Root, photo.Path, _lifetime.Token);
            }
        }
        catch (Exception ex)
        {
            ShowIssue($"Could not export photo: {ex.Message}");
        }
    }

    internal static async Task EncodePhotoBufferToFileAsync(
        PhotoPixelBuffer rendered,
        string outputPath,
        Guid encoderId,
        float? jpegQuality = null)
    {
        var dir = Path.GetDirectoryName(outputPath) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".makaw-img-{Guid.NewGuid():N}.tmp");
        try
        {
            using (var fs = new FileStream(tmp, FileMode.Create, FileAccess.ReadWrite, FileShare.None))
            using (var ras = fs.AsRandomAccessStream())
            {
                BitmapEncoder encoder;
                if (jpegQuality is { } q)
                {
                    var props = new BitmapPropertySet { { "ImageQuality", new BitmapTypedValue(q, Windows.Foundation.PropertyType.Single) } };
                    encoder = await BitmapEncoder.CreateAsync(encoderId, ras, props);
                }
                else
                {
                    encoder = await BitmapEncoder.CreateAsync(encoderId, ras);
                }
                var alphaMode = encoderId == BitmapEncoder.PngEncoderId
                    ? BitmapAlphaMode.Premultiplied
                    : BitmapAlphaMode.Ignore;
                encoder.SetPixelData(
                    BitmapPixelFormat.Bgra8,
                    alphaMode,
                    (uint)rendered.Width,
                    (uint)rendered.Height,
                    96,
                    96,
                    rendered.Bgra32);
                await encoder.FlushAsync();
            }
            File.Move(tmp, outputPath, overwrite: true);
        }
        finally
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
        }
    }

    // ---------- 3. Echo 5-Band Hardware DSP Equalizer ----------

    private void EnsureAudioEqLoaded()
    {
        if (_audioEqLoaded || string.IsNullOrEmpty(_profilePath)) return;
        _audioEqLoaded = true;
        _audioEqProfile = AudioEqualizerService.Load(_profilePath);
        UpdateEqButtonVisual();
    }

    private void UpdateEqButtonVisual()
    {
        if (!_unified || MusicEqButton is null) return;
        MusicEqButton.Content = _audioEqProfile.Enabled ? "EQ · On" : "EQ";
    }

    private async Task ApplyEqToActivePlayerAsync()
    {
        if (_musicPlayer is not { } player) return;
        var (_, msg) = await player.ApplyEqualizerAsync(_audioEqProfile);
        SetMusicMessage(msg);
    }

    private async Task ShowAudioEqualizerDialogAsync()
    {
        if (Root.XamlRoot is not { } root || _modalDialogOpen) return;
        EnsureAudioEqLoaded();
        var draft = _audioEqProfile.Clone();

        var enabledToggle = new ToggleSwitch
        {
            Header = "Enable 5-Band Hardware DSP Equalizer (WinRT AudioGraph)",
            IsOn = draft.Enabled,
        };
        AutomationProperties.SetAutomationId(enabledToggle, "EqEnabledToggle");

        var presetNames = AudioEqualizerService.Presets.Keys.ToList();
        if (!presetNames.Contains("Custom", StringComparer.OrdinalIgnoreCase))
            presetNames.Add("Custom");
        if (!presetNames.Contains(draft.PresetName, StringComparer.OrdinalIgnoreCase))
            presetNames.Add(draft.PresetName);

        var presetCombo = new ComboBox
        {
            Header = "Preset",
            ItemsSource = presetNames,
            SelectedItem = presetNames.FirstOrDefault(p => string.Equals(p, draft.PresetName, StringComparison.OrdinalIgnoreCase)) ?? "Flat",
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(presetCombo, "EqPresetCombo");

        var sliders = new Slider[5];
        var bandPanel = new Grid { ColumnSpacing = 10 };
        for (var i = 0; i < 5; i++)
            bandPanel.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var updating = false;
        for (var i = 0; i < 5; i++)
        {
            var idx = i;
            var lbl = new TextBlock
            {
                Text = $"{AudioEqualizerService.BandLabels[i]}\n{draft.BandGainsDb[i]:+0.0;-0.0;0.0} dB",
                FontSize = 11,
                HorizontalTextAlignment = TextAlignment.Center,
            };
            var slider = new Slider
            {
                Minimum = -12,
                Maximum = 12,
                StepFrequency = 0.5,
                Orientation = Orientation.Vertical,
                Height = 130,
                Value = draft.BandGainsDb[i],
                HorizontalAlignment = HorizontalAlignment.Center,
            };
            AutomationProperties.SetAutomationId(slider, $"EqBand{i}Slider");
            slider.ValueChanged += (_, args) =>
            {
                draft.BandGainsDb[idx] = AudioEqualizerService.ClampBandDb(args.NewValue);
                lbl.Text = $"{AudioEqualizerService.BandLabels[idx]}\n{draft.BandGainsDb[idx]:+0.0;-0.0;0.0} dB";
                if (!updating)
                {
                    draft.PresetName = "Custom";
                    updating = true;
                    try { presetCombo.SelectedItem = "Custom"; }
                    finally { updating = false; }
                }
            };
            sliders[i] = slider;

            var colStack = new StackPanel { Spacing = 6, HorizontalAlignment = HorizontalAlignment.Center };
            colStack.Children.Add(slider);
            colStack.Children.Add(lbl);
            Grid.SetColumn(colStack, i);
            bandPanel.Children.Add(colStack);
        }

        var preampSlider = new Slider
        {
            Header = $"Preamp Gain ({draft.PreampDb:+0.0;-0.0;0.0} dB)",
            Minimum = -6,
            Maximum = 6,
            StepFrequency = 0.5,
            Value = draft.PreampDb,
        };
        AutomationProperties.SetAutomationId(preampSlider, "EqPreampSlider");
        preampSlider.ValueChanged += (_, args) =>
        {
            draft.PreampDb = AudioEqualizerService.ClampPreampDb(args.NewValue);
            preampSlider.Header = $"Preamp Gain ({draft.PreampDb:+0.0;-0.0;0.0} dB)";
        };

        var loudnessSlider = new Slider
        {
            Header = $"Loudness Boost ({draft.LoudnessBoostDb:+0.0;0.0} dB)",
            Minimum = 0,
            Maximum = 10,
            StepFrequency = 0.5,
            Value = draft.LoudnessBoostDb,
        };
        AutomationProperties.SetAutomationId(loudnessSlider, "EqLoudnessSlider");
        loudnessSlider.ValueChanged += (_, args) =>
        {
            draft.LoudnessBoostDb = AudioEqualizerService.ClampLoudnessDb(args.NewValue);
            loudnessSlider.Header = $"Loudness Boost ({draft.LoudnessBoostDb:+0.0;0.0} dB)";
        };

        var outputCombo = new ComboBox
        {
            Header = "Audio Output Profile",
            ItemsSource = AudioEqualizerService.OutputProfileNames,
            SelectedItem = AudioEqualizerService.OutputProfileNames.FirstOrDefault(p => string.Equals(p, draft.OutputProfile, StringComparison.OrdinalIgnoreCase)) ?? "Default",
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(outputCombo, "EqOutputProfileCombo");
        outputCombo.SelectionChanged += (_, _) =>
        {
            if (outputCombo.SelectedItem is string dev) draft.OutputProfile = dev;
        };

        var crossfadeSlider = new Slider
        {
            Header = $"Crossfade Target ({draft.CrossfadeSec:0.0} s)",
            Minimum = 0,
            Maximum = 8,
            StepFrequency = 0.5,
            Value = draft.CrossfadeSec,
        };
        AutomationProperties.SetAutomationId(crossfadeSlider, "EqCrossfadeSlider");
        crossfadeSlider.ValueChanged += (_, args) =>
        {
            draft.CrossfadeSec = AudioEqualizerService.ClampCrossfadeSec(args.NewValue);
            crossfadeSlider.Header = $"Crossfade Target ({draft.CrossfadeSec:0.0} s)";
        };

        presetCombo.SelectionChanged += (_, _) =>
        {
            if (updating) return;
            if (presetCombo.SelectedItem is not string preset) return;
            if (string.Equals(preset, "Custom", StringComparison.OrdinalIgnoreCase))
            {
                draft.PresetName = "Custom";
                return;
            }
            if (!AudioEqualizerService.Presets.TryGetValue(preset, out var gains))
                return;
            updating = true;
            try
            {
                draft.PresetName = preset;
                for (var i = 0; i < 5; i++)
                {
                    draft.BandGainsDb[i] = gains[i];
                    sliders[i].Value = gains[i];
                }
            }
            finally { updating = false; }
        };

        var resetBtn = new Button { Content = "Reset Flat" };
        AutomationProperties.SetAutomationId(resetBtn, "EqResetButton");
        resetBtn.Click += (_, _) =>
        {
            updating = true;
            try
            {
                draft.PresetName = "Flat";
                draft.PreampDb = 0;
                draft.LoudnessBoostDb = 0;
                draft.CrossfadeSec = 0;
                presetCombo.SelectedItem = "Flat";
                preampSlider.Value = 0;
                loudnessSlider.Value = 0;
                crossfadeSlider.Value = 0;
                for (var i = 0; i < 5; i++)
                {
                    draft.BandGainsDb[i] = 0;
                    sliders[i].Value = 0;
                }
            }
            finally { updating = false; }
        };

        var status = new TextBlock
        {
            Text = _musicPlayer is { IsHardwareEqActive: true }
                ? "AudioGraph 5-Band DSP currently active on playing track."
                : "Changes persist per profile and apply immediately to active AudioGraph playback.",
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources["TextFillColorSecondaryBrush"],
        };
        AutomationProperties.SetAutomationId(status, "EqStatusText");

        var panel = new StackPanel { Spacing = 10, MinWidth = 460 };
        panel.Children.Add(enabledToggle);
        panel.Children.Add(outputCombo);
        panel.Children.Add(presetCombo);
        panel.Children.Add(bandPanel);
        panel.Children.Add(preampSlider);
        panel.Children.Add(loudnessSlider);
        panel.Children.Add(crossfadeSlider);
        panel.Children.Add(resetBtn);
        panel.Children.Add(status);

        var dlg = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = Root.ActualTheme,
            Title = "Echo 5-Band Hardware DSP Equalizer",
            Content = panel,
            PrimaryButtonText = "Save & Apply",
            CloseButtonText = "Close",
            DefaultButton = ContentDialogButton.Primary,
        };
        AutomationProperties.SetAutomationId(dlg, "MusicEqDialog");

        _modalDialogOpen = true;
        try
        {
            if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;
        }
        finally { _modalDialogOpen = false; }

        draft.Enabled = enabledToggle.IsOn;
        draft.DeviceProfiles ??= new Dictionary<string, AudioEqualizerProfile>(StringComparer.OrdinalIgnoreCase);
        draft.DeviceProfiles[draft.OutputProfile] = new AudioEqualizerProfile
        {
            Enabled = draft.Enabled,
            PresetName = draft.PresetName,
            PreampDb = draft.PreampDb,
            BandGainsDb = [.. draft.BandGainsDb],
            LoudnessBoostDb = draft.LoudnessBoostDb,
            OutputProfile = draft.OutputProfile,
            CrossfadeSec = draft.CrossfadeSec,
        };
        _audioEqProfile = AudioEqualizerService.Normalize(draft);
        AudioEqualizerService.Save(_profilePath, _audioEqProfile);
        UpdateEqButtonVisual();
        if (_musicPlayer is not null)
        {
            await ApplyEqToActivePlayerAsync();
        }
        else
        {
            SetMusicMessage(_audioEqProfile.Enabled
                ? $"EQ enabled ({_audioEqProfile.PresetName}) — ready for next track."
                : "EQ saved (bypassed).");
        }
        ShowMakawToast(_audioEqProfile.Enabled ? $"EQ applied: {_audioEqProfile.PresetName}" : "EQ saved (off)");
    }
}
