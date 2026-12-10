import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import 'alphas.dart';
import 'components/tab_indicator.dart';
import 'page_transitions.dart';
import 'palettes.dart';
import 'tokens.dart';

/// Builds the app's theme for one brightness.
///
/// [colors] is the user's palette. With [tintSurfaces] off, the Shiori
/// default, it only drives the accent roles and every surface comes from
/// [ShioriNeutrals]; [blendLevel] then has nothing to blend and is ignored.
/// With it on, the neutral surfaces are tinted with the palette's primary,
/// [blendLevel] percent of the way (0 to 40).
///
/// Either way the theme carries [ShioriTokens], so `context.shiori` always
/// works. The font is set to [fontFamily] if provided, otherwise
/// [shioriFontFamily].
ThemeData buildShioriTheme({
  required Brightness brightness,
  required ShioriAccents colors,
  required bool tintSurfaces,
  required int blendLevel,
  required ShioriDensity density,
  bool pureBlack = false,
  String? fontFamily,
}) {
  final light = brightness == Brightness.light;
  final pure = !light && pureBlack;
  final neutrals = ShioriNeutrals.of(brightness, pureBlack: pure);
  var scheme = neutrals.applyTo(
    ColorScheme(
      brightness: brightness,
      primary: colors.primary,
      onPrimary: colors.onPrimary,
      primaryContainer: colors.primaryContainer,
      onPrimaryContainer: colors.onPrimaryContainer,
      secondary: colors.secondary,
      onSecondary: colors.onSecondary,
      secondaryContainer: colors.secondaryContainer,
      onSecondaryContainer: colors.onSecondaryContainer,
      tertiary: colors.tertiary,
      onTertiary: colors.onTertiary,
      tertiaryContainer: colors.tertiaryContainer,
      onTertiaryContainer: colors.onTertiaryContainer,
      error: colors.error,
      onError: colors.onError,
      errorContainer: colors.errorContainer,
      onErrorContainer: colors.onErrorContainer,
      surface: neutrals.ground,
      onSurface: neutrals.fg,
    ),
  );
  var ground = neutrals.ground;
  // Pure black means pure black: the stored level is left alone, so turning
  // pure black off brings the tint back.
  if (tintSurfaces && !pure && blendLevel > 0) {
    final tint = colors.primary.withValues(
      alpha: blendLevel.clamp(0, 40) / 100,
    );
    Color blend(Color c) => Color.alphaBlend(tint, c);
    ground = blend(ground);
    scheme = scheme.copyWith(
      surface: blend(scheme.surface),
      surfaceDim: blend(scheme.surfaceDim),
      surfaceBright: blend(scheme.surfaceBright),
      surfaceContainerLowest: blend(scheme.surfaceContainerLowest),
      surfaceContainerLow: blend(scheme.surfaceContainerLow),
      surfaceContainer: blend(scheme.surfaceContainer),
      surfaceContainerHigh: blend(scheme.surfaceContainerHigh),
      surfaceContainerHighest: blend(scheme.surfaceContainerHighest),
    );
  }
  return _withTokens(_material(scheme, ground, fontFamily), density);
}

