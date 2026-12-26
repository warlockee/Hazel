// 榛子 Hazel 色板（方向 A · 暖榛，见 brand/palette.md）。手机版和桌面版的主题都从这里取色。
import 'package:flutter/material.dart';

abstract final class Brand {
  /// 壳：主色（深色模式），按钮、选中、进度条
  static const shell = Color(0xFFD08A3C);
  /// 深壳：浅色模式主色（白底上对比度够）
  static const shellDeep = Color(0xFF9A5B1E);
  /// 仁：强调色，收藏星、字幕开着
  static const kernel = Color(0xFFF0B56A);
  /// 夜：深色背景
  static const night = Color(0xFF16110D);
  /// 木：深色卡片 / 面板
  static const wood = Color(0xFF221A14);
  static const wood2 = Color(0xFF2B211A);
  static const wood3 = Color(0xFF342920);
  /// 线：深色分隔线
  static const line = Color(0xFF3A2E24);
  /// 纸：深色上的文字；浅色背景
  static const paper = Color(0xFFF3E9DC);
  static const paperHi = Color(0xFFFBF6EF);
  /// 灰褐：深色上的次要文字
  static const mute = Color(0xFFB9A792);
  /// 浅色模式文字
  static const ink = Color(0xFF2A1E14);
  static const inkMute = Color(0xFF6E5B48);
  /// 封面没加载出来时的底色
  static const coverBlank = Color(0xFF2A2018);

  /// 圆角只有三档：小标签 / 按钮、输入框、封面、列表项 / 面板、弹窗、菜单
  static const r1 = 4.0, r2 = 8.0, r3 = 12.0;

  /// 大标题的字：只用在页面标题、详情页片名、空页面那一句上；按钮、列表、播放控件不用。
  /// 宋体里没有的字（少见的繁体等）落到系统自带的宋体
  static TextStyle title(double size, Color color) => TextStyle(
        fontFamily: 'Hazel Serif', fontFamilyFallback: const ['Hazel Serif SC', 'Songti SC', 'SimSun', 'serif'],
        fontSize: size, height: 1.25, fontWeight: FontWeight.w500, color: color,
      );

  /// 片名：全 App 一个大小。比页面标题小一截——播放页上它压在画面上，大了抢戏，长片名还会占掉两大行
  static TextStyle film(Color color) => title(18, color);
}

/// Material 给每一档字都加了字距，是按 Roboto 配的；用在苹果的 SF、Windows 的 Segoe 和中文上，字就一个个散开了。全部归零
TextTheme _t(TextStyle s) => TextTheme(
      displayLarge: s, displayMedium: s, displaySmall: s, headlineLarge: s, headlineMedium: s, headlineSmall: s, titleLarge: s, titleMedium: s,
      titleSmall: s, bodyLarge: s, bodyMedium: s, bodySmall: s, labelLarge: s, labelMedium: s, labelSmall: s,
    );
final brandWords = _t(const TextStyle(letterSpacing: 0));

/// 实心按钮用中性色（深色界面里浅底深字，浅色界面里反过来），橙色留给进度、选中和收藏
FilledButtonThemeData brandFilled(Color on, Color bg) => FilledButtonThemeData(
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(brandShape),
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? on.withValues(alpha: 0.12) : on),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? on.withValues(alpha: 0.38) : bg),
        iconColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? on.withValues(alpha: 0.38) : bg),
        overlayColor: WidgetStatePropertyAll(bg.withValues(alpha: 0.10)),
      ),
    );
const brandShape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(Brand.r2)));
const _brandShapeStyle = ButtonStyle(shape: WidgetStatePropertyAll(brandShape));
/// 次要按钮：描边，字和边都是中性色
OutlinedButtonThemeData brandOutlined(Color on) => OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: brandShape, foregroundColor: on, side: BorderSide(color: on.withValues(alpha: 0.28))),
    );
const brandText = TextButtonThemeData(style: _brandShapeStyle);

ColorScheme brandScheme(bool dark) => dark
    ? ColorScheme.fromSeed(seedColor: Brand.shell, brightness: Brightness.dark).copyWith(
        primary: Brand.shell,
        onPrimary: const Color(0xFF1E1208),
        primaryContainer: const Color(0xFF5A3814),
        onPrimaryContainer: Brand.kernel,
        secondary: Brand.kernel,
        onSecondary: const Color(0xFF2A1A06),
        tertiary: Brand.kernel,
        surface: Brand.night,
        onSurface: Brand.paper,
        onSurfaceVariant: Brand.mute,
        surfaceContainerLowest: const Color(0xFF110D0A),
        surfaceContainerLow: Brand.wood,
        surfaceContainer: Brand.wood,
        surfaceContainerHigh: Brand.wood2,
        surfaceContainerHighest: Brand.wood3,
        outline: const Color(0xFF6B5A49),
        outlineVariant: Brand.line,
        surfaceTint: Colors.transparent,
      )
    : ColorScheme.fromSeed(seedColor: Brand.shell, brightness: Brightness.light).copyWith(
        primary: Brand.shellDeep,
        onPrimary: Colors.white,
        primaryContainer: const Color(0xFFF6DDBE),
        onPrimaryContainer: const Color(0xFF3B2208),
        secondary: const Color(0xFF8A5A22),
        surface: Brand.paperHi,
        onSurface: Brand.ink,
        onSurfaceVariant: Brand.inkMute,
        surfaceContainerLowest: Colors.white,
        surfaceContainerLow: const Color(0xFFF7EFE4),
        surfaceContainer: Brand.paper,
        surfaceContainerHigh: const Color(0xFFEEE2D2),
        surfaceContainerHighest: const Color(0xFFE7D9C6),
        outline: const Color(0xFF9C8873),
        outlineVariant: const Color(0xFFE0D2BF),
        surfaceTint: Colors.transparent,
      );
