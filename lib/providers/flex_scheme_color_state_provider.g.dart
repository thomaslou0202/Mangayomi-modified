// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'flex_scheme_color_state_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Provides both the selected theme index and the resolved ShioriAccents.
///
/// Returns a tuple `(color, index)`:
/// - `color` -> the resolved ShioriAccents (light or dark variant),
///              depending on the current theme mode
/// - `index` -> the selected ShioriAccents index stored in Isar

@ProviderFor(FlexSchemeColorState)
final flexSchemeColorStateProvider = FlexSchemeColorStateProvider._();

/// Provides both the selected theme index and the resolved ShioriAccents.
///
/// Returns a tuple `(color, index)`:
/// - `color` -> the resolved ShioriAccents (light or dark variant),
///              depending on the current theme mode
/// - `index` -> the selected ShioriAccents index stored in Isar
final class FlexSchemeColorStateProvider
    extends $NotifierProvider<FlexSchemeColorState, (ShioriAccents, int)> {
  /// Provides both the selected theme index and the resolved ShioriAccents.
  ///
  /// Returns a tuple `(color, index)`:
  /// - `color` -> the resolved ShioriAccents (light or dark variant),
  ///              depending on the current theme mode
  /// - `index` -> the selected ShioriAccents index stored in Isar
  FlexSchemeColorStateProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'flexSchemeColorStateProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$flexSchemeColorStateHash();

  @$internal
  @override
  FlexSchemeColorState create() => FlexSchemeColorState();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue((ShioriAccents, int) value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<(ShioriAccents, int)>(value),
    );
  }
}

String _$flexSchemeColorStateHash() =>
    r'20ee753be6253871b04755305eefbf93fbf30d4f';

/// Provides both the selected theme index and the resolved ShioriAccents.
///
/// Returns a tuple `(color, index)`:
/// - `color` -> the resolved ShioriAccents (light or dark variant),
///              depending on the current theme mode
/// - `index` -> the selected ShioriAccents index stored in Isar

abstract class _$FlexSchemeColorState extends $Notifier<(ShioriAccents, int)> {
  (ShioriAccents, int) build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<(ShioriAccents, int), (ShioriAccents, int)>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<(ShioriAccents, int), (ShioriAccents, int)>,
              (ShioriAccents, int),
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
