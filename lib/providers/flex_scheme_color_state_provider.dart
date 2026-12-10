import 'package:mangayomi/providers/theme_mode_state_provider.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
part 'flex_scheme_color_state_provider.g.dart';

/// Provides both the selected theme index and the resolved ShioriAccents.
///
/// Returns a tuple `(color, index)`:
/// - `color` -> the resolved ShioriAccents (light or dark variant),
///              depending on the current theme mode
/// - `index` -> the selected ShioriAccents index stored in Isar
@riverpod
class FlexSchemeColorState extends _$FlexSchemeColorState {
  @override
  (ShioriAccents color, int index) build() {
    final index = settingsRepository.current.flexSchemeColorIndex!;
    final color = ref.read(themeModeStateProvider)
        ? ThemeAA.schemes[index].dark
        : ThemeAA.schemes[index].light;
    return (color, index);
  }

  void setTheme(ShioriAccents color, int index) {
    state = (color, index);
    settingsRepository.update((s) => s.flexSchemeColorIndex = index);
  }
}

class ThemeAA {
  static final List<ShioriPalette> schemes = shioriPalettes;
}
