import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

/// 仅让根导航器上的页面接入 Android 预测性返回手势。
///
/// 底栏分支使用嵌套 Navigator；若分支内页面也注册预测性返回监听，
/// 在根导航栈推入详情、播放器或图片查看器时，返回手势会同时弹出根页面
/// 和分支页面，直接跳过当前目录（或图片查看器下层目录）。嵌套导航器内的
/// 返回改由 GoRouter 的 popRoute 统一处理，保证只退一层。
class _RootPredictivePageTransitionsBuilder extends PageTransitionsBuilder {
  const _RootPredictivePageTransitionsBuilder();

  static const _predictive = PredictiveBackPageTransitionsBuilder();
  static const _fallback = FadeForwardsPageTransitionsBuilder();

  @override
  Duration get transitionDuration => _predictive.transitionDuration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final navigatorContext = route.navigator?.context;
    final nested =
        navigatorContext != null && ModalRoute.of(navigatorContext) != null;
    final builder = nested ? _fallback : _predictive;
    return builder.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}

/// 清透薄荷绿界面的语义色 token。
///
/// 页面通过 [StashTokens.of] 取色；未使用 [buildStashTheme] 的测试或深色
/// 沉浸页面会回退到对应亮度的默认 token，不会抛出异常。
@immutable
class StashTokens extends ThemeExtension<StashTokens> {
  const StashTokens({
    required this.background,
    required this.surface,
    required this.surfaceMuted,
    required this.surfaceStrong,
    required this.primary,
    required this.primaryDeep,
    required this.primaryContainer,
    required this.secondary,
    required this.progress,
    required this.danger,
    required this.text,
    required this.textSecondary,
    required this.textTertiary,
    required this.outline,
    required this.outlineSoft,
    required this.playerBackground,
    required this.onPlayer,
    required this.playerControl,
  });

  final Color background;
  final Color surface;
  final Color surfaceMuted;
  final Color surfaceStrong;
  final Color primary;
  final Color primaryDeep;
  final Color primaryContainer;
  final Color secondary;
  final Color progress;
  final Color danger;
  final Color text;
  final Color textSecondary;
  final Color textTertiary;
  final Color outline;
  final Color outlineSoft;
  final Color playerBackground;
  final Color onPlayer;
  final Color playerControl;

