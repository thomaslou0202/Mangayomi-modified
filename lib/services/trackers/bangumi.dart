import 'dart:convert';

import 'package:http/http.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/oauth.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/models/track_search.dart';
import 'package:mangayomi/providers/track_providers.dart';
import 'package:mangayomi/services/external_browser.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'base_tracker.dart';
import 'expiring_oauth_tracker.dart';
import 'tracker_account.dart';

part 'bangumi.g.dart';

/// Bangumi (bgm.tv) subject type: `1` book (manga and novels), `2` anime.
int bangumiSubjectType(bool isBook) => isBook ? 1 : 2;

/// Bangumi collection type → mangayomi status.
/// `1` wish, `2` done, `3` doing, `4` on hold, `5` dropped.
TrackStatus fromBangumiStatus(int? type, bool isBook) => switch (type) {
  2 => TrackStatus.completed,
  3 => isBook ? TrackStatus.reading : TrackStatus.watching,
  4 => TrackStatus.onHold,
  5 => TrackStatus.dropped,
  _ => isBook ? TrackStatus.planToRead : TrackStatus.planToWatch,
};

/// Mangayomi status → Bangumi collection type. Bangumi has no re-read
/// state, so a re-read is "doing".
int toBangumiStatus(TrackStatus status) => switch (status) {
  TrackStatus.completed => 2,
  TrackStatus.reading ||
  TrackStatus.watching ||
  TrackStatus.reReading ||
  TrackStatus.reWatching => 3,
  TrackStatus.onHold => 4,
  TrackStatus.dropped => 5,
  TrackStatus.planToRead || TrackStatus.planToWatch => 1,
};

/// A v0 `Subject` as a search result.
TrackSearch bangumiTrackSearch(Map<String, dynamic> subject, int syncId) {
  final images = subject['images'] as Map<String, dynamic>?;
  final nameCn = subject['name_cn'] as String? ?? '';
  final eps = subject['total_episodes'] ?? subject['eps'];
  return TrackSearch(
    mediaId: subject['id'] as int,
    syncId: syncId,
    title: nameCn.isNotEmpty ? nameCn : subject['name'] as String? ?? '',
    summary: subject['summary'] as String? ?? '',
    totalChapter: eps is int && eps > 0 ? eps : null,
    coverUrl: images?['large'] as String? ?? '',
    score: ((subject['rating'] as Map<String, dynamic>?)?['score'] as num?)
        ?.toDouble(),
    startDate: subject['date'] as String? ?? '',
    publishingType: subject['platform'] as String? ?? '',
    trackingUrl: 'https://bgm.tv/subject/${subject['id']}',
  );
}

/// Copies a v0 `UserSubjectCollection` onto [track].
Track applyBangumiCollection(
  Map<String, dynamic> collection,
  Track track,
  bool isBook,
) {
  track.status = fromBangumiStatus(collection['type'] as int?, isBook);
  track.score = collection['rate'] as int? ?? 0;
  track.lastChapterRead = collection['ep_status'] as int? ?? 0;
  final subject = collection['subject'] as Map<String, dynamic>?;
  final eps = subject?['eps'];
  if (eps is int && eps > 0) track.totalChapter = eps;
  return track;
}

/// The anime episode ids to mark watched, and to clear, when progress moves
/// from [from] to [to]: Bangumi takes anime progress per episode, not as a
/// count. [mainEpisodeIds] are the subject's main episodes in order.
(List<int> watched, List<int> cleared) bangumiEpisodeChanges(
  List<int> mainEpisodeIds,
  int from,
  int to,
) {
  final n = mainEpisodeIds.length;
  final upTo = to.clamp(0, n);
  return (
    mainEpisodeIds.sublist(0, upTo),
    from > upTo ? mainEpisodeIds.sublist(upTo, from.clamp(upTo, n)) : <int>[],
  );
}

/// Where Bangumi's comments on a title are: the subject's comment box when
/// it is tracked there, otherwise a Bangumi search for [title] in the right
/// category (`1` books, `2` anime) so the reader picks the subject.
String bangumiCommentsUrl({
  int? subjectId,
  required String title,
  required bool isBook,
}) => subjectId != null && subjectId > 0
    ? 'https://bgm.tv/subject/$subjectId/comments'
    : 'https://bgm.tv/subject_search/${Uri.encodeComponent(title)}'
          '?cat=${bangumiSubjectType(isBook)}';

