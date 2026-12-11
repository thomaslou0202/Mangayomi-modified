import 'package:mangayomi/modules/webview/comments.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shiori/shiori.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/modules/more/settings/general/providers/general_state_provider.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/utils/constant.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:share_plus/share_plus.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:mangayomi/utils/share.dart';

class MangaWebView extends ConsumerStatefulWidget {
  final String url;
  final String title;
  final bool focusComments;

  /// Opened in place of [url] when that page shows no comment section.
  final String? commentsFallbackUrl;
  const MangaWebView({
    super.key,
    required this.url,
    required this.title,
    this.focusComments = false,
    this.commentsFallbackUrl,
  });

  @override
  ConsumerState<MangaWebView> createState() => _MangaWebViewState();
}

class _MangaWebViewState extends ConsumerState<MangaWebView> {
  MyInAppBrowser? browser;
  double _progress = 0;
  bool isNotWebviewWindow = false;
  bool _initialized = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    if (Platform.isWindows) {
      _runWebViewDesktop();
    } else {
      setState(() {
        isNotWebviewWindow = true;
      });
    }
  }

  @override
  void dispose() {
    _closeBrowser();
    super.dispose();
  }

  bool _browserClosed = false;

  /// Closes and disposes the Windows in-app browser at most once. It can be
  /// asked to close from three places for one teardown (the in-app close
  /// button, the native window's own close via onExit, and dispose()) —
  /// disposing twice crashes with "used after being disposed".
  void _closeBrowser() {
    if (_browserClosed) return;
    _browserClosed = true;
    if (browser != null && browser!.isOpened()) {
      browser!.close();
    }
    browser?.dispose();
  }

  Future<void> _runWebViewDesktop() async {
    String? ua = ref.watch(userAgentStateProvider);
    if (ua == defaultUserAgent) {
      ua = null;
    }
    browser = MyInAppBrowser(
      context: context,
      onPageLoaded: _focusComments,
      controller: (controller) {
        _webViewController = controller;
      },
      onProgress: (progress) async {
        final canGoback = await _webViewController?.canGoBack();
        final canGoForward = await _webViewController?.canGoForward();
        final title = await _webViewController?.getTitle();
        final url = await _webViewController?.getUrl();
        if (mounted) {
          setState(() {
            _progress = progress / 100;
            _url = url.toString();
            _title = title!;
            _canGoback = canGoback ?? false;
            _canGoForward = canGoForward ?? false;
          });
        }
      },
      onExitCallback: () {
        // The native window has already torn itself down; mark it closed so
        // dispose() and the in-app close button don't try to close/dispose
        // it again, then pop this route once.
        _browserClosed = true;
        if (mounted) Navigator.pop(context);
      },
    );
    await browser!.openUrlRequest(
      urlRequest: URLRequest(url: WebUri(widget.url)),
      settings: InAppBrowserClassSettings(
        browserSettings: InAppBrowserSettings(
          presentationStyle: ModalPresentationStyle.POPOVER,
        ),
        webViewSettings: InAppWebViewSettings(
          isInspectable: kDebugMode,
          useShouldOverrideUrlLoading: true,
          userAgent: ua,
        ),
      ),
    );
  }

  Future<void> _focusComments(InAppWebViewController controller) async {
    if (!widget.focusComments || !mounted) return;
    try {
      await controller.evaluateJavascript(
        source: commentsFocusScript(widget.url),
      );
    } catch (_) {
      // A navigating/closed page can reject JavaScript; keep the website usable.
    }
    unawaited(_fallBackWithoutComments(controller));
  }

  bool _fallbackChecked = false;

  /// The source's page had no comment section: go to [commentsFallbackUrl]
  /// instead. Checked once, on the source page itself, and only if the reader
  /// has not started using that page.
  Future<void> _fallBackWithoutComments(
    InAppWebViewController controller,
  ) async {
    final fallback = widget.commentsFallbackUrl;
    if (fallback == null || _fallbackChecked) return;
    _fallbackChecked = true;
    await Future.delayed(const Duration(seconds: 8));
    if (!mounted) return;
    try {
      String page(Uri? u) =>
          '${u?.host}${u?.path.replaceAll(RegExp(r'/+$'), '')}';
      if (page(await controller.getUrl()) != page(Uri.tryParse(widget.url))) {
        return;
      }
      final state = await controller.evaluateJavascript(
        source: commentsStateScript,
      );
      if ((state ?? '').toString().isNotEmpty || !mounted) return;
      await controller.loadUrl(urlRequest: URLRequest(url: WebUri(fallback)));
    } catch (_) {
      // The page went away while waiting; there is nothing to replace.
    }
  }

  InAppWebViewController? _webViewController;
  late String _url = widget.url;
  late String _title = widget.title;
  bool _canGoback = false;
  bool _canGoForward = false;
  @override
  Widget build(BuildContext context) {
    final l10n = l10nLocalizations(context);
    return Material(
      child: SafeArea(
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) async {
            if (didPop) return;
            final canGoback = await _webViewController?.canGoBack();
            if (canGoback ?? false) {
              _webViewController?.goBack();
            } else if (context.mounted) {
              context.pop();
            }
          },
          child: Column(
            children: [
              SizedBox(
                height: AppBar().preferredSize.height,
                child: Row(
                  children: [
                    Expanded(
                      child: ListTile(
                        dense: true,
                        subtitle: Text(
                          _url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.shiori.caption,
                        ),
                        title: Text(
                          _title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.shiori.text.row.copyWith(
                            color: context.shiori.color.fg,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        leading: IconButton(
                          tooltip: MaterialLocalizations.of(context)
                              .closeButtonTooltip,
                          onPressed: () {
                            if (Platform.isWindows) {
                              _closeBrowser();
                            }
                            Navigator.pop(context);
                          },
                          icon: const Icon(Symbols.close_rounded, fill: 1),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: MaterialLocalizations.of(context)
                          .backButtonTooltip,
                      icon: Icon(
                        Symbols.arrow_back_rounded,
                        fill: 1,
                        color: _canGoback
                            ? null
                            : context.shiori.color.fg.withValues(
                                alpha: Alphas.disabled,
                              ),
                      ),
                      onPressed: _canGoback
                          ? () => _webViewController?.goBack()
                          : null,
                    ),
                    IconButton(
                      tooltip: context.l10n.go_forward,
                      icon: Icon(
                        Symbols.arrow_forward_rounded,
                        fill: 1,
                        color: _canGoForward
                            ? null
                            : context.shiori.color.fg.withValues(
                                alpha: Alphas.disabled,
                              ),
                      ),
                      onPressed: _canGoForward
                          ? () => _webViewController?.goForward()
                          : null,
                    ),
                    ShioriMenuButton(
                      tooltip: MaterialLocalizations.of(context)
                          .moreButtonTooltip,
                      items: [
                        ShioriMenuItem(
                          label: l10n!.refresh,
                          icon: Symbols.refresh_rounded,
                          onSelected: () => _webViewController?.reload(),
                        ),
                        ShioriMenuItem(
                          label: l10n.share,
                          icon: Symbols.share_rounded,
                          onSelected: () {
                            final box =
                                context.findRenderObject() as RenderBox?;
                            shareOrCopy(
                              ShareParams(
                                text: _url,
                                sharePositionOrigin:
                                    box!.localToGlobal(Offset.zero) & box.size,
                              ),
                            );
                          },
                        ),
                        ShioriMenuItem(
                          label: l10n.open_in_browser,
                          icon: Symbols.open_in_browser_rounded,
                          onSelected: () => InAppBrowser.openWithSystemBrowser(
                            url: WebUri(_url),
                          ),
                        ),
                        null,
                        ShioriMenuItem(
                          label: l10n.clear_cookie,
                          icon: Symbols.cookie_rounded,
                          destructive: true,
                          onSelected: () {
                            CookieManager.instance().deleteAllCookies();
                            MClient.deleteAllCookies(_url);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              _progress < 1.0
                  ? ShioriProgressBar(value: _progress, height: 2)
                  : Container(),
              if (isNotWebviewWindow)
                Expanded(
                  // Android's WebView drives its own d-pad focus once it
                  // has focus, but nothing here ever gave it any, so on a
                  // TV the remote could not reach into the page at all.
                  // That matters most for a Cloudflare challenge, which
                  // is the whole reason this screen exists. Autofocus it
                  // on TV so the keys land in the page rather than the
                  // toolbar.
                  child: Focus(
                    autofocus: isTv,
                    child: InAppWebView(
                      webViewEnvironment: webViewEnvironment,
                      onWebViewCreated: (controller) async {
                        _webViewController = controller;
                      },
                      onLoadStart: (controller, url) async {
                        setState(() {
                          _url = url.toString();
                        });
                      },
                      shouldOverrideUrlLoading:
                          (controller, navigationAction) async {
                            var uri = navigationAction.request.url!;
                            if (![
                              "http",
                              "https",
                              "file",
                              "chrome",
                              "data",
                              "javascript",
                              "about",
                            ].contains(uri.scheme)) {
                              if (await canLaunchUrl(uri)) {
                                await launchUrl(uri);
                                return NavigationActionPolicy.CANCEL;
                              }
                            }
                            return NavigationActionPolicy.ALLOW;
                          },
                      onLoadStop: (controller, url) async {
                        if (mounted) {
                          setState(() {
                            _url = url.toString();
                          });
                        }
                        await _focusComments(controller);
                      },
                      onProgressChanged: (controller, progress) async {
                        if (mounted) {
                          setState(() {
                            _progress = progress / 100;
                          });
                        }
                      },
                      onUpdateVisitedHistory:
                          (controller, url, isReload) async {
                            final ua =
                                await controller.evaluateJavascript(
                                  source: "navigator.userAgent",
                                ) ??
                                "";
                            await MClient.setCookie(
                              url.toString(),
                              ua,
                              controller,
                            );
                            final canGoback = await controller.canGoBack();
                            final canGoForward = await controller
                                .canGoForward();
                            final title = await controller.getTitle();
                            if (mounted) {
                              setState(() {
                                _url = url.toString();
                                _title = title!;
                                _canGoback = canGoback;
                                _canGoForward = canGoForward;
                              });
                            }
                          },
                      initialUrlRequest: URLRequest(url: WebUri(widget.url)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class MyInAppBrowser extends InAppBrowser {
  BuildContext context;
  void Function(InAppWebViewController) controller;
  void Function(int) onProgress;
  void Function() onExitCallback;
  final Future<void> Function(InAppWebViewController)? onPageLoaded;
  MyInAppBrowser({
    required this.context,
    required this.controller,
    required this.onProgress,
    required this.onExitCallback,
    this.onPageLoaded,
  }) : super(webViewEnvironment: webViewEnvironment);

  @override
  Future onBrowserCreated() async {
    controller.call(webViewController!);
  }

  @override
  void onProgressChanged(progress) {
    onProgress.call(progress);
  }

  @override
  void onExit() {
    onExitCallback.call();
  }

  @override
  void onLoadStop(url) async {
    if (webViewController != null) {
      final ua =
          await webViewController!.evaluateJavascript(
            source: "navigator.userAgent",
          ) ??
          "";
      await MClient.setCookie(url.toString(), ua, webViewController);
      await onPageLoaded?.call(webViewController!);
    }
  }

  @override
  Future<NavigationActionPolicy> shouldOverrideUrlLoading(
    navigationAction,
  ) async {
    var uri = navigationAction.request.url!;
    if (![
      "http",
      "https",
      "file",
      "chrome",
      "data",
      "javascript",
      "about",
    ].contains(uri.scheme)) {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
        return NavigationActionPolicy.CANCEL;
      }
    }
    return NavigationActionPolicy.ALLOW;
  }
}
