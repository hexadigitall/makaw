import 'package:flutter/material.dart';

import '../services/privacy_gate_service.dart';
import '../theme/makaw_theme.dart';

/// Shows the PV3 privacy gate when needed. Returns true when the gate is
/// unlocked (already in session, biometric success, or correct PIN).
/// Fail-closed: cancellation, wrong PIN, or no PIN configured returns false
/// and callers must keep private content hidden.
Future<bool> showPrivacyGate(BuildContext context) async {
  final gate = privacyGateService;
  if (gate.isUnlocked) {
    gate.touch();
    return true;
  }
  if (!context.mounted) return false;

  if (await gate.authenticateWithBiometric()) return true;
  if (!context.mounted) return false;

  var hasPin = true;
  try {
    hasPin = await gate.hasPin;
  } catch (_) {}
  if (!context.mounted) return false;

  final pinCtrl = TextEditingController();
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlg) {
        final c = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.surface,
          title: Row(
            children: [
              Icon(Icons.lock_rounded, color: c.accent, size: 20),
              const SizedBox(width: 8),
              Text('Private content locked',
                  style: TextStyle(color: c.textPrimary, fontSize: 16)),
            ],
          ),
          content: hasPin
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Enter your PIN to continue.',
                        style: TextStyle(color: c.textMuted, fontSize: 13)),
                    const SizedBox(height: 12),
                    TextField(
                      controller: pinCtrl,
                      obscureText: true,
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      style: TextStyle(color: c.textPrimary),
                      decoration: InputDecoration(
                        hintText: 'PIN',
                        hintStyle: TextStyle(color: c.textMuted),
                        errorText: error,
                      ),
                      onSubmitted: (_) async {
                        final unlocked =
                            await gate.unlockWithPin(pinCtrl.text);
                        if (unlocked) {
                          if (ctx.mounted) Navigator.of(ctx).pop(true);
                        } else {
                          setDlg(() => error = 'Incorrect PIN');
                        }
                      },
                    ),
                  ],
                )
              : Text(
                  'Set a PIN in Passwords first, then private content stays protected here too.',
                  style: TextStyle(color: c.textMuted, fontSize: 13),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Cancel', style: TextStyle(color: c.textMuted)),
            ),
            if (hasPin)
              TextButton(
                onPressed: () async {
                  final unlocked = await gate.unlockWithPin(pinCtrl.text);
                  if (unlocked) {
                    if (ctx.mounted) Navigator.of(ctx).pop(true);
                  } else {
                    setDlg(() => error = 'Incorrect PIN');
                  }
                },
                child: Text('Unlock', style: TextStyle(color: c.accent)),
              ),
          ],
        );
      },
    ),
  );
  pinCtrl.dispose();
  return ok ?? false;
}