/// Material's own components in Shiori's shapes: every dialog, sheet, card,
/// menu and field takes Shiori's radii without its screen being touched.
ThemeData _material(ColorScheme scheme, Color ground, String? fontFamily) {
  RoundedRectangleBorder rounded(double r) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
  final light = scheme.brightness == Brightness.light;
  final desktop = switch (defaultTargetPlatform) {
    TargetPlatform.windows ||
    TargetPlatform.linux ||
    TargetPlatform.macOS => true,
    _ => false,
  };
  OutlineInputBorder field(Color color, double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(ShioriShape.card),
    borderSide: BorderSide(color: color, width: width),
  );
  final sheetShape = const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(
      top: Radius.circular(ShioriShape.sheet),
    ),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: ground,
    canvasColor: scheme.surface,
    fontFamily: fontFamily ?? shioriFontFamily,
    visualDensity: desktop ? VisualDensity.compact : VisualDensity.standard,
    applyElevationOverlayColor: !light,
    appBarTheme: AppBarThemeData(
      // Transparent, so the bar is the screen's own ground under it.
      backgroundColor: ground.withValues(alpha: 0),
      foregroundColor: scheme.onSurface,
      elevation: 0,
      iconTheme: IconThemeData(color: scheme.onSurface),
      actionsIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      modalBackgroundColor: scheme.surfaceContainerLow,
      elevation: 1,
      modalElevation: 2,
      shape: sheetShape,
    ),
    cardTheme: CardThemeData(
      clipBehavior: Clip.antiAlias,
      shape: rounded(ShioriShape.card),
    ),
    // Material chips are filters and choices, which Shiori draws as pills.
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surface,
      shape: rounded(ShioriShape.pill),
      labelStyle: TextStyle(color: scheme.onSurfaceVariant),
      iconTheme: IconThemeData(size: 18, color: scheme.onSurfaceVariant),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      elevation: 6,
      shape: rounded(ShioriShape.sheet),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      elevation: 6,
      shape: rounded(ShioriShape.sheet),
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      elevation: 6,
      shape: rounded(ShioriShape.sheet),
    ),
    drawerTheme: DrawerThemeData(backgroundColor: scheme.surfaceContainerLow),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
      iconColor: scheme.onSurfaceVariant,
      prefixIconColor: scheme.onSurfaceVariant,
      suffixIconColor: scheme.onSurfaceVariant,
      border: field(scheme.outline, 1),
      enabledBorder: field(scheme.outline, 1),
      focusedBorder: field(scheme.primary, 2),
      errorBorder: field(scheme.error, 1),
      focusedErrorBorder: field(scheme.error, 2),
      disabledBorder: field(scheme.onSurface.withValues(alpha: 0.12), 1),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        shape: WidgetStatePropertyAll(rounded(ShioriShape.card)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      shape: rounded(ShioriShape.card),
      elevation: 3,
    ),
    snackBarTheme: SnackBarThemeData(
      elevation: 4,
      shape: rounded(ShioriShape.card),
      behavior: SnackBarBehavior.floating,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(ShioriShape.badge),
      ),
      textStyle: TextStyle(color: scheme.onInverseSurface),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: scheme.outline, width: 2),
      ),
    ),
    // An off switch still carries the palette, as it did before Shiori.
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.disabled)
            ? null
            : s.contains(WidgetState.selected)
            ? scheme.onPrimary
            : scheme.primary.withValues(alpha: 0.7),
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.disabled)
            ? null
            : s.contains(WidgetState.selected)
            ? scheme.primary
            : scheme.primary.withValues(alpha: 0.15),
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.disabled) || s.contains(WidgetState.selected)
            ? null
            : scheme.primary.withValues(alpha: 0.7),
      ),
    ),
    toggleButtonsTheme: ToggleButtonsThemeData(
      borderRadius: BorderRadius.circular(40),
      borderWidth: 2,
      color: scheme.primary,
      selectedColor: scheme.onPrimary,
      fillColor: scheme.primary,
      borderColor: scheme.outline,
      selectedBorderColor: scheme.outline,
    ),
  );
}