  static const light = StashTokens(
    background: Color(0xFFF4F6F4),
    surface: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFE9EFEC),
    surfaceStrong: Color(0xFFDCE5E1),
    primary: Color(0xFF1E6B5C),
    primaryDeep: Color(0xFF165246),
    primaryContainer: Color(0xFFDCEDE7),
    secondary: Color(0xFF3F7D6E),
    progress: Color(0xFF2F8B78),
    danger: Color(0xFFB2433D),
    text: Color(0xFF1B2421),
    textSecondary: Color(0xFF5D6B66),
    textTertiary: Color(0xFF65726D),
    outline: Color(0xFFC3CFC9),
    outlineSoft: Color(0xFFE0E8E4),
    playerBackground: Color(0xFF13211E),
    onPlayer: Color(0xFFF7FAF9),
    playerControl: Color(0x1FF7FAF9),
  );

  static const dark = StashTokens(
    background: Color(0xFF13211E),
    surface: Color(0xFF1C2C29),
    surfaceMuted: Color(0xFF223430),
    surfaceStrong: Color(0xFF2C403B),
    primary: Color(0xFF7FD1BD),
    primaryDeep: Color(0xFF5FB8A3),
    primaryContainer: Color(0xFF1E3B35),
    secondary: Color(0xFF8FC9BA),
    progress: Color(0xFF2F8B78),
    danger: Color(0xFFFF8A80),
    text: Color(0xFFF7FAF9),
    textSecondary: Color(0xB3F7FAF9),
    textTertiary: Color(0x80F7FAF9),
    outline: Color(0x3DF7FAF9),
    outlineSoft: Color(0x1FF7FAF9),
    playerBackground: Color(0xFF13211E),
    onPlayer: Color(0xFFF7FAF9),
    playerControl: Color(0x1FF7FAF9),
  );

  static StashTokens of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<StashTokens>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  StashTokens copyWith({
    Color? background,
    Color? surface,
    Color? surfaceMuted,
    Color? surfaceStrong,
    Color? primary,
    Color? primaryDeep,
    Color? primaryContainer,
    Color? secondary,
    Color? progress,
    Color? danger,
    Color? text,
    Color? textSecondary,
    Color? textTertiary,
    Color? outline,
    Color? outlineSoft,
    Color? playerBackground,
    Color? onPlayer,
    Color? playerControl,
  }) => StashTokens(
    background: background ?? this.background,
    surface: surface ?? this.surface,
    surfaceMuted: surfaceMuted ?? this.surfaceMuted,
    surfaceStrong: surfaceStrong ?? this.surfaceStrong,
    primary: primary ?? this.primary,
    primaryDeep: primaryDeep ?? this.primaryDeep,
    primaryContainer: primaryContainer ?? this.primaryContainer,
    secondary: secondary ?? this.secondary,
    progress: progress ?? this.progress,
    danger: danger ?? this.danger,
    text: text ?? this.text,
    textSecondary: textSecondary ?? this.textSecondary,
    textTertiary: textTertiary ?? this.textTertiary,
    outline: outline ?? this.outline,
    outlineSoft: outlineSoft ?? this.outlineSoft,
    playerBackground: playerBackground ?? this.playerBackground,
    onPlayer: onPlayer ?? this.onPlayer,
    playerControl: playerControl ?? this.playerControl,
  );

  @override
  StashTokens lerp(covariant StashTokens? other, double t) {
    if (other == null) return this;
    return StashTokens(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceMuted: Color.lerp(surfaceMuted, other.surfaceMuted, t)!,
      surfaceStrong: Color.lerp(surfaceStrong, other.surfaceStrong, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      primaryDeep: Color.lerp(primaryDeep, other.primaryDeep, t)!,
      primaryContainer: Color.lerp(
        primaryContainer,
        other.primaryContainer,
        t,
      )!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      progress: Color.lerp(progress, other.progress, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      text: Color.lerp(text, other.text, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      outline: Color.lerp(outline, other.outline, t)!,
      outlineSoft: Color.lerp(outlineSoft, other.outlineSoft, t)!,
      playerBackground: Color.lerp(
        playerBackground,
        other.playerBackground,
        t,
      )!,
      onPlayer: Color.lerp(onPlayer, other.onPlayer, t)!,
      playerControl: Color.lerp(playerControl, other.playerControl, t)!,
    );
  }
}

const _lBackground = Color(0xFFF4F6F4);
const _lSurface = Color(0xFFFFFFFF);
const _lSurfaceMuted = Color(0xFFE9EFEC);
const _lSurfaceStrong = Color(0xFFDCE5E1);
const _lPrimary = Color(0xFF1E6B5C);
const _lPrimaryContainer = Color(0xFFDCEDE7);
const _lProgress = Color(0xFF2F8B78);
const _lDanger = Color(0xFFB2433D);
const _lText = Color(0xFF1B2421);
const _lTextSecondary = Color(0xFF5D6B66);
const _lTextTertiary = Color(0xFF65726D);
const _lOutline = Color(0xFFC3CFC9);
const _lOutlineSoft = Color(0xFFE0E8E4);
const _dSurface = Color(0xFF1C2C29);
const _dProgress = Color(0xFF2F8B78);
const _dText = Color(0xFFF7FAF9);
const _dTextSecondary = Color(0xB3F7FAF9);
const _dOutlineSoft = Color(0x1FF7FAF9);
const _dPlayerBackground = Color(0xFF13211E);
const _dOnPlayer = Color(0xFFF7FAF9);

const _lightScheme = ColorScheme(
  brightness: Brightness.light,
  primary: Color(0xFF1E6B5C),
  onPrimary: Color(0xFFFFFFFF),
  primaryContainer: Color(0xFFDCEDE7),
  onPrimaryContainer: Color(0xFF123F36),
  secondary: Color(0xFF3F7D6E),
  onSecondary: Color(0xFFFFFFFF),
  secondaryContainer: Color(0xFFDCEDE7),
  onSecondaryContainer: Color(0xFF123F36),
  tertiary: Color(0xFF2F8B78),
  onTertiary: Color(0xFFFFFFFF),
  error: Color(0xFFB2433D),
  onError: Color(0xFFFFFFFF),
  surface: Color(0xFFFFFFFF),
  onSurface: Color(0xFF1B2421),
  surfaceContainerLowest: Color(0xFFFFFFFF),
  surfaceContainerLow: Color(0xFFF8FAF9),
  surfaceContainer: Color(0xFFF4F6F4),
  surfaceContainerHigh: Color(0xFFE9EFEC),
  surfaceContainerHighest: Color(0xFFDCE5E1),
  onSurfaceVariant: Color(0xFF5D6B66),
  outline: Color(0xFFC3CFC9),
  outlineVariant: Color(0xFFE0E8E4),
  shadow: Color(0xFF1B2421),
  scrim: Color(0xFF1B2421),
  inverseSurface: Color(0xFF1B2421),
  onInverseSurface: Color(0xFFF4F6F4),
  inversePrimary: Color(0xFF9AD3C3),
);

const _darkScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFF7FD1BD),
  onPrimary: Color(0xFF0E2A24),
  primaryContainer: Color(0xFF1E3B35),
  onPrimaryContainer: Color(0xFFCDEFE5),
  secondary: Color(0xFF8FC9BA),
  onSecondary: Color(0xFF0E2A24),
  secondaryContainer: Color(0xFF1E3B35),
  onSecondaryContainer: Color(0xFFCDEFE5),
  tertiary: Color(0xFF2F8B78),
  onTertiary: Color(0xFFFFFFFF),
  error: Color(0xFFFF8A80),
  onError: Color(0xFF3B0907),
  surface: Color(0xFF13211E),
  onSurface: Color(0xFFF7FAF9),
  surfaceContainerLowest: Color(0xFF0E1917),
  surfaceContainerLow: Color(0xFF172723),
  surfaceContainer: Color(0xFF1C2C29),
  surfaceContainerHigh: Color(0xFF223430),
  surfaceContainerHighest: Color(0xFF2C403B),
  onSurfaceVariant: Color(0xFFB3C7C1),
  outline: Color(0x3DF7FAF9),
  outlineVariant: Color(0x1FF7FAF9),
  shadow: Color(0xFF000000),
  scrim: Color(0xFF000000),
  inverseSurface: Color(0xFFF4F6F4),
  onInverseSurface: Color(0xFF1B2421),
  inversePrimary: Color(0xFF1E6B5C),
);

