import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/watch_coalesced.dart';

void main() {
  late Directory directory;
  late Isar database;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mangayomi-watch-');
    database = await Isar.open(
      [CategorySchema],
      directory: directory.path,
      name: 'watch_coalesced_test',
    );
  });

  tearDown(() async {
    await database.close(deleteFromDisk: true);
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('a burst of writes re-reads once, and ends on the final rows', () async {
    final emissions = <int>[];
    final sub = database.categorys.where().watchCoalesced().listen(
      (rows) => emissions.add(rows.length),
    );
    await pumpEventQueue();
    expect(emissions, [0]);

    const writes = 50;
    await Future.wait([
      for (var i = 0; i < writes; i++)
        database.writeTxn(
          () => database.categorys.put(
            Category(name: '$i', forItemType: ItemType.manga),
          ),
        ),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(emissions.last, writes);
    expect(emissions.length, lessThan(writes));
    await sub.cancel();

    // A cancelled watch must not emit or throw on later writes.
    await database.writeTxn(
      () => database.categorys.put(
        Category(name: 'x', forItemType: ItemType.manga),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
}
