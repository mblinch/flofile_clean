import 'package:flutter/material.dart';

/// Nocturne tokens / sizes from `design/mobile/screens/Mobile Caption Viewer.html`.
abstract final class MobileDesign {
  /// Midnight: the starfield's near-black. The surfaces below are
  /// charcoal, lifted a step at a time, with only a trace of its blue.
  static const bg = Color(0xFF0A1019);
  static const panel = Color(0xFF12171F);
  static const chip = Color(0xFF181E27);
  static const hover = Color(0xFF232B36);
  static const input = Color(0xFF1D242E);
  static const photoChrome = Color(0xFF0B0D0F);

  static const text = Color(0xFFE8EEF4);
  static const textSecondary = Color(0xFFA3ADB9);
  static const textMuted = Color(0xFF7A8592);

  static const line = Color(0x1EE8EEF4); // .12
  static const line2 = Color(0x2EE8EEF4); // .18

  static const accent = Color(0xFF4A7A96);
  static const accentSoft = Color(0xFF1B2A37);
  static const accentEdge = Color(0xFF3A6076);
  static const accentBright = Color(0xFF5A8EAB);
  static const gold = Color(0xFFE8C547);
  static const ok = Color(0xFF7FD6A0);
  static const warm = Color(0xFFE8763A);
  static const danger = Color(0xFFF07167);
  static const windowBg = Color(0xFF05080D);
  static const sentMount = Color(0xFF1B3125);
  static const captionedWord = Color(0xFF6FA3C2);
  static const newWord = Color(0xFF8FB8E8);

  static const errorBg = Color(0xFF3A1D1F);
  static const errorFg = Color(0xFFF3A49D);

  /// Legacy aliases used by sibling mobile screens.
  static const surface = panel;
  static const surfaceBorder = Color(0xFF1F2731);
  static const button = chip;
  static const divider = line;
  static const otherBorder = Color(0xFF29323E);
  static const barBg = bg;
  static const chipOn = hover;
  static const textDim = textMuted;
  static const textSoft = textSecondary;
  static const textIdle = textSecondary;
  static const otherText = text;
  static const letter = textMuted;
  static const dotIdle = Color(0xFF3A4450);
  static const selectedBg = accentSoft;
  static const selectedFg = text;
  static const link = accent;
  static const warnBg = Color(0xFF2D2614);
  static const warnFg = Color(0xFFF0CF7A);
  static const successBg = Color(0xFF15291F);
  static const successFg = ok;
  static const statusCaptioned = Color(0xFF4CC38A);
  static const statusTodo = Color(0xFFE2B84A);
  static const statusNew = newWord;

  static const headerH = 36.0;
  static const photoH = 196.0;
  static const bannerH = 30.0;
  static const captionBoxH = 72.0;
  static const tabH = 38.0;
  static const playerH = 50.0;

  /// Max roster tile height when stretching to fill (final mobile captioning).
  static const playerHMax = 64.0;
  static const otherH = 44.0;
  static const actionRowH = 36.0;
  static const searchH = 40.0;

  /// Dock / action-row control height (also used by the top caption header).
  static const dockH = 36.0;
  static const playerGap = 5.0;
  static const playerRadius = 9.0;
  static const dockRadius = 11.0;

  /// Portrait thumb width (was 160 in the HTML mock).
  static const verticalPhotoW = 128.0;

  /// Landscape preview as a fraction of screen width (whole frame, no crop).
  static const horizontalPhotoScale = 0.78;

  static const font = 'Inter';

  static const tabular = [FontFeature.tabularFigures()];

  static TextStyle textStyle({
    double size = 12,
    FontWeight weight = FontWeight.w500,
    Color color = text,
    double? height,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: font,
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
      fontFeatures: tabular,
    );
  }
}

/// Top chrome that clears the status bar / Dynamic Island.
class MobileSafeHeader extends StatelessWidget {
  const MobileSafeHeader({
    super.key,
    required this.child,
    this.height = 30,
    this.background,
    this.statusBarBackground,
    this.topInsetSlack = 0,
  });

  final Widget child;
  final double height;

  /// When set, paints the header row (and the status bar unless
  /// [statusBarBackground] is set separately).
  final Color? background;

  /// Notch / status-bar strip only. Defaults to [background] when null.
  final Color? statusBarBackground;

  /// Pull the header row closer to the island (subtracted from view padding).
  final double topInsetSlack;

  @override
  Widget build(BuildContext context) {
    final rawTop = MediaQuery.viewPaddingOf(context).top;
    final top = (rawTop - topInsetSlack).clamp(0.0, rawTop);
    final row = SizedBox(
      height: height,
      width: double.infinity,
      child: child,
    );
    if (background == null) {
      return SafeArea(bottom: false, child: row);
    }
    final statusColor = statusBarBackground ?? background!;
    final headerRow = statusBarBackground == null
        ? row
        : ColoredBox(color: background!, child: row);
    return ColoredBox(
      color: statusColor,
      child: Padding(
        padding: EdgeInsets.only(top: top),
        child: headerRow,
      ),
    );
  }
}