ThemeData buildStashTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: _lightScheme,
    scaffoldBackgroundColor: _lBackground,
    canvasColor: _lSurface,
    fontFamilyFallback: const ['Microsoft YaHei', 'sans-serif'],
    splashFactory: InkSparkle.splashFactory,
    extensions: const [StashTokens.light],
    appBarTheme: const AppBarTheme(
      backgroundColor: _lBackground,
      foregroundColor: _lText,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: _lText,
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.01,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 68,
      elevation: 0,
      backgroundColor: _lSurface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: _lPrimaryContainer,
      indicatorShape: const StadiumBorder(),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          color: states.contains(WidgetState.selected)
              ? _lPrimary
              : _lTextSecondary,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? _lPrimary
              : _lTextSecondary,
          size: 22,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: _lSurfaceMuted,
      hintStyle: const TextStyle(color: _lTextTertiary, fontSize: 14),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _lPrimary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _lDanger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _lDanger, width: 1.5),
      ),
      prefixIconColor: _lTextSecondary,
      suffixIconColor: _lTextSecondary,
      labelStyle: const TextStyle(color: _lTextSecondary),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        backgroundColor: _lPrimary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: _lSurfaceStrong,
        disabledForegroundColor: _lTextTertiary,
        shape: const StadiumBorder(),
        elevation: 0,
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 42),
        foregroundColor: _lText,
        backgroundColor: _lSurface,
        side: const BorderSide(color: _lOutline),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: _lPrimary,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: _lText),
    ),
    cardTheme: CardThemeData(
      color: _lSurface,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: _lOutlineSoft),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: _lSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      titleTextStyle: const TextStyle(
        color: _lText,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: const TextStyle(
        color: _lTextSecondary,
        fontSize: 14,
        height: 1.55,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: _lSurface,
      modalBackgroundColor: _lSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      showDragHandle: true,
      dragHandleColor: _lOutline,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: _lText,
      contentTextStyle: const TextStyle(color: _lBackground, fontSize: 14),
      actionTextColor: _lPrimaryContainer,
      behavior: SnackBarBehavior.floating,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(_lSurface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(4),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 6),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _lOutlineSoft),
          ),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: _lSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      textStyle: const TextStyle(color: _lText, fontSize: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: _lOutlineSoft),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: _lSurfaceMuted,
      selectedColor: _lPrimary,
      disabledColor: _lSurfaceMuted,
      showCheckmark: false,
      side: BorderSide.none,
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      elevation: 0,
      pressElevation: 0,
      labelStyle: const TextStyle(
        color: _lTextSecondary,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: const TextStyle(
        color: Colors.white,
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: const WidgetStatePropertyAll(BorderSide.none),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? _lSurface
              : Colors.transparent,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? _lPrimary
              : _lTextSecondary,
        ),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: _lProgress,
      inactiveTrackColor: _lSurfaceStrong,
      thumbColor: _lProgress,
      overlayColor: _lProgress.withValues(alpha: 0.12),
      trackHeight: 4,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: _lPrimary,
      linearTrackColor: _lSurfaceStrong,
      circularTrackColor: _lSurfaceStrong,
    ),
    dividerTheme: const DividerThemeData(
      color: _lOutlineSoft,
      thickness: 1,
      space: 1,
    ),
    dividerColor: _lOutlineSoft,
    listTileTheme: const ListTileThemeData(
      iconColor: _lTextSecondary,
      textColor: _lText,
      contentPadding: EdgeInsets.symmetric(horizontal: 14),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: _RootPredictivePageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.windows: ZoomPageTransitionsBuilder(),
        TargetPlatform.linux: ZoomPageTransitionsBuilder(),
      },
    ),
  );
}

