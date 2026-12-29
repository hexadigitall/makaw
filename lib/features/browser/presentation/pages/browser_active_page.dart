import 'package:flutter/material.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../application/browser_viewport_policy.dart';
import '../widgets/browser_error_view.dart';
import '../widgets/media_sniffer_pill.dart';

/// Active Web Browsing Lifecycle chrome.
///
/// Renders the Loading / Loaded / Error states on top of the browser viewport:
/// - a 2.5px thin progress bar during Loading,
/// - a [BrowserErrorView] fallback canvas on network/DNS/SSL failures,
/// - the [MediaSnifferPill] when audio/video streams are detected, and
/// - a bottom command dock (back / forward / home / tabs / menu).
///
/// The host owns the actual `InAppWebView` instances (multi-tab engine) and
/// supplies the live viewport via [child].
class BrowserActivePage extends StatefulWidget {
  final Widget child;

  final double progress; // 0..1
  final bool isLoading;
  final bool hasError;
  final String failedUrl;
  final String errorMessage;
  final int mediaCount;
  final int tabCount;
  final bool canGoBack;
  final bool canGoForward;

  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onHome; // -> New Tab page
  final VoidCallback onTabs;
  final VoidCallback onMenu;
  final bool showDock;

  final VoidCallback onStop;
  final VoidCallback onReload;
  final VoidCallback onMediaTap;
  final VoidCallback onAi;

  /// True when Google is showing its own bot-check page. The note makes clear
  /// the challenge comes from the site, not from Makaw.
  final bool showCaptchaNote;

  /// Non-null while an automatic retry is scheduled for the failed load.
  final String? autoRetryLabel;
  final VoidCallback? onCancelAutoRetry;

  const BrowserActivePage({
    Key? key,
    required this.child,
    this.progress = 0,
    this.isLoading = false,
    this.hasError = false,
    this.failedUrl = '',
    this.errorMessage = '',
    this.mediaCount = 0,
    this.tabCount = 0,
    this.showDock = true,
    this.canGoBack = false,
    this.canGoForward = false,
    required this.onBack,
    required this.onForward,
    required this.onHome,
    required this.onTabs,
    required this.onMenu,
    required this.onStop,
    required this.onReload,
    required this.onMediaTap,
    required this.onAi,
    this.showCaptchaNote = false,
    this.autoRetryLabel,
    this.onCancelAutoRetry,
  }) : super(key: key);

  @override
  State<BrowserActivePage> createState() => _BrowserActivePageState();
}

class _BrowserActivePageState extends State<BrowserActivePage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pillController;

  @override
  void initState() {
    super.initState();
    _pillController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: widget.mediaCount > 0 ? 1 : 0,
    );
  }

  @override
  void didUpdateWidget(BrowserActivePage old) {
    super.didUpdateWidget(old);
    if (widget.mediaCount > 0 && old.mediaCount == 0) {
      _pillController.forward(from: 0);
    } else if (widget.mediaCount == 0 && old.mediaCount > 0) {
      _pillController.reverse();
    }
  }

  @override
  void dispose() {
    _pillController.dispose();
    super.dispose();
  }

  Widget _buildStopOrReload() {
    final c = MakawColors.of(context);
    final loading =
        widget.isLoading && widget.progress > 0 && widget.progress < 1;
    final showStop = loading && !widget.hasError;
    return _ActionButton(
      icon: showStop ? Icons.close_rounded : Icons.refresh_rounded,
      color: c.textMuted,
      onPressed: showStop ? widget.onStop : widget.onReload,
    );
  }

  Widget _buildBottomDock() {
    final c = MakawColors.of(context);
    // Outer mobile SafeArea(bottom: !_isRootHomeSurface) already reserves the
    // system navigation bar inset; adding MediaQuery.padding.bottom here would
    // double-pad Android 15/16 devices and mismatch kBrowserDockHeight.
    return SizedBox(
      height: kBrowserDockHeight,
      child: Container(
        decoration: BoxDecoration(
          color: c.bg,
          border: Border(top: BorderSide(color: c.border, width: 1)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            _ActionButton(
              icon: Icons.arrow_back_ios_new_rounded,
              color: widget.canGoBack ? c.textSecondary : c.textSubtle.withValues(alpha: 0.4),
              onPressed: widget.canGoBack ? widget.onBack : null,
            ),
            _ActionButton(
              icon: Icons.arrow_forward_ios_rounded,
              color: widget.canGoForward ? c.textSecondary : c.textSubtle.withValues(alpha: 0.4),
              onPressed: widget.canGoForward ? widget.onForward : null,
            ),
            _ActionButton(
              icon: Icons.home_outlined,
              color: c.textSecondary,
              onPressed: widget.onHome,
            ),
            Expanded(
              child: Center(
                child: InkWell(
                  onTap: widget.onTabs,
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: c.borderStrong),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.apps_rounded, size: 17, color: c.textSecondary),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            '${widget.tabCount}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            _buildStopOrReload(),
            _ActionButton(
              icon: Icons.auto_awesome,
              color: c.accentTeal,
              onPressed: widget.onAi,
            ),
            _ActionButton(
              icon: Icons.more_horiz,
              color: c.textSecondary,
              onPressed: widget.onMenu,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(child: widget.child),
              if (widget.isLoading && !widget.hasError)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(
                    value: widget.progress <= 0 || widget.progress >= 1
                        ? null
                        : widget.progress.clamp(0.0, 1.0),
                    minHeight: 2.5,
                    backgroundColor: Colors.transparent,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                        Color(0xFF00A7C2)),
                  ),
                ),
              if (widget.hasError)
                Positioned.fill(
                  child: BrowserErrorView(
                    failedUrl: widget.failedUrl,
                    errorMessage: widget.errorMessage,
                    onRetry: widget.onReload,
                    autoRetryLabel: widget.autoRetryLabel,
                    onCancelAutoRetry: widget.onCancelAutoRetry,
                  ),
                ),
              if (widget.showCaptchaNote && !widget.hasError)
                Positioned(
                  top: 10,
                  left: 12,
                  right: 12,
                  child: Builder(builder: (noteCtx) {
                    final c = MakawColors.of(noteCtx);
                    return Material(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(12),
                      elevation: 3,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: Row(
                          children: [
                            Icon(Icons.shield_outlined, size: 16, color: c.textMuted),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Google is checking you\'re not a bot. '
                                'This challenge comes from Google, not Makaw.',
                                style: TextStyle(color: c.textMuted, fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ),
              // Media sniffer FAB commented out for now; will be addressed on a new sprint.
              // if (widget.mediaCount > 0)
              //   Positioned(
              //     left: 16,
              //     bottom: 10,
              //     child: FadeTransition(
              //       opacity: _pillController,
              //       child: MediaSnifferPill(
              //         mediaCount: widget.mediaCount,
              //         onTap: widget.onMediaTap,
              //       ),
              //     ),
              //   ),
            ],
          ),
        ),
        if (widget.showDock) _buildBottomDock(),
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;

  const _ActionButton({
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon, color: color, size: 21),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: EdgeInsets.zero,
        minimumSize: const Size(38, 44),
      ),
      constraints: const BoxConstraints(minWidth: 38, minHeight: 44),
      padding: EdgeInsets.zero,
      onPressed: onPressed,
    );
  }
}