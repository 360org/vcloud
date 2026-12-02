import 'package:flutter/material.dart';

/// Design tokens cho toàn bộ tính năng Chat V2 theo chuẩn VCloud Light/Dark.
///
/// Thống nhất bề mặt (2 tầng Dark `#0F172A` / `#1E293B`), độ tương phản WCAG AA
/// (≥ 4.5:1 cho chữ và nút CTA xanh `#008A28`), lưới 4px và chuyển động mượt.
class ChatV2Colors {
  ChatV2Colors._();

  // ── Light Palette ──────────────────────────────────────────────────────────
  static const canvasLight = Color(0xFFF6F8FA);
  static const surfaceLight = Color(0xFFFFFFFF);
  static const surfaceSubtleLight = Color(0xFFF1F5F9);
  static const borderLight = Color(0xFFE2E8F0);
  static const textPrimaryLight = Color(0xFF0F172A);
  static const textSecondaryLight = Color(0xFF475569);
  static const textMutedLight = Color(0xFF64748B);
  static const outgoingBubbleLight = Color(0xFFE6F7EC);
  static const incomingBubbleLight = Color(0xFFFFFFFF);

  // ── Dark Palette (2 tầng thống nhất) ───────────────────────────────────────
  static const canvasDark = Color(0xFF0F172A);
  static const surfaceDark = Color(0xFF1E293B);
  static const surfaceSubtleDark = Color(0xFF283548);
  static const borderDark = Color(0xFF334155);
  static const textPrimaryDark = Color(0xFFF1F5F9);
  static const textSecondaryDark = Color(0xFFCBD5E1);
  static const textMutedDark = Color(0xFF94A3B8);
  static const outgoingBubbleDark = Color(0xFF134E2E);
  static const incomingBubbleDark = Color(0xFF1E293B);

  // ── Brand & Semantic (WCAG AA) ─────────────────────────────────────────────
  /// Màu xanh thương hiệu đạt chuẩn tương phản ≥ 4.5:1 với chữ trắng và nền trắng.
  static const accentSolid = Color(0xFF008A28);
  static const accentLight = Color(0xFF008A28);
  static const accentDark = Color(0xFF22C55E);

  static const infoLight = Color(0xFF0077CD);
  static const infoDark = Color(0xFF38BDF8);

  static const danger = Color(0xFFDC2626);
  static const dangerLightBg = Color(0xFFFEE2E2);
  static const warningAmber = Color(0xFFF59E0B);

  static const warningBgLight = Color(0xFFFEF3C7);
  static const warningBorderLight = Color(0xFFFDE68A);
  static const warningFgLight = Color(0xFFB45309);
  static const warningBgDark = Color(0xFF451A03);
  static const warningBorderDark = Color(0xFF78350F);
  static const warningFgDark = Color(0xFFFBBF24);

  // ── Adaptive Accessors ─────────────────────────────────────────────────────
  static Color canvas(bool isDark) => isDark ? canvasDark : canvasLight;
  static Color surface(bool isDark) => isDark ? surfaceDark : surfaceLight;
  static Color surfaceSubtle(bool isDark) =>
      isDark ? surfaceSubtleDark : surfaceSubtleLight;
  static Color border(bool isDark) => isDark ? borderDark : borderLight;
  static Color textPrimary(bool isDark) =>
      isDark ? textPrimaryDark : textPrimaryLight;
  static Color textSecondary(bool isDark) =>
      isDark ? textSecondaryDark : textSecondaryLight;
  static Color textMuted(bool isDark) =>
      isDark ? textMutedDark : textMutedLight;
  static Color accent(bool isDark) => isDark ? accentDark : accentLight;
  static Color info(bool isDark) => isDark ? infoDark : infoLight;
  static Color outgoingBubble(bool isDark) =>
      isDark ? outgoingBubbleDark : outgoingBubbleLight;
  static Color incomingBubble(bool isDark) =>
      isDark ? incomingBubbleDark : incomingBubbleLight;
  static Color warningBg(bool isDark) =>
      isDark ? warningBgDark : warningBgLight;
  static Color warningBorder(bool isDark) =>
      isDark ? warningBorderDark : warningBorderLight;
  static Color warningFg(bool isDark) =>
      isDark ? warningFgDark : warningFgLight;
}

/// Hệ thống khoảng cách lưới 4px và kích thước vùng chạm chuẩn Apple HIG.
class ChatV2Spacing {
  ChatV2Spacing._();

  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double md = 12.0;
  static const double lg = 16.0;
  static const double xl = 20.0;
  static const double xxl = 24.0;
  static const double minTouchTarget = 44.0;
}

/// Hằng số chuyển động và helper mở Bottom Sheet đồng nhất cho Chat V2.
class ChatV2Motion {
  ChatV2Motion._();

  static const Duration fast = Duration(milliseconds: 150);
  static const Duration normal = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 300);

  static const Curve enter = Curves.easeOutCubic;
  static const Curve exit = Curves.easeInCubic;
  static const Curve spring = Curves.easeOutBack;
  static const Curve decelerate = Curves.decelerate;

  /// Mở Bottom Sheet đồng nhất màu nền và bo góc trên chuẩn Chat V2.
  static Future<T?> showChatV2ModalSheet<T>({
    required BuildContext context,
    required WidgetBuilder builder,
    bool isScrollControlled = false,
    bool useSafeArea = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: isScrollControlled,
      useSafeArea: useSafeArea,
      backgroundColor: ChatV2Colors.surface(isDark),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: builder,
    );
  }
}
