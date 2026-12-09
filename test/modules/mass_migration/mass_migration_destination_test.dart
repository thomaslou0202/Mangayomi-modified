import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/mass_migration/models/mass_migration_models.dart';

void main() {
  MassMigrationSourceGroup group({int? sourceId}) => MassMigrationSourceGroup(
    sourceName: '禁漫天堂',
    lang: 'zh',
    sourceId: sourceId,
    itemType: ItemType.manga,
    items: const [],
  );
  final replacement = Source(id: 1827634465, name: '禁漫天堂', lang: 'zh');

  test('a same-named source with another id is a destination', () {
    expect(isMassMigrationOrigin(replacement, group(sourceId: 42)), isFalse);
    expect(
      isMassMigrationOrigin(replacement, group(sourceId: 1827634465)),
      isTrue,
    );
  });

  test('entries without a source id fall back to name and lang', () {
    expect(isMassMigrationOrigin(replacement, group()), isTrue);
    expect(
      isMassMigrationOrigin(Source(id: 1, name: '禁漫天堂', lang: 'en'), group()),
      isFalse,
    );
  });
}