/// 播放器与图片查看器使用的深色沉浸主题。
ThemeData buildStashDarkTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: _darkScheme,
    scaffoldBackgroundColor: _dPlayerBackground,
    canvasColor: _dPlayerBackground,
    fontFamilyFallback: const ['Microsoft YaHei', 'sans-serif'],
    extensions: const [StashTokens.dark],
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: _dOnPlayer,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: _dOnPlayer,
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
    ),
    iconTheme: const IconThemeData(color: _dOnPlayer),
    sliderTheme: SliderThemeData(
      activeTrackColor: _dProgress,
      inactiveTrackColor: Colors.white24,
      thumbColor: _dProgress,
      overlayColor: Colors.white.withValues(alpha: 0.12),
      trackHeight: 4,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: _dProgress,
      circularTrackColor: Colors.white24,
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: const Color(0xFF8ED9C5),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        backgroundColor: _dProgress,
        foregroundColor: Colors.white,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: _dSurface,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(
        color: _dText,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: TextStyle(color: _dTextSecondary, fontSize: 14),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: _dSurface,
      modalBackgroundColor: _dSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: _dSurface,
      contentTextStyle: const TextStyle(color: _dOnPlayer, fontSize: 14),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: _dSurface,
      surfaceTintColor: Colors.transparent,
      textStyle: const TextStyle(color: _dOnPlayer, fontSize: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: _dOutlineSoft),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: _dOutlineSoft,
      thickness: 1,
      space: 1,
    ),
    dividerColor: _dOutlineSoft,
  );
}
