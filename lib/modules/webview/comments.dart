import 'package:mangayomi/models/settings.dart';

export 'package:mangayomi/modules/webview/comments_focus_script.dart';

/// Where the Comments action goes for one title.
enum CommentsTarget { extensionPage, bangumi }

/// Picks the comments to open: the [source] the reader set first, the other
/// one when that cannot be used. The extension's page is unusable when it has
/// no web link (a local archive, or a source without one), and Bangumi when
/// there is no [title] to look up. Null when neither is possible.
CommentsTarget? pickCommentsTarget({
  required CommentsSource source,
  required String? extensionUrl,
  required String? title,
}) {
  final hasPage = extensionUrl != null;
  final hasTitle = title != null && title.trim().isNotEmpty;
  return switch (source) {
    CommentsSource.extension when hasPage => CommentsTarget.extensionPage,
    CommentsSource.bangumi when hasTitle => CommentsTarget.bangumi,
    _ when hasTitle => CommentsTarget.bangumi,
    _ when hasPage => CommentsTarget.extensionPage,
    _ => null,
  };
}

/// Resolve only normal website links; local archives never have web comments.
String? resolveCommentsPageUrl({
  required String? link,
  String? baseUrl,
  bool isLocalArchive = false,
}) {
  if (isLocalArchive || link == null || link.trim().isEmpty) return null;
  final relative = Uri.tryParse(link.trim());
  if (relative == null) return null;
  Uri? target;
  if (relative.hasScheme) {
    target = relative;
  } else {
    final base = Uri.tryParse(baseUrl?.trim() ?? '');
    if (base == null ||
        !['http', 'https'].contains(base.scheme) ||
        base.host.isEmpty) {
      return null;
    }
    target = base.resolveUri(relative);
  }
  if (!['http', 'https'].contains(target.scheme) ||
      target.host.isEmpty ||
      target.userInfo.isNotEmpty) {
    return null;
  }
  return target.toString();
}