ThemeData _withTokens(ThemeData theme, ShioriDensity density) {
  final colors = ShioriColors.fromScheme(
    theme.colorScheme,
    ground: theme.scaffoldBackgroundColor,
  );
  final text = ShioriType.scaled(density.typeScale);
  return theme.copyWith(
    textTheme: _materialTextTheme(theme.textTheme, text),
    // App bars title a screen in the section size: the screen's own large
    // title, where it has one, is set in the content.
    // A rule between rows is a hairline, as everywhere Shiori draws one;
    // Material's default is a full-strength outline.
    dividerColor: colors.hairline,
    dividerTheme: DividerThemeData(color: colors.hairline, thickness: 0.5),
    appBarTheme: theme.appBarTheme.copyWith(
      titleTextStyle: text.section.copyWith(color: colors.fg),
    ),
    // A floating action is the screen's main one: the accent, as a primary
    // button, read on it with onAccent and round as a pill. Material's own
    // primary container drew it a darker shade than every other button.
    // Every page moves on Shiori's shared axis, the same on every platform,
    // so a screen opened from More moves as one opened from the library.
    // Pages move on Material's shared axis, as Mihon's do, everywhere but
    // Apple, which keeps Cupertino's and its edge swipe back.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: ShioriPageTransitionsBuilder(),
        TargetPlatform.fuchsia: ShioriPageTransitionsBuilder(),
        TargetPlatform.linux: ShioriPageTransitionsBuilder(),
        TargetPlatform.windows: ShioriPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: colors.accent,
      foregroundColor: colors.onAccent,
      extendedTextStyle: text.row.copyWith(fontWeight: FontWeight.w700),
      shape: const StadiumBorder(),
    ),
    // Tabs, the second level of switching under a segmented control: the
    // current one on a pill tinted with the accent and set in accent ink,
    // the rest muted, no rule across the width. The pill follows a swipe
    // between pages as the underline did.
    tabBarTheme: TabBarThemeData(
      labelColor: colors.accentInk,
      unselectedLabelColor: colors.fgMuted,
      labelStyle: text.row.copyWith(fontWeight: FontWeight.w700),
      unselectedLabelStyle: text.row.copyWith(fontWeight: FontWeight.w500),
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: Colors.transparent,
      // TabBar wraps each tab in an Expanded InkWell without a rectCallback,
      // so a non-transparent overlayColor would paint across the entire half-
      // or third-screen cell. Instead, suppress the full-cell highlight and
      // paint the press feedback via ShioriTabSplashFactory strictly inside
      // the indicator's pill bounds.
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      splashFactory: ShioriTabSplashFactory(
        color: colors.fg.withValues(alpha: Alphas.tint),
        height: 32 * density.typeScale,
      ),
      splashBorderRadius: BorderRadius.circular(ShioriShape.pill),
      indicator: ShioriTabIndicator(
        color: colors.accent.withValues(alpha: Alphas.accentTint),
        height: 32 * density.typeScale,
      ),
    ),
    // Rows, the bulk of every settings screen: a title in the body size, a
    // muted caption under it, icons that step back from the text.
    listTileTheme: ListTileThemeData(
      titleTextStyle: text.body.copyWith(
        color: colors.fg,
        fontWeight: FontWeight.w500,
        height: 1.3,
      ),
      subtitleTextStyle: text.meta.copyWith(color: colors.fgMuted),
      leadingAndTrailingTextStyle: text.meta.copyWith(color: colors.fgMuted),
      iconColor: colors.fgMuted,
      selectedColor: colors.accentInk,
      minTileHeight: density.rowHeight,
      contentPadding: const EdgeInsets.symmetric(horizontal: ShioriSpace.s16),
    ),
    extensions: [
      ...theme.extensions.values,
      ShioriTokens(color: colors, density: density),
    ],
  );
}

/// Material's text roles mapped onto Shiori's scale, so a widget that still
/// asks for `titleMedium` or `bodySmall` gets a Shiori size and weight. Only
/// size, weight, height and tracking move; colour stays the theme's.
TextTheme _materialTextTheme(TextTheme base, ShioriType t) {
  TextStyle? onto(TextStyle? style, TextStyle role, {FontWeight? weight}) =>
      style?.copyWith(
        fontSize: role.fontSize,
        fontWeight: weight ?? role.fontWeight,
        height: role.height,
        letterSpacing: role.letterSpacing,
      );
  return base.copyWith(
    headlineLarge: onto(base.headlineLarge, t.screenTitle),
    headlineMedium: onto(base.headlineMedium, t.screenTitle),
    headlineSmall: onto(base.headlineSmall, t.seriesTitle),
    titleLarge: onto(base.titleLarge, t.seriesTitle, weight: FontWeight.w700),
    titleMedium: onto(base.titleMedium, t.section, weight: FontWeight.w600),
    titleSmall: onto(base.titleSmall, t.row),
    bodyLarge: onto(base.bodyLarge, t.body),
    bodyMedium: onto(base.bodyMedium, t.row, weight: FontWeight.w400),
    bodySmall: onto(base.bodySmall, t.meta, weight: FontWeight.w400),
    labelLarge: onto(base.labelLarge, t.row, weight: FontWeight.w600),
    labelMedium: onto(base.labelMedium, t.meta),
    labelSmall: onto(base.labelSmall, t.badge, weight: FontWeight.w600),
  );
}
