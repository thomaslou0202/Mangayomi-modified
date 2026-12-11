import 'package:collection/collection.dart';
import 'package:mangayomi/modules/manga/reader/image_view_vertical.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show DeviceGestureSettings;
import 'package:mangayomi/modules/manga/reader/utils/reader_motion.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/modules/manga/reader/u_chap_data_preload.dart';
import 'package:mangayomi/modules/manga/reader/widgets/transition_view_paged.dart';
import 'package:mangayomi/modules/manga/reader/widgets/transition_view_vertical.dart';
import 'package:mangayomi/modules/manga/reader/widgets/reader_page_states.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/utils/extensions/build_context_extensions.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/subsampling_scale_image_view.dart';
import 'package:mangayomi/modules/more/settings/reader/reader_screen.dart';
import 'package:mangayomi/modules/manga/reader/utils/spread_zoom_controller.dart';

/// Unified double page view for both paged and continuous reading modes.
///
/// This replaces both `DoubleColummView` and `DoubleColummVerticalView`
/// to eliminate code duplication (previously ~80% identical code).
class DoublePageView extends StatefulWidget {
  /// The two pages to display side by side.
  final List<UChapDataPreload?> pages;

  /// Callback when an image is long-pressed.
  final Function(UChapDataPreload data)? onLongPressData;

  /// Background color setting.
  final BackgroundColor backgroundColor;

  /// Callback for image load failure state.
  final Function(bool)? onFailedToLoadImage;

  /// Whether to use the paged mode (with zoom) or vertical mode.
  ///
  /// - `true`: Paged mode with pinch-to-zoom support
  /// - `false`: Vertical/Continuous mode (simple Column layout)
  final bool isPagedMode;

  /// Whether to add top padding for the first page (vertical mode only).
  final bool addTopPadding;

  /// The scroll direction of the parent PageView.
  final Axis scrollDirection;

  /// Callback when the zoom state changes.
  final Function(bool isZoomed)? onZoomChanged;

  /// Called with this view's zoom controller and true once it exists, then
  /// with false when the view is disposed.
  final void Function(SpreadZoomController controller, bool attached)?
  onControllerChanged;

  /// Callback when an image finishes loading with its dimensions.
  final void Function(int index, double width, double height)? onImageLoaded;

  /// Callback when a wide single page is loaded.
  final void Function(int index)? onWideSinglePageLoaded;

  const DoublePageView({
    super.key,
    required this.pages,
    required this.backgroundColor,
    this.onLongPressData,
    this.onFailedToLoadImage,
    this.isPagedMode = true,
    this.addTopPadding = true,
    this.scrollDirection = Axis.horizontal,
    this.onZoomChanged,
    this.onControllerChanged,
    this.onImageLoaded,
    this.onWideSinglePageLoaded,
  });

  /// Creates a paged mode double page view.
  const DoublePageView.paged({
    super.key,
    required this.pages,
    required this.backgroundColor,
    this.onLongPressData,
    this.onFailedToLoadImage,
    required this.scrollDirection,
    this.onZoomChanged,
    this.onControllerChanged,
    this.onImageLoaded,
    this.onWideSinglePageLoaded,
  }) : isPagedMode = true,
       addTopPadding = false;

  /// Creates a vertical/continuous mode double page view.
  const DoublePageView.vertical({
    super.key,
    required this.pages,
    required this.backgroundColor,
    this.onLongPressData,
    this.onFailedToLoadImage,
    this.addTopPadding = true,
  }) : isPagedMode = false,
       scrollDirection = Axis.vertical,
       onZoomChanged = null,
       onControllerChanged = null,
       onImageLoaded = null,
       onWideSinglePageLoaded = null;

  @override
  State<DoublePageView> createState() => _DoublePageViewState();
}