@riverpod
class Bangumi extends _$Bangumi
    with ExpiringOAuthTracker
    implements BaseTracker {
  final http = MClient.init();
  static const _oAuthUrl = 'https://bgm.tv/oauth';
  static const _apiUrl = 'https://api.bgm.tv/v0';

  // Register the app at https://bgm.tv/dev/app with this callback URL, then
  // fill in its App ID and App Secret.
  static const _redirectUri = 'mangayomi://bangumi';
  static const _clientId = 'BANGUMI_APP_ID';
  static const _clientSecret = 'BANGUMI_APP_SECRET';

  /// Bangumi rejects API calls without a descriptive User-Agent.
  static const _userAgent =
      'Mangayomi-modified (https://github.com/thomaslou0202/Mangayomi-modified)';

  @override
  void build({
    required int syncId,
    required ItemType? itemType,
    required dynamic widgetRef,
  }) {}

  /// Manga and novels are both Bangumi books.
  bool _isBook(bool isManga) => isManga || itemType == ItemType.novel;

  Future<bool?> login() async {
    final loginUrl = Uri.parse('$_oAuthUrl/authorize').replace(
      queryParameters: {
        'client_id': _clientId,
        'response_type': 'code',
        'redirect_uri': _redirectUri,
      },
    );
    try {
      final uri = await ExternalBrowser.openOAuth(
        loginUrl.toString(),
        callbackUrlScheme: 'mangayomi',
      );
      final code = uri?.queryParameters['code'];
      if (code == null) return null;
      final oAuth = await _token({
        'grant_type': 'authorization_code',
        'code': code,
      });
      if (oAuth == null) return false;
      _saveOAuth(await _getAccount(oAuth.accessToken!), oAuth);
      return true;
    } catch (error, stackTrace) {
      recordError(error, stack: stackTrace, source: 'bangumi');
      return false;
    }
  }

  Future<OAuth?> _token(Map<String, String> grant) async {
    final response = await http.post(
      Uri.parse('$_oAuthUrl/access_token'),
      headers: {'User-Agent': _userAgent},
      body: {
        ...grant,
        'client_id': _clientId,
        'client_secret': _clientSecret,
        'redirect_uri': _redirectUri,
      },
    );
    if (response.statusCode != 200) return null;
    return buildExpiringOAuth(
      jsonDecode(response.body) as Map<String, dynamic>,
      _clientId,
    );
  }

  @override
  String get trackerName => 'Bangumi';

  @override
  Future<OAuth?> refreshOAuth(OAuth expired) => _token({
    'grant_type': 'refresh_token',
    'refresh_token': expired.refreshToken ?? '',
  });

  @override
  Future<void> saveRefreshedOAuth(OAuth oAuth) async =>
      _saveOAuth(await _getAccount(oAuth.accessToken!), oAuth);

  void _saveOAuth(TrackerAccount user, OAuth oAuth) {
    widgetRef
        .read(tracksProvider(syncId: syncId).notifier)
        .login(
          TrackPreference(
            syncId: syncId,
            username: user.id,
            displayName: user.name,
            avatarUrl: user.avatarUrl,
            prefs: '',
            oAuth: jsonEncode(oAuth.toJson()),
          ),
        );
  }

  Future<TrackerAccount> _getAccount(String accessToken) async {
    final response = await _get(Uri.parse('$_apiUrl/me'), accessToken);
    return bangumiAccount(jsonDecode(response.body) as Map<String, dynamic>);
  }

  Map<String, String> _headers(String accessToken) => {
    'Authorization': 'Bearer $accessToken',
    'User-Agent': _userAgent,
    'Content-Type': 'application/json',
  };

  Future<Response> _get(Uri url, String accessToken) =>
      http.get(url, headers: _headers(accessToken));

  Future<void> _send(String method, String path, Object body) async {
    final response = await http.send(
      Request(method, Uri.parse('$_apiUrl$path'))
        ..headers.addAll(_headers(await getAccessToken()))
        ..body = jsonEncode(body),
    );
    if (response.statusCode >= 300) {
      final text = await response.stream.bytesToString();
      AppLogger.log(
        'Bangumi $method $path failed (${response.statusCode}): $text',
        logLevel: LogLevel.error,
      );
      throw Exception('Bangumi update failed: ${response.statusCode}');
    }
  }

  @override
  Future<List<TrackSearch>> search(String query, bool isManga) async {
    final response = await http.post(
      Uri.parse('$_apiUrl/search/subjects')
          .replace(queryParameters: {'limit': '20'}),
      headers: _headers(await getAccessToken()),
      body: jsonEncode({
        'keyword': query.trim(),
        'filter': {
          'type': [bangumiSubjectType(_isBook(isManga))],
        },
      }),
    );
    return _subjects(response);
  }

  List<TrackSearch> _subjects(Response response) {
    final data = (jsonDecode(response.body) as Map<String, dynamic>)['data'];
    return [
      for (final s in data as List? ?? const [])
        bangumiTrackSearch(s as Map<String, dynamic>, syncId),
    ];
  }

  @override
  Future<List<TrackSearch>> fetchGeneralData({
    bool isManga = true,
    String rankingType = 'heat',
  }) async {
    final response = await http.post(
      Uri.parse('$_apiUrl/search/subjects')
          .replace(queryParameters: {'limit': '15'}),
      headers: _headers(await getAccessToken()),
      body: jsonEncode({
        'keyword': '',
        'sort': rankingType,
        'filter': {
          'type': [bangumiSubjectType(_isBook(isManga))],
        },
      }),
    );
    return _subjects(response);
  }

  @override
  Future<List<TrackSearch>> fetchUserData({bool isManga = true}) async {
    final isBook = _isBook(isManga);
    final response = await _get(
      Uri.parse('$_apiUrl/users/$_username/collections').replace(
        queryParameters: {
          'subject_type': '${bangumiSubjectType(isBook)}',
          'type': '3',
          'limit': '50',
        },
      ),
      await getAccessToken(),
    );
    final data = (jsonDecode(response.body) as Map<String, dynamic>)['data'];
    return [
      for (final c in data as List? ?? const [])
        bangumiTrackSearch(c['subject'] as Map<String, dynamic>, syncId)
          ..lastChapterRead = c['ep_status'] as int?
          ..status = fromBangumiStatus(c['type'] as int?, isBook).name,
    ];
  }

  String get _username =>
      widgetRef.read(tracksProvider(syncId: syncId))!.username!;

  @override
  Future<Track?> findLibItem(Track track, bool isManga) async {
    final response = await _get(
      Uri.parse('$_apiUrl/users/$_username/collections/${track.mediaId}'),
      await getAccessToken(),
    );
    if (response.statusCode == 404) return update(track, isManga);
    return applyBangumiCollection(
      jsonDecode(response.body) as Map<String, dynamic>,
      track,
      _isBook(isManga),
    );
  }

  @override
  Future<Track> update(Track track, bool isManga) async {
    final isBook = _isBook(isManga);
    final progress = track.lastChapterRead ?? 0;
    final previous = isBook ? 0 : await _watchedCount(track.mediaId!);
    await _send('POST', '/users/-/collections/${track.mediaId}', {
      'type': toBangumiStatus(track.status),
      'rate': (track.score ?? 0).clamp(0, 10),
      if (isBook) 'ep_status': progress,
    });
    if (!isBook && progress != previous) {
      final (watched, cleared) = bangumiEpisodeChanges(
        await _mainEpisodeIds(track.mediaId!),
        previous,
        progress,
      );
      final path = '/users/-/collections/${track.mediaId}/episodes';
      if (watched.isNotEmpty) {
        await _send('PATCH', path, {'episode_id': watched, 'type': 2});
      }
      if (cleared.isNotEmpty) {
        await _send('PATCH', path, {'episode_id': cleared, 'type': 0});
      }
    }
    return track;
  }

  /// The anime's watched episode count as Bangumi has it, 0 if uncollected.
  Future<int> _watchedCount(int subjectId) async {
    final response = await _get(
      Uri.parse('$_apiUrl/users/$_username/collections/$subjectId'),
      await getAccessToken(),
    );
    if (response.statusCode != 200) return 0;
    return (jsonDecode(response.body) as Map<String, dynamic>)['ep_status']
            as int? ??
        0;
  }

  Future<List<int>> _mainEpisodeIds(int subjectId) async {
    final ids = <int>[];
    final accessToken = await getAccessToken();
    while (true) {
      final response = await _get(
        Uri.parse('$_apiUrl/episodes').replace(
          queryParameters: {
            'subject_id': '$subjectId',
            'type': '0',
            'limit': '200',
            'offset': '${ids.length}',
          },
        ),
        accessToken,
      );
      final page = jsonDecode(response.body) as Map<String, dynamic>;
      final data = page['data'] as List? ?? const [];
      ids.addAll(data.map((e) => e['id'] as int));
      if (data.isEmpty || ids.length >= (page['total'] as int? ?? 0)) {
        return ids;
      }
    }
  }

  @override
  List<TrackStatus> statusList(bool isManga) => _isBook(isManga)
      ? [
          TrackStatus.reading,
          TrackStatus.completed,
          TrackStatus.onHold,
          TrackStatus.dropped,
          TrackStatus.planToRead,
        ]
      : [
          TrackStatus.watching,
          TrackStatus.completed,
          TrackStatus.onHold,
          TrackStatus.dropped,
          TrackStatus.planToWatch,
        ];

  @override
  String displayScore(int score) => score.toString();

  @override
  (int, int) getScoreValue() => (10, 1);

  @override
  Future<bool> checkRefresh() async {
    try {
      await getAccessToken(bypass: true);
      return true;
    } catch (e) {
      AppLogger.log(
        'Failed to refresh Bangumi token: $e',
        logLevel: LogLevel.error,
      );
      return false;
    } finally {
      widgetRef
          .read(tracksProvider(syncId: syncId).notifier)
          .setRefreshing(false);
    }
  }
}
