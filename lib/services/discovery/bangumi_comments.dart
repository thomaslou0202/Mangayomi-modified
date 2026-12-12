import 'dart:async';
import 'dart:convert';

import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/services/discovery/title_match.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/utils/constant.dart';

/// Comments for a title from Bangumi (bgm.tv), for when the extension's own
/// page has none or the reader prefers Bangumi's.
///
/// Only a public, unauthenticated search is made; the comments themselves are
/// read on Bangumi's own page in the web view, so nothing is posted or scraped.
const String _bangumiSearchEndpoint = 'https://api.bgm.tv/v0/search/subjects';
const Duration _bangumiTimeout = Duration(seconds: 15);

/// Bangumi subject types: books (manga and novels) are 1, anime is 2.
int bangumiSubjectType(ItemType itemType) => itemType == ItemType.anime ? 2 : 1;

/// The page listing every comment on a Bangumi subject.
String bangumiCommentsUrl(int subjectId) =>
    'https://bgm.tv/subject/$subjectId/comments';

/// The subject in a Bangumi search response that best matches [title].
///
/// Bangumi's names are mostly Japanese and Simplified Chinese with no spaces,
/// so the token match in [bestTitleMatch] rarely scores a Traditional Chinese
/// library title; then Bangumi's own relevance order decides, which does put
/// the series itself ahead of its art books and anthologies. Null when the
/// response holds no subject at all.
int? bangumiSubjectIdFrom(Object? response, String title) {
  if (response is! Map) return null;
  final data = response['data'];
  if (data is! List) return null;
  final subjects = <({int id, List<String> names})>[];
  for (final entry in data) {
    if (entry is! Map) continue;
    final id = entry['id'];
    if (id is! int || id <= 0) continue;
    subjects.add((
      id: id,
      names: [
        for (final key in const ['name_cn', 'name'])
          if (entry[key] is String && (entry[key] as String).isNotEmpty)
            entry[key] as String,
      ],
    ));
  }
  if (subjects.isEmpty) return null;
  final best = bestTitleMatch(title, [for (final s in subjects) s.names]);
  return subjects[best ?? 0].id;
}

/// Finds [title] on Bangumi and returns its comments page, or null when
/// Bangumi has no such subject. Throws when Bangumi cannot be reached, so the
/// caller can tell "not found" apart from "offline".
Future<String?> findBangumiCommentsUrl({
  required String title,
  required ItemType itemType,
}) async {
  final keyword = title.trim();
  if (keyword.isEmpty) return null;
  final client = MClient.plain();
  try {
    final res = await client
        .post(
          Uri.parse(_bangumiSearchEndpoint)
              .replace(queryParameters: const {'limit': '10'}),
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            // Bangumi's API turns away requests without a User-Agent.
            'User-Agent': metadataApiUserAgent,
          },
          body: jsonEncode({
            'keyword': keyword,
            'filter': {
              'type': [bangumiSubjectType(itemType)],
            },
          }),
        )
        .timeout(_bangumiTimeout);
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) {
      throw Exception('Bangumi answered HTTP ${res.statusCode}');
    }
    final id = bangumiSubjectIdFrom(
      jsonDecode(utf8.decode(res.bodyBytes)),
      keyword,
    );
    return id == null ? null : bangumiCommentsUrl(id);
  } finally {
    client.close();
  }
}
