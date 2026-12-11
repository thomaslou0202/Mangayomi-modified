import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/services/trackers/bangumi.dart';
import 'package:mangayomi/services/trackers/tracker_account.dart';

void main() {
  group('Bangumi status', () {
    test('every collection type maps to a status and back', () {
      for (final isBook in [true, false]) {
        for (final type in [1, 2, 3, 4, 5]) {
          expect(toBangumiStatus(fromBangumiStatus(type, isBook)), type);
        }
      }
    });

    test('"doing" follows the media', () {
      expect(fromBangumiStatus(3, true), TrackStatus.reading);
      expect(fromBangumiStatus(3, false), TrackStatus.watching);
      expect(fromBangumiStatus(1, true), TrackStatus.planToRead);
      expect(fromBangumiStatus(1, false), TrackStatus.planToWatch);
    });

    test('re-reading has no Bangumi state and counts as doing', () {
      expect(toBangumiStatus(TrackStatus.reReading), 3);
      expect(toBangumiStatus(TrackStatus.reWatching), 3);
    });

    test('books and anime are different subject types', () {
      expect(bangumiSubjectType(true), 1);
      expect(bangumiSubjectType(false), 2);
    });
  });

  group('Bangumi parsing', () {
    test('a subject becomes a search result, Chinese title first', () {
      final r = bangumiTrackSearch({
        'id': 400602,
        'name': 'Sousou no Frieren',
        'name_cn': '葬送的芙莉莲',
        'summary': 's',
        'date': '2023-09-29',
        'platform': 'TV',
        'eps': 28,
        'total_episodes': 28,
        'images': {'large': 'https://lain.bgm.tv/l.jpg'},
        'rating': {'score': 9.1},
      }, 7);
      expect(r.mediaId, 400602);
      expect(r.title, '葬送的芙莉莲');
      expect(r.totalChapter, 28);
      expect(r.coverUrl, 'https://lain.bgm.tv/l.jpg');
      expect(r.score, 9.1);
      expect(r.trackingUrl, 'https://bgm.tv/subject/400602');
      expect(r.syncId, 7);
    });

    test('missing Chinese title and unknown length', () {
      final r = bangumiTrackSearch({
        'id': 1,
        'name': 'X',
        'name_cn': '',
        'eps': 0,
      }, 7);
      expect(r.title, 'X');
      expect(r.totalChapter, isNull);
      expect(r.coverUrl, '');
    });

    test('a collection fills the track', () {
      final t = applyBangumiCollection(
        {
          'type': 4,
          'rate': 8,
          'ep_status': 12,
          'vol_status': 2,
          'subject': {'eps': 120},
        },
        Track(status: TrackStatus.planToRead),
        true,
      );
      expect(t.status, TrackStatus.onHold);
      expect(t.score, 8);
      expect(t.lastChapterRead, 12);
      expect(t.totalChapter, 120);
    });

    test('/v0/me: username is the id, nickname the name', () {
      final a = bangumiAccount({
        'id': 1,
        'username': 'sai',
        'nickname': 'Sai',
        'avatar': {'large': 'https://lain.bgm.tv/a.jpg'},
      });
      expect(a.id, 'sai');
      expect(a.name, 'Sai');
      expect(a.avatarUrl, 'https://lain.bgm.tv/a.jpg');
      expect(bangumiAccount({'id': 5, 'username': '', 'nickname': ''}).id, '5');
    });
  });

  group('Bangumi anime progress', () {
    const ids = [10, 11, 12, 13];
    List<List<int>> changes(List<int> ids, int from, int to) {
      final (watched, cleared) = bangumiEpisodeChanges(ids, from, to);
      return [watched, cleared];
    }

    test('moving forward marks the first episodes', () {
      expect(changes(ids, 1, 3), [
        [10, 11, 12],
        <int>[],
      ]);
    });
    test('moving back clears the episodes past the new progress', () {
      expect(changes(ids, 4, 2), [
        [10, 11],
        [12, 13],
      ]);
    });
    test('progress beyond the known episodes is clamped', () {
      expect(changes(ids, 0, 9), [ids, <int>[]]);
    });
  });

  group('Bangumi comments link', () {
    test('a tracked title goes to its comment box', () {
      expect(
        bangumiCommentsUrl(subjectId: 400602, title: 'x', isBook: false),
        'https://bgm.tv/subject/400602/comments',
      );
    });
    test('an untracked title searches the right category', () {
      expect(
        bangumiCommentsUrl(title: '葬送的芙莉莲', isBook: false),
        'https://bgm.tv/subject_search/%E8%91%AC%E9%80%81%E7%9A%84%E8%8A%99%E8%8E%89%E8%8E%B2?cat=2',
      );
      expect(
        bangumiCommentsUrl(subjectId: 0, title: 'a b', isBook: true),
        'https://bgm.tv/subject_search/a%20b?cat=1',
      );
    });
  });
}
