import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../theme/ff_tokens.dart';
import '../../../widgets/teal_action_button.dart';

/// FloFile filled in this photo's caption by itself: what it went on, and the
/// two answers to it.
class AutoCaptionCheck {
  const AutoCaptionCheck({
    required this.evidence,
    required this.onVerified,
    required this.onUndo,
  });

  /// One line per pick ("Player: #34 … (jersey number read, 92%)").
  final String evidence;
  final VoidCallback onVerified;
  final VoidCallback onUndo;
}

/// Amber of an auto-written caption nobody has verified yet.
Color get kAutoCaptionAmber =>
    ffLightMode.value ? const Color(0xFFB26A00) : const Color(0xFFFFB020);

/// "Auto-Caption: enough info to auto write caption, please verify", with
/// Undo and Verified. Fits a 36px panel header.
class AutoCaptionNotice extends StatelessWidget {
  const AutoCaptionNotice({super.key, required this.check});

  final AutoCaptionCheck check;

  @override
  Widget build(BuildContext context) {
    final amber = kAutoCaptionAmber;
    return Row(
      children: [
        Flexible(
          child: Tooltip(
            message: check.evidence,
            waitDuration: const Duration(milliseconds: 280),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhosphorIcon(PhosphorIconsFill.warning, size: 15, color: amber),
                const SizedBox(width: 8),
                Flexible(
                  child: Text.rich(
                    const TextSpan(
                      children: [
                        TextSpan(
                          text: 'Auto-Caption: ',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        TextSpan(
                          text: 'enough info to auto write caption, '
                              'please verify',
                        ),
                      ],
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                      color: amber,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        TealActionButton(
          compact: true,
          label: 'Verified',
          icon: const Icon(Icons.check_rounded, size: 14, color: Colors.white),
          onPressed: check.onVerified,
        ),
        const SizedBox(width: 6),
        TealActionButton(
          compact: true,
          label: 'Undo',
          icon: const Icon(Icons.undo_rounded, size: 14, color: Colors.white),
          onPressed: check.onUndo,
        ),
      ],
    );
  }
}
