import 'dart:async';

import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens external links and runs OAuth logins in the system browser.
///
/// This used to carry a Linux-only browser picker (browsers listed from
/// `.desktop` files and launched via `gtk-launch`, plus a loopback OAuth
/// server). Linux is not a supported target, so on Windows and Android every
/// entry point already fell through to the system default handler; the picker
/// was removed with it and only that shared path remains.
class ExternalBrowser {
  const ExternalBrowser._();

  /// Opens [url] with the system default handler.
  static Future<bool> open(String url) async {
    try {
      return await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }

  /// Runs an OAuth login with `flutter_web_auth_2` and returns the callback
  /// URI (the code is in its query).
  static Future<Uri?> openOAuth(
    String authUrl, {
    required String callbackUrlScheme,
    bool useWebview = true,
  }) async {
    return Uri.parse(
      await FlutterWebAuth2.authenticate(
        url: authUrl,
        callbackUrlScheme: callbackUrlScheme,
        options: FlutterWebAuth2Options(useWebview: useWebview),
      ),
    );
  }
}
