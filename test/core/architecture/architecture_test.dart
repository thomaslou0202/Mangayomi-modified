import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

List<File> _dartFilesIn(String relativeDir) {
  final dir = Directory(relativeDir);
  if (!dir.existsSync()) return const [];
  return dir
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('.g.dart'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
}

/// [uri] as imported from [file], with a relative import under lib/ turned
/// into the package: form the rules are written in, so `../main.dart` is
/// caught like `package:mangayomi/main.dart`.
String _packageUri(File file, String uri) {
  if (uri.contains(':')) return uri;
  final target = p.posix.normalize(
    p.posix.join(p.posix.dirname(p.split(file.path).join('/')), uri),
  );
  return target.startsWith('lib/')
      ? 'package:mangayomi/${target.substring('lib/'.length)}'
      : uri;
}

List<String> _findImportViolations(
  String directory,
  List<String> forbiddenPrefixes,
) {
  final violations = <String>[];
  final importPattern = RegExp(
    r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );

  for (final file in _dartFilesIn(directory)) {
    final content = file.readAsStringSync();
    for (final match in importPattern.allMatches(content)) {
      final uri = _packageUri(file, match.group(1)!);
      for (final prefix in forbiddenPrefixes) {
        if (uri.startsWith(prefix)) {
          violations.add('${p.split(file.path).join('/')} -> $uri');
        }
      }
    }
  }
  return violations;
}

List<String> _findSymbolViolations(String directory, RegExp symbolPattern) {
  final violations = <String>[];
  for (final file in _dartFilesIn(directory)) {
    final lines = file.readAsLinesSync();
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.startsWith('//')) continue;
      if (symbolPattern.hasMatch(line)) {
        violations.add('${p.normalize(file.path)}:${i + 1}: $line');
      }
    }
  }
  return violations;
}

/// Synchronous database calls from the UI and provider layers.
///
/// Those layers cannot import db.dart, so in practice the blocking calls go
/// through the repositories' `*Sync` wrappers (`putSync`, `clearSync`,
/// `findByIdSync`, ...) or through Isar links (`loadSync`/`saveSync`). Any
/// `*Sync` method on a `...Repository` receiver counts; otherwise only names
/// that are unambiguously Isar's are matched. Plain `deleteSync` is left to
/// the repository branch because dart:io's File/Directory has one too and
/// those calls are file system work, not database work.
final RegExp _syncDbCallPattern = RegExp(
  r'(?:\b\w+Repository\s*\.\s*\w+Sync'
  r'|\.\s*(?:find\w*|get|getAll|getBy\w+|getAllBy\w+|count|put|putAll'
  r'|putBy\w+|putAllBy\w+|deleteAll|deleteFirst|deleteBy\w+|deleteAllBy\w+'
  r'|clear|writeTxn|txn|load|save|reset|update|isEmpty|isNotEmpty'
  r'|importJson|exportJson|sum|min|max|average)Sync)\s*\(',
);

/// `path:line: call` for every synchronous database call under [directory].
///
/// Scans whole files rather than single lines so a call split across lines
/// (`chapterRepository\n    .putSync(...)`) is still caught. Line comments
/// are blanked out first, keeping offsets intact for the line numbers.
List<String> _findSyncDbCalls(String directory) {
  final violations = <String>[];
  final lineComment = RegExp(r'//[^\n]*');
  for (final file in _dartFilesIn(directory)) {
    final content = file.readAsStringSync().replaceAllMapped(
      lineComment,
      (m) => ' ' * m.group(0)!.length,
    );
    final path = p.split(file.path).join('/');
    for (final match in _syncDbCallPattern.allMatches(content)) {
      final line = '\n'.allMatches(content.substring(0, match.start)).length;
      final call = match.group(0)!.replaceAll(RegExp(r'\s+'), '');
      violations.add('$path:${line + 1}: $call');
    }
  }
  return violations;
}

/// Files in lib/modules and lib/providers that still make synchronous
/// database calls, with how many. Issue #12 moves them to the async API;
/// this list may only get shorter. A file going over its count, or a file
/// not listed here, fails; a file going under its count also fails so the
/// entry gets lowered (or removed) and the ground gained cannot be lost.
const Map<String, int> _syncDbCallAllowlist = {
  'lib/modules/library/providers/add_torrent.dart': 6,
  'lib/modules/library/providers/library_state_provider.dart': 2,
  'lib/modules/library/tv_home/tv_home_layout.dart': 1,
  'lib/modules/library/widgets/continue_reader_button.dart': 1,
  'lib/modules/main_view/nav_actions.dart': 1,
  'lib/modules/manga/detail/tv/tv_anime_detail_view.dart': 2,
  'lib/modules/manga/detail/widgets/read_action.dart': 1,
  'lib/modules/manga/download/providers/download_provider.dart': 1,
  'lib/modules/manga/reader/reader_view.dart': 1,
  'lib/modules/mass_migration/services/mass_migration_service.dart': 8,
  'lib/modules/more/data_and_storage/providers/kotatsu_restore_service.dart':
      10,
  'lib/modules/more/data_and_storage/providers/mangayomi_restore_service.dart':
      38,
  'lib/modules/more/data_and_storage/providers/tachiyomi_restore_service.dart':
      20,
  'lib/modules/more/download_queue/download_queue_screen.dart': 1,
  'lib/modules/novel/novel_reader_view.dart': 1,
  'lib/modules/updates/updates_screen.dart': 1,
};

