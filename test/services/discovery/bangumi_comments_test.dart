import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/services/discovery/bangumi_comments.dart';

void main() {
  test('manga and novels search books, anime searches anime', () {
    expect(bangumiSubjectType(ItemType.manga), 1);
    expect(bangumiSubjectType(ItemType.novel), 1);
    expect(bangumiSubjectType(ItemType.anime), 2);
  });

  test('comments page is under the subject', () {
    expect(
      bangumiCommentsUrl(305429),
      'https://bgm.tv/subject/305429/comments',
    );
  });

  group('bangumiSubjectIdFrom', () {
    // Trimmed from a real v0 search response.
    final response = {
      'total': 3,
      'data': [
        {
          'id': 463534,
          'name': '葬送のフリーレン 画集 Vol.1',
          'name_cn': '葬送的芙莉莲 画集 Vol.1',
        },
        {'id': 305429, 'name': '葬送のフリーレン', 'name_cn': '葬送的芙莉莲'},
        {'id': 464603, 'name': '葬送のフリーレン アンソロジー', 'name_cn': ''},
      ],
    };

    test('an exact name wins over Bangumi\'s order', () {
      expect(bangumiSubjectIdFrom(response, '葬送的芙莉莲'), 305429);
      expect(bangumiSubjectIdFrom(response, '葬送のフリーレン'), 305429);
    });

    test('an unmatched title keeps Bangumi\'s first result', () {
      // Traditional Chinese shares no token with the Simplified names.
      expect(bangumiSubjectIdFrom(response, '葬送的芙莉蓮'), 463534);
    });

    test('no subjects, or a malformed response, is null', () {
      expect(bangumiSubjectIdFrom({'data': <Object>[]}, 'x'), isNull);
      expect(bangumiSubjectIdFrom({'data': 'oops'}, 'x'), isNull);
      expect(bangumiSubjectIdFrom(null, 'x'), isNull);
      expect(
        bangumiSubjectIdFrom({
          'data': [
            {'id': 'nope', 'name': 'x'},
          ],
        }, 'x'),
        isNull,
      );
    });
  });
}
