import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/app_update_controller.dart';
import '../services/global_player_state.dart';

/// Root overlay hosting the non-blocking, closable, horizontally-swipeable
/// in-app update FAB whenever a newer Makaw release is available.
class FloatingUpdateHost extends StatefulWidget {
  final Widget child;
  final AppUpdateController? controller;

  const FloatingUpdateHost({
    super.key,
    required this.child,
    this.controller,
  });

  @override
  State<FloatingUpdateHost> createState() => _FloatingUpdateHostState();
}

class _FloatingUpdateHostState extends State<FloatingUpdateHost> {
  late AppUpdateController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = widget.controller ?? AppUpdateController.instance;
    _ctrl.addListener(_onChanged);
    GlobalPlayerState.instance.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant FloatingUpdateHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.controller ?? AppUpdateController.instance;
    if (!identical(next, _ctrl)) {
      _ctrl.removeListener(_onChanged);
      _ctrl = next;
      _ctrl.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onChanged);
    GlobalPlayerState.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final info = _ctrl.availableUpdate;
    final inFullscreenVideo = GlobalPlayerState.instance.inFullPlayer;
    final show = _ctrl.isVisible && info != null && !inFullscreenVideo;

    final mq = MediaQuery.of(context);
    final maxPillWidth = math.max(180.0, mq.size.width - 28.0);
    final bottomOffset = mq.padding.bottom + 76.0;

    return Stack(
      children: [
        widget.child,
        if (show)
          Positioned(
            left: 14,
            bottom: bottomOffset,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxPillWidth),
              child: info.mandatory
                  ? _buildPill(context, info)
                  : Dismissible(
                      key: ValueKey('makaw_update_fab_${info.versionName}'),
                      direction: DismissDirection.horizontal,
                      onDismissed: (_) => _ctrl.dismiss(),
                      child: _buildPill(context, info),
                    ),
            ),
          ),
      ],
    );
  }

  Widget _buildPill(BuildContext context, dynamic info) {
    final phase = _ctrl.phase;
    final isReady = phase == AppUpdatePhase.readyToInstall ||
        phase == AppUpdatePhase.needsInstallPermission;
    final isError = phase == AppUpdatePhase.error;
    final isBusy = phase == AppUpdatePhase.downloading ||
        phase == AppUpdatePhase.verifying;

    final borderColor = isReady
        ? const Color(0xFF10B981)
        : (isError ? const Color(0xFFF87171) : const Color(0xFF6366F1));
    final accentColor = isReady
        ? const Color(0xFF34D399)
        : (isError ? const Color(0xFFFCA5A5) : const Color(0xFF818CF8));

    final String label;
    switch (phase) {
      case AppUpdatePhase.available:
        label = 'Update v${info.versionName}';
        break;
      case AppUpdatePhase.downloading:
        final pct = (_ctrl.progress * 100).clamp(0, 100).toInt();
        label = pct > 0 ? 'Downloading $pct%' : 'Downloading…';
        break;
      case AppUpdatePhase.verifying:
        label = 'Verifying…';
        break;
      case AppUpdatePhase.readyToInstall:
        label = 'Install v${info.versionName}';
        break;
      case AppUpdatePhase.needsInstallPermission:
        label = 'Allow & Install';
        break;
      case AppUpdatePhase.error:
        label = 'Retry Update';
        break;
      case AppUpdatePhase.idle:
        label = '';
        break;
    }

    VoidCallback? onPrimaryTap;
    if (phase == AppUpdatePhase.available || phase == AppUpdatePhase.error) {
      onPrimaryTap = () => _ctrl.startDownloadAndInstall();
    } else if (isReady) {
      onPrimaryTap = () => _ctrl.triggerInstall();
    }

    return Material(
      key: const ValueKey('floating_update_fab'),
      color: Colors.transparent,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: const Color(0xF2141B2D),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: borderColor.withValues(alpha: 0.78),
            width: 1.25,
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x70000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: InkWell(
                borderRadius: BorderRadius.circular(24),
                onTap: onPrimaryTap,
                child: Padding(
                  padding: EdgeInsets.only(
                    left: 14,
                    right: info.mandatory ? 14 : 6,
                    top: 10,
                    bottom: 10,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isBusy)
                        SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: accentColor,
                            value: phase == AppUpdatePhase.downloading &&
                                    _ctrl.progress > 0
                                ? _ctrl.progress
                                : null,
                          ),
                        )
                      else
                        Icon(
                          isReady
                              ? Icons.install_mobile_rounded
                              : (isError
                                  ? Icons.refresh_rounded
                                  : Icons.system_update_rounded),
                          size: 18,
                          color: accentColor,
                        ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.1,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (!info.mandatory)
              IconButton(
                key: const ValueKey('floating_update_close_btn'),
                tooltip: isBusy ? 'Cancel update' : 'Dismiss update',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                onPressed: () => _ctrl.dismiss(),
                icon: Icon(
                  Icons.close_rounded,
                  size: 17,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            if (!info.mandatory) const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