class _DoublePageViewState extends State<DoublePageView>
    with TickerProviderStateMixin {
  // Paged mode zoom: InteractiveViewer's matrix, wrapped so the reader can
  // drive it in scale/position terms, and the double-tap animation.
  final SpreadZoomController _zoom = SpreadZoomController();
  late final AnimationController _doubleTapController;
  Animation<Matrix4>? _doubleTapAnimation;
  bool _wasZoomed = false;
  int _pointers = 0;

  Duration _doubleTapAnimationDuration() => ReaderMotion.doubleTapZoom(
    settingsRepository.current.doubleTapAnimationSpeed,
  );

  void _onDoubleTapTick() {
    final animation = _doubleTapAnimation;
    if (animation != null) _zoom.transformation.value = animation.value;
  }

  // Two fingers on the spread count as zoomed so the reader stops the
  // PageView scrolling: InteractiveViewer only claims a pinch once the span
  // has changed by 18px, and on Android the PageView's drag takes a
  // horizontal pinch well before that. photo_view's recognizer claimed the
  // gesture as soon as a second finger moved.
  void _onTransformChanged() {
    final zoomed = _zoom.scale > 1.01 || _pointers > 1;
    if (zoomed == _wasZoomed) return;
    // setState rebuilds the gesture settings below for the new state.
    setState(() => _wasZoomed = zoomed);
    widget.onZoomChanged?.call(zoomed);
  }

  @override
  void initState() {
    super.initState();
    if (widget.isPagedMode) {
      _doubleTapController = AnimationController(vsync: this)
        ..addListener(_onDoubleTapTick);
      _zoom.transformation.addListener(_onTransformChanged);
      widget.onControllerChanged?.call(_zoom, true);
    }
  }

  @override
  void dispose() {
    if (widget.isPagedMode) {
      widget.onControllerChanged?.call(_zoom, false);
      _doubleTapController.dispose();
      _zoom.transformation.removeListener(_onTransformChanged);
      _zoom.dispose();
    }
    super.dispose();
  }

  /// Double tap zooms to 2x about the tapped point, or back out to fit.
  void _toggleScale(Offset tapPosition) {
    if (!widget.isPagedMode || !mounted) return;
    if (_doubleTapController.isAnimating) return;
    final end = _zoom.scale > 1.01
        ? Matrix4.identity()
        : _zoom.matrixZoomedAt(2.0, tapPosition);
    _doubleTapAnimation =
        Matrix4Tween(begin: _zoom.transformation.value, end: end).animate(
          CurvedAnimation(
            parent: _doubleTapController,
            curve: Curves.easeInOutQuad,
          ),
        );
    _doubleTapController
      ..duration = _doubleTapAnimationDuration()
      ..forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    // Check for transition pages
    if (_isTransitionPage()) {
      return _buildTransitionPage();
    }

    return widget.isPagedMode ? _buildPagedMode() : _buildVerticalMode();
  }

  bool _isTransitionPage() {
    return widget.pages.any((p) => p?.isTransitionPage ?? false);
  }

  Widget _buildTransitionPage() {
    final transitionPage = widget.pages.firstWhereOrNull(
      (p) => p?.isTransitionPage ?? false,
    );

    if (transitionPage == null) return const SizedBox.shrink();

    return widget.isPagedMode
        ? TransitionViewPaged(data: transitionPage)
        : TransitionViewVertical(data: transitionPage);
  }

  Widget _buildPagedMode() {
    return LayoutBuilder(
      builder: (context, constraints) {
        _zoom.viewport = constraints.biggest;
        final media = MediaQuery.of(context);
        return Listener(
          onPointerDown: (_) => _countPointer(1),
          onPointerUp: (_) => _countPointer(-1),
          onPointerCancel: (_) => _countPointer(-1),
          // At fit InteractiveViewer may only pinch: its recognizer, deeper
          // than the PageView's, claimed a fast swipe whose first move passed
          // both slops, and the page did not turn. An infinite pan slop
          // leaves it the 18px span change of a pinch. Its children get the
          // real settings back, or a swipe would count as a tap.
          child: MediaQuery(
            data: _wasZoomed
                ? media
                : media.copyWith(
                    gestureSettings: const DeviceGestureSettings(
                      touchSlop: double.infinity,
                    ),
                  ),
            child: InteractiveViewer(
              transformationController: _zoom.transformation,
              // Its default 0.8 let a pinch leave the spread smaller than fit.
              minScale: 1,
              maxScale: 8,
              // The reader handles the mouse wheel itself (Ctrl+wheel zooms,
              // the plain wheel turns the page or pans); an infinite factor
              // makes InteractiveViewer's own wheel zoom a no-op. Pinch is not
              // affected.
              scaleFactor: double.infinity,
              child: MediaQuery(
                data: media,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  // The child is the unzoomed spread, so this is a viewport point
                  // whenever the spread is at 1x, which is when it zooms in.
                  onDoubleTapDown: (details) =>
                      _toggleScale(details.localPosition),
                  onDoubleTap: () {},
                  child: Center(child: _buildPageRow()),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _countPointer(int delta) {
    _pointers = (_pointers + delta).clamp(0, 10);
    _onTransformChanged();
  }

  Widget _buildVerticalMode() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // Add top padding for first page
        if (widget.addTopPadding &&
            widget.pages.isNotEmpty &&
            widget.pages[0]?.index == 0)
          SizedBox(height: MediaQuery.of(context).padding.top),
        _buildPageRow(),
      ],
    );
  }

  Widget _buildPageRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final page in widget.pages)
          if (page != null)
            Flexible(
              key: ValueKey(
                'dp_page_${page.widgetKey(-1)}_${page.pageUrl?.url}',
              ),
              child: _buildPageImage(page),
            ),
      ],
    );
  }

  Widget _buildPageImage(UChapDataPreload pageData) {
    final l10n = l10nLocalizations(context)!;
    final onLongPress = widget.onLongPressData ?? (_) {};

    return ImageViewVertical(
      data: pageData,
      failedToLoadImage: (val) {
        widget.onFailedToLoadImage?.call(val);
      },
      onLongPressData: onLongPress,
      isHorizontal: true,
      onImageLoaded: (width, height) {
        pageData.loadedWidth = width;
        pageData.loadedHeight = height;
        final idx = pageData.index ?? 0;
        widget.onImageLoaded?.call(idx, width, height);
        if (width > height) {
          widget.onWideSinglePageLoaded?.call(idx);
        }
      },
      loadStateChanged: (state) {
        switch (state.loadState) {
          case LoadState.loading:
            return _buildLoadingState(state);
          case LoadState.completed:
            return _buildCompletedState(state);
          case LoadState.failed:
            return _buildFailedState(state, l10n);
        }
      },
    );
  }

  Widget _buildLoadingState(SubsamplingImageState state) {
    final loadingProgress = state.loadingProgress;
    final progress = loadingProgress?.expectedTotalBytes != null
        ? loadingProgress!.cumulativeBytesLoaded /
              loadingProgress.expectedTotalBytes!
        : 0.0;

    return Container(
      color: getBackgroundColor(widget.backgroundColor),
      height: context.height(0.8),
      child: ReaderPageLoading(progress: progress),
    );
  }

  Widget? _buildCompletedState(SubsamplingImageState state) {
    widget.onFailedToLoadImage?.call(false);
    return null; // Affiche l'image via MinSubsamplingImage
  }

  Widget _buildFailedState(SubsamplingImageState state, dynamic l10n) {
    widget.onFailedToLoadImage?.call(true);

    return Container(
      color: getBackgroundColor(widget.backgroundColor),
      height: context.height(0.8),
      child: ReaderPageError(
        onRetry: () {
          state.reLoadImage();
          widget.onFailedToLoadImage?.call(false);
        },
      ),
    );
  }
}