void main() {
  group('Mangayomi Architecture Guard-Rails (docs/architecture/ARCHITECTURE.md)', () {
    test('Architecture reference document exists', () {
      final doc = File('docs/architecture/ARCHITECTURE.md');
      expect(
        doc.existsSync(),
        isTrue,
        reason: 'docs/architecture/ARCHITECTURE.md must exist as the single source of truth.',
      );
      expect(doc.readAsStringSync().trim(), isNotEmpty);
    });

    test('Relative imports are checked like package imports', () {
      expect(
        _packageUri(File('lib/models/chapter.dart'), '../main.dart'),
        'package:mangayomi/main.dart',
      );
      expect(
        _packageUri(File('lib/modules/manga/a.dart'), '../anime/b.dart'),
        'package:mangayomi/modules/anime/b.dart',
      );
      expect(
        _packageUri(File('lib/models/chapter.dart'), 'manga.dart'),
        'package:mangayomi/models/manga.dart',
      );
    });

    test('Layer 1 (lib/models) never imports higher layers or main.dart', () {
      final violations = _findImportViolations('lib/models', const [
        'package:mangayomi/modules/',
        'package:mangayomi/services/',
        'package:mangayomi/providers/',
        'package:mangayomi/main.dart',
      ]);
      expect(
        violations,
        isEmpty,
        reason:
            'lib/models/ must remain pure data structures without importing modules, services, providers, or main.dart:\n'
            '${violations.join('\n')}',
      );
    });

    test('Layer 1B (lib/utils & lib/core) never imports lib/modules/, lib/router/router.dart, or lib/main.dart', () {
      final utilsViolations = _findImportViolations('lib/utils', const [
        'package:mangayomi/modules/',
        'package:mangayomi/router/router.dart',
        'package:mangayomi/main.dart',
      ]);
      final coreViolations = _findImportViolations('lib/core', const [
        'package:mangayomi/modules/',
        'package:mangayomi/router/router.dart',
        'package:mangayomi/main.dart',
      ]);
      expect(
        [...utilsViolations, ...coreViolations],
        isEmpty,
        reason:
            'lib/utils/ and lib/core/ must never import feature UI modules (lib/modules/), router.dart, or lib/main.dart:\n'
            '${[...utilsViolations, ...coreViolations].join('\n')}',
      );
    });

    test('Layer 2A (lib/repositories) is 100% decoupled from UI, Riverpod, Services, and main.dart', () {
      final importViolations = _findImportViolations('lib/repositories', const [
        'package:mangayomi/modules/',
        'package:mangayomi/services/',
        'package:mangayomi/providers/',
        'package:mangayomi/main.dart',
        'package:flutter_riverpod/',
      ]);
      expect(
        importViolations,
        isEmpty,
        reason:
            'lib/repositories/ must never import modules, services, providers, main.dart, or flutter_riverpod:\n'
            '${importViolations.join('\n')}',
      );

      final symbolViolations = _findSymbolViolations(
        'lib/repositories',
        RegExp(r'\b(WidgetRef|BuildContext)\b'),
      );
      expect(
        symbolViolations,
        isEmpty,
        reason:
            'lib/repositories/ must never accept WidgetRef or BuildContext:\n'
            '${symbolViolations.join('\n')}',
      );
    });

    test('Layer 2B (lib/services & lib/eval) never imports lib/modules/ or lib/main.dart and never uses WidgetRef', () {
      final serviceImportViolations = _findImportViolations(
        'lib/services',
        const ['package:mangayomi/modules/', 'package:mangayomi/main.dart'],
      );
      final evalImportViolations = _findImportViolations('lib/eval', const [
        'package:mangayomi/modules/',
        'package:mangayomi/main.dart',
      ]);
      expect(
        [...serviceImportViolations, ...evalImportViolations],
        isEmpty,
        reason:
            'lib/services/ and lib/eval/ must never import feature UI modules (lib/modules/) or lib/main.dart:\n'
            '${[...serviceImportViolations, ...evalImportViolations].join('\n')}',
      );

      final widgetRefViolations = [
        ..._findSymbolViolations('lib/services', RegExp(r'\bWidgetRef\b')),
        ..._findSymbolViolations('lib/eval', RegExp(r'\bWidgetRef\b')),
      ];
      expect(
        widgetRefViolations,
        isEmpty,
        reason:
            'lib/services/ and lib/eval/ must never depend on WidgetRef:\n'
            '${widgetRefViolations.join('\n')}',
      );
    });

    test(
      'Layer 3 (lib/providers) never imports lib/modules/ or lib/main.dart',
      () {
        final violations = _findImportViolations('lib/providers', const [
          'package:mangayomi/modules/',
          'package:mangayomi/main.dart',
        ]);
        expect(
          violations,
          isEmpty,
          reason:
              'Shared application providers (lib/providers/) must never import feature UI modules (lib/modules/) or lib/main.dart:\n'
              '${violations.join('\n')}',
        );
      },
    );

    test('Layer 4 (lib/modules & lib/router) never imports lib/main.dart or direct Isar singleton (lib/repositories/db.dart)', () {
      final moduleViolations = _findImportViolations('lib/modules', const [
        'package:mangayomi/main.dart',
        'package:mangayomi/repositories/db.dart',
      ]);
      final routerViolations = _findImportViolations('lib/router', const [
        'package:mangayomi/main.dart',
        'package:mangayomi/repositories/db.dart',
      ]);
      expect(
        [...moduleViolations, ...routerViolations],
        isEmpty,
        reason:
            'Feature modules and router must never import main.dart or access Isar directly via db.dart (use repositories instead):\n'
            '${[...moduleViolations, ...routerViolations].join('\n')}',
      );
    });

    test('Direct Isar singleton (lib/repositories/db.dart) is strictly confined to lib/repositories/ and bootstrap', () {
      final violations = [
        ..._findImportViolations('lib/models', const [
          'package:mangayomi/repositories/db.dart',
        ]),
        ..._findImportViolations('lib/utils', const [
          'package:mangayomi/repositories/db.dart',
        ]),
        ..._findImportViolations('lib/core', const [
          'package:mangayomi/repositories/db.dart',
        ]),
        ..._findImportViolations('lib/providers', const [
          'package:mangayomi/repositories/db.dart',
        ]),
        ..._findImportViolations('lib/eval', const [
          'package:mangayomi/repositories/db.dart',
        ]),
        ..._findImportViolations('lib/services', const [
          'package:mangayomi/repositories/db.dart',
        ]).where(
          (v) =>
              !v.startsWith('lib/services/isolate_service.dart ->') &&
              // Opens the database in its own isolate: bootstrap too.
              !v.startsWith('lib/services/database_worker.dart ->'),
        ),
      ];
      expect(
        violations,
        isEmpty,
        reason:
            'Only lib/repositories/ (plus main.dart and isolate_service.dart bootstrap) may import lib/repositories/db.dart:\n'
            '${violations.join('\n')}',
      );
    });

    test(
      'Shared UI kit (lib/modules/widgets) never imports feature modules',
      () {
        final featureDirs = Directory('lib/modules')
            .listSync()
            .whereType<Directory>()
            .map((d) => p.basename(d.path))
            .where((name) => name != 'widgets')
            .map((name) => 'package:mangayomi/modules/$name/')
            .toList();
        final violations = _findImportViolations(
          'lib/modules/widgets',
          featureDirs,
        );
        expect(
          violations,
          isEmpty,
          reason:
              'lib/modules/widgets/ is the shared, feature-agnostic UI kit. Move feature-specific widgets into their owning module:\n'
              '${violations.join('\n')}',
        );
      },
    );

    test('Shared reader infrastructure (lib/modules/reader_common) never imports a concrete reader', () {
      final violations = _findImportViolations(
        'lib/modules/reader_common',
        const [
          'package:mangayomi/modules/manga/',
          'package:mangayomi/modules/novel/',
          'package:mangayomi/modules/anime/',
          'package:mangayomi/modules/more/',
        ],
      );
      expect(
        violations,
        isEmpty,
        reason:
            'lib/modules/reader_common/ is shared by the manga, novel and anime readers and must not depend on any of them, nor on the settings screens:\n'
            '${violations.join('\n')}',
      );
    });

    test('Sibling media modules (manga, anime, novel) are 100% isolated and never import each other', () {
      final violations = [
        ..._findImportViolations('lib/modules/manga', const [
          'package:mangayomi/modules/anime/',
          'package:mangayomi/modules/novel/',
        ]),
        ..._findImportViolations('lib/modules/anime', const [
          'package:mangayomi/modules/manga/',
          'package:mangayomi/modules/novel/',
          'package:mangayomi/modules/library/',
        ]),
        ..._findImportViolations('lib/modules/novel', const [
          'package:mangayomi/modules/manga/',
          'package:mangayomi/modules/anime/',
        ]),
      ];
      expect(
        violations,
        isEmpty,
        reason:
            'Media features (manga, anime, novel) must remain strictly decoupled. Shared code belongs in lib/modules/reader_common/, lib/modules/widgets/, or lib/services/:\n'
            '${violations.join('\n')}',
      );
    });

    test('Synchronous database call pattern catches Isar and repository *Sync calls only', () {
      bool hits(String code) => _syncDbCallPattern.hasMatch(code);
      // Repository wrappers, including a call split across lines.
      expect(hits('mangaRepository.putSync(manga);'), isTrue);
      expect(hits('chapterRepository\n    .putAllSync(list);'), isTrue);
      expect(hits('historyRepository.deleteSync(id);'), isTrue);
      expect(hits('updateRepository.deleteAllByMangaIdSync(1);'), isTrue);
      expect(hits('trackRepository.clearPreferencesSync();'), isTrue);
      // Isar's own API and links.
      expect(hits('isar.mangas.filter().findAllSync();'), isTrue);
      expect(hits('isar.settings.getSync(227);'), isTrue);
      expect(hits('isar.writeTxnSync(() {});'), isTrue);
      expect(hits('q.countSync()'), isTrue);
      expect(hits('isar.chapters.getByUrlSync(url)'), isTrue);
      expect(hits('history.chapter.loadSync();'), isTrue);
      expect(hits('chapter.manga.saveSync();'), isTrue);
      // dart:io and unrelated names that merely end in Sync.
      expect(hits('File(path).deleteSync();'), isFalse);
      expect(hits('dir.deleteSync(recursive: true);'), isFalse);
      expect(hits('file.existsSync()'), isFalse);
      expect(hits('file.readAsBytesSync()'), isFalse);
      expect(hits('dir.listSync()'), isFalse);
      expect(hits('notifier.startSync(l10n, false)'), isFalse);
      expect(hits('pref.lastSync = 1;'), isFalse);
      expect(hits('pageViewToActualIndexSync(i)'), isFalse);
    });

    test('Layers 3 & 4 (lib/providers, lib/modules) make no synchronous database calls beyond the shrinking allowlist', () {
      final calls = [
        ..._findSyncDbCalls('lib/providers'),
        ..._findSyncDbCalls('lib/modules'),
      ];
      final byFile = <String, List<String>>{};
      for (final call in calls) {
        byFile.putIfAbsent(call.split(':').first, () => []).add(call);
      }

      final newViolations = <String>[];
      final staleEntries = <String>[];
      for (final MapEntry(key: file, value: found) in byFile.entries) {
        final allowed = _syncDbCallAllowlist[file] ?? 0;
        if (found.length > allowed) {
          newViolations.add(
            '$file: ${found.length} calls, allowlist permits $allowed\n'
            '  ${found.join('\n  ')}',
          );
        }
      }
      for (final MapEntry(key: file, value: allowed)
          in _syncDbCallAllowlist.entries) {
        final found = byFile[file]?.length ?? 0;
        if (found < allowed) {
          staleEntries.add(
            '$file: allowlist says $allowed, now $found'
            '${found == 0 ? ' (remove the entry)' : ' (lower the count)'}',
          );
        }
      }

      expect(
        newViolations,
        isEmpty,
        reason:
            'The UI and provider layers must not block the UI thread on synchronous Isar calls (findAllSync, getSync, putSync, writeTxnSync, IsarLink.loadSync, repository *Sync wrappers, ...). '
            'Use the async repository API instead; do not grow _syncDbCallAllowlist:\n'
            '${newViolations.join('\n')}',
      );
      expect(
        staleEntries,
        isEmpty,
        reason:
            '_syncDbCallAllowlist may only shrink. These files now make fewer synchronous database calls; update the allowlist to match:\n'
            '${staleEntries.join('\n')}',
      );
    });

    test('Phase 3: Reader and Player entry views remain decomposed (< 1400 lines) and no module file exceeds 1400 lines', () {
      const maxLines = 1400;
      final oversizedFiles = <String>[];
      for (final file in _dartFilesIn('lib/modules')) {
        final lineCount = file.readAsLinesSync().length;
        if (lineCount > maxLines) {
          oversizedFiles.add(
            '${p.normalize(file.path)} ($lineCount lines > $maxLines)',
          );
        }
      }
      expect(
        oversizedFiles,
        isEmpty,
        reason:
            'No UI module file in lib/modules/ should exceed $maxLines lines. Extract sub-widgets or mixins:\n'
            '${oversizedFiles.join('\n')}',
      );
    });
  });
}
