// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'manga_reader_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(mangaReader)
final mangaReaderProvider = MangaReaderFamily._();

final class MangaReaderProvider
    extends
        $FunctionalProvider<
          AsyncValue<ChapterWithPages>,
          ChapterWithPages,
          FutureOr<ChapterWithPages>
        >
    with $FutureModifier<ChapterWithPages>, $FutureProvider<ChapterWithPages> {
  MangaReaderProvider._({
    required MangaReaderFamily super.from,
    required int super.argument,
  }) : super(
         retry: null,
         name: r'mangaReaderProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$mangaReaderHash();

  @override
  String toString() {
    return r'mangaReaderProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<ChapterWithPages> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ChapterWithPages> create(Ref ref) {
    final argument = this.argument as int;
    return mangaReader(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is MangaReaderProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$mangaReaderHash() => r'9da0ffe2111395e34df6edbc9d4d57240eed723d';

final class MangaReaderFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<ChapterWithPages>, int> {
  MangaReaderFamily._()
    : super(
        retry: null,
        name: r'mangaReaderProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  MangaReaderProvider call(int chapterId) =>
      MangaReaderProvider._(argument: chapterId, from: this);

  @override
  String toString() => r'mangaReaderProvider';
}

/// The chapter as stored, without its pages. The reader shows it in the bar
/// (and offers its web page) while the pages load; it used to read it with a
/// sync getSync on every rebuild of the reader's build method.

@ProviderFor(storedChapter)
final storedChapterProvider = StoredChapterFamily._();

/// The chapter as stored, without its pages. The reader shows it in the bar
/// (and offers its web page) while the pages load; it used to read it with a
/// sync getSync on every rebuild of the reader's build method.

final class StoredChapterProvider
    extends
        $FunctionalProvider<AsyncValue<Chapter?>, Chapter?, FutureOr<Chapter?>>
    with $FutureModifier<Chapter?>, $FutureProvider<Chapter?> {
  /// The chapter as stored, without its pages. The reader shows it in the bar
  /// (and offers its web page) while the pages load; it used to read it with a
  /// sync getSync on every rebuild of the reader's build method.
  StoredChapterProvider._({
    required StoredChapterFamily super.from,
    required int super.argument,
  }) : super(
         retry: null,
         name: r'storedChapterProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$storedChapterHash();

  @override
  String toString() {
    return r'storedChapterProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<Chapter?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Chapter?> create(Ref ref) {
    final argument = this.argument as int;
    return storedChapter(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is StoredChapterProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$storedChapterHash() => r'9abb0111656465217451635729d0fb0e6d903e84';

/// The chapter as stored, without its pages. The reader shows it in the bar
/// (and offers its web page) while the pages load; it used to read it with a
/// sync getSync on every rebuild of the reader's build method.

final class StoredChapterFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<Chapter?>, int> {
  StoredChapterFamily._()
    : super(
        retry: null,
        name: r'storedChapterProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The chapter as stored, without its pages. The reader shows it in the bar
  /// (and offers its web page) while the pages load; it used to read it with a
  /// sync getSync on every rebuild of the reader's build method.

  StoredChapterProvider call(int chapterId) =>
      StoredChapterProvider._(argument: chapterId, from: this);

  @override
  String toString() => r'storedChapterProvider';
}
