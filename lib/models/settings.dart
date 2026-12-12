import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:isar_community/isar.dart';
import 'package:json_annotation/json_annotation.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/utils/constant.dart';
part 'settings.g.dart';

/// To add a setting, declare the field below with its default; the JSON used
/// by backup, restore and sync is generated from the fields
/// (`dart run build_runner build`). The hand-written toJson/fromJson had to
/// list every field twice more, and fields missed there silently never synced
/// or backed up. Enums are stored by index, as before.
///
/// A key missing from older JSON reads as null, as it always did; add
/// `@JsonKey(defaultValue: ...)` beside the field when it needs a fallback.
@collection
@Name("Settings")
@JsonSerializable(
  explicitToJson: true,
  converters: [
    _AudioChannelIndex(),
    _BackgroundColorIndex(),
    _ColorFilterBlendModeIndex(),
    _CommentsSourceIndex(),
    _DebandingTypeIndex(),
    _DisplayTypeIndex(),
    _NovelTextAlignIndex(),
    _ReaderModeIndex(),
    _ScaleTypeIndex(),
    _SectionTypeIndex(),
  ],
)
class Settings {
  Id? id;

  int? updatedAt = 0;

  /// When each synced setting last changed on this device or arrived from
  /// another, as JSON `{key: epochMs}` - see [stampChangedSettings]. Settings
  /// used to sync as one row where the newest row won, so reading on one device
  /// replaced a theme just changed on another.
  @JsonKey(includeFromJson: false, includeToJson: false)
  String? syncKeyStampsJson;

  @enumerated
  DisplayType displayType = DisplayType.compactGrid;

  int? libraryFilterMangasDownloadType = 0;

  int? libraryFilterMangasUnreadType = 0;

  int? libraryFilterMangasStartedType = 0;

  int? libraryFilterMangasBookMarkedType = 0;

  List<String>? libraryFilterMangasSourceIds;

  List<String>? libraryFilterAnimeSourceIds;

  List<String>? libraryFilterNovelSourceIds;

  bool? libraryShowCategoryTabs = false;

  bool? libraryDownloadedChapters = false;

  bool? libraryShowLanguage = false;

  bool? libraryShowNumbersOfItems = false;

  bool? libraryShowContinueReadingButton = false;

  bool? libraryLocalSource;

  SortLibraryManga? sortLibraryManga;

  List<SortChapter>? sortChapterList;

  List<ChapterFilterDownloaded>? chapterFilterDownloadedList;

  List<ChapterFilterUnread>? chapterFilterUnreadList;

  List<ChapterFilterBookmarked>? chapterFilterBookmarkedList;

  double? flexColorSchemeBlendLevel = 10.0;
  @JsonKey(defaultValue: 1.0)
  double? appUiScale = 1.0;

  String? dateFormat = "M/d/y";

  int? relativeTimesTamps = 2;

  int? flexSchemeColorIndex = 2;

  bool? themeIsDark = false;

  bool? followSystemTheme = false;

  bool? incognitoMode = false;

  /// Set once the first-run screen has been dismissed, however it was
  /// dismissed. Null on an install that predates it, which is treated as done
  /// so an existing library never sees a welcome screen.
  bool? onboardingCompleted;

  bool? showPagesNumber = true;

  List<ChapterPageIndex>? chapterPageIndexList;

  String? userAgent = defaultUserAgent;

  List<MCookie>? cookiesList;

  /// The last library update's failures, kept so they can be reviewed later.
  List<UpdateError>? updateErrorsList;

  /// How often the library refreshes itself, in hours. 0 (the default) means
  /// never: the library only updates when the user asks it to.
  int? autoLibraryUpdateInterval = 0;

  /// When the last automatic refresh started, as epoch milliseconds. Compared
  /// against [autoLibraryUpdateInterval] to decide whether another one is due.
  int? lastAutoLibraryUpdate;

  /// Skip the automatic refresh when the device is on a metered connection.
  /// Defaults to on: unlike a download, this run is unattended, so it should
  /// not spend mobile data without being asked.
  bool? autoLibraryUpdateWifiOnly = true;

  /// User's saved searches (per source; each entry carries its sourceId).
  List<SavedSearch>? savedSearchesList;

  @enumerated
  @JsonKey(defaultValue: ReaderMode.vertical)
  ReaderMode defaultReaderMode = ReaderMode.vertical;

  List<PersonalReaderMode>? personalReaderModeList;

  bool? animatePageTransitions = true;

  int? doubleTapAnimationSpeed = 1;

  bool? onlyIncludePinnedSources = false;

  // Pause between mass-migration searches so a source isn't flooded.
  @JsonKey(defaultValue: 2)
  int? massMigrationDelaySeconds = 2;

  bool? pureBlackDarkMode = false;

  bool? downloadOnlyOnWifi = false;

  bool? saveAsCBZArchive = false;

  bool? deleteDownloadAfterReading = false;

  int? concurrentDownloads = 2;
  @JsonKey(defaultValue: true)
  bool? allowConcurrentDownloads = true;
  @JsonKey(defaultValue: 0)
  int? downloadDelaySeconds = 0;
  List<int>? downloadQueueOrder;

  String? downloadLocation = "";

  List<FilterScanlator>? filterScanlatorList;

  @JsonKey(includeFromJson: false, includeToJson: false)
  final sources = IsarLinks<Source>();

  bool? autoExtensionsUpdates = false;

  bool? cropBorders = false;

  L10nLocale? locale;

  L10nLocale? defaultSubtitleLang;

  @enumerated
  @JsonKey(defaultValue: DisplayType.compactGrid)
  DisplayType animeDisplayType = DisplayType.compactGrid;

  int? libraryFilterAnimeDownloadType = 0;

  int? libraryFilterAnimeUnreadType = 0;

  int? libraryFilterAnimeStartedType = 0;

  int? libraryFilterAnimeBookMarkedType = 0;

  bool? animeLibraryShowCategoryTabs = false;

  bool? animeLibraryDownloadedChapters = false;

  bool? animeLibraryShowLanguage = false;

  bool? animeLibraryShowNumbersOfItems = false;

  bool? animeLibraryShowContinueReadingButton = false;

  bool? animeLibraryLocalSource;

  SortLibraryManga? sortLibraryAnime;

  int? pagePreloadAmount = 6;

  bool? enableLogs = false;

  bool? checkForAppUpdates = true;

  bool? checkForExtensionUpdates = true;

  @JsonKey(defaultValue: false)
  bool? developerMode = false;

  @enumerated
  @JsonKey(defaultValue: ScaleType.fitScreen)
  ScaleType scaleType = ScaleType.fitScreen;

  @enumerated
  @JsonKey(defaultValue: BackgroundColor.black)
  BackgroundColor backgroundColor = BackgroundColor.black;

  List<PersonalPageMode>? personalPageModeList;

  int? startDatebackup;

  int? backupFrequency;

  List<int>? backupListOptions;

  String? autoBackupLocation;

  bool? usePageTapZones = true;

  List<AutoScrollPages>? autoScrollPages;

  int? markEpisodeAsSeenType = 85;

  int? defaultSkipIntroLength = 85;

  /// The player's fit (a [BoxFit] name), kept from one episode to the next.
  String? playerVideoFit;

  /// Whether a subtitle track is turned on when an episode starts.
  bool? subtitlesOnByDefault = true;

  int? defaultDoubleTapToSkipLength = 10;

  double? defaultPlayBackSpeed = 1.0;

  bool? fullScreenPlayer = false;

  bool? forceLandscapePlayer = false;

  bool? updateProgressAfterReading = true;

  bool? enableAniSkip;

  bool? enableAutoSkip;

  int? aniSkipTimeoutLength;

  String? customDns = "";

  bool? doHEnabled = false;

  int? doHProviderId = 0;

  String? customDohUrl = "";

  String? cfProxyUrl = "";

  /// The `.desktop` file basename of the browser that opens external links,
  /// or empty for the system default. Device-local: installed browsers differ
  /// per machine.
  String? externalBrowser = "";

  String? btServerAddress = "127.0.0.1";

  int? btServerPort;

  bool? fullScreenReader = true;

  @JsonKey(includeIfNull: false)
  CustomColorFilter? customColorFilter;

  bool? enableCustomColorFilter = false;

  @enumerated
  @JsonKey(defaultValue: ColorFilterBlendMode.none)
  ColorFilterBlendMode colorFilterBlendMode = ColorFilterBlendMode.none;

  @JsonKey(includeIfNull: false)
  PlayerSubtitleSettings? playerSubtitleSettings;

  @enumerated
  @JsonKey(defaultValue: DisplayType.comfortableGrid)
  DisplayType mangaHomeDisplayType = DisplayType.comfortableGrid;

  int? mangaGridSize;

  int? animeGridSize;

  int? novelGridSize;

  @JsonKey(fromJson: _reposFromJson)
  List<Repo>? mangaExtensionsRepo;

  @JsonKey(fromJson: _reposFromJson)
  List<Repo>? animeExtensionsRepo;

  @JsonKey(fromJson: _reposFromJson)
  List<Repo>? novelExtensionsRepo;

  String? androidProxyServer;

  String? jrePath = "";

  String? extensionServerPath = "";
  bool? autoStartExtensionServerOnLaunch = false;

  @enumerated
  @JsonKey(defaultValue: SectionType.all)
  SectionType disableSectionType = SectionType.all;

  /// Where the Comments action in a title's Explore sheet looks first.
  @enumerated
  @JsonKey(defaultValue: CommentsSource.extension)
  CommentsSource commentsSource = CommentsSource.extension;

  bool? useLibass = true;

  String? hwdecMode = "auto";

  bool? enableHardwareAcceleration;

  int? libraryFilterNovelDownloadType = 0;

  int? libraryFilterNovelUnreadType = 0;

  int? libraryFilterNovelStartedType = 0;

  int? libraryFilterNovelBookMarkedType = 0;

  bool? novelLibraryShowCategoryTabs = false;

  bool? novelLibraryDownloadedChapters = false;

  bool? novelLibraryShowLanguage = false;

  bool? novelLibraryShowNumbersOfItems = false;

  bool? novelLibraryShowContinueReadingButton = false;

  bool? novelLibraryLocalSource;

  SortLibraryManga? sortLibraryNovel;

  /// A library category's own sort, by this device's local category id. A
  /// category without one, and the uncategorized tab, use their media's sort.
  List<SortLibraryCategory>? sortLibraryCategoryList;

  @enumerated
  @JsonKey(defaultValue: DisplayType.comfortableGrid)
  DisplayType novelDisplayType = DisplayType.comfortableGrid;

  int? novelFontSize = 14;

  @enumerated
  @JsonKey(defaultValue: NovelTextAlign.left)
  NovelTextAlign novelTextAlign = NovelTextAlign.left;

  String? novelReaderTheme = '#292832';

  String? novelReaderTextColor = '#CCCCCC';

  int? novelReaderPadding = 16;

  double? novelReaderLineHeight = 1.5;

  String? novelFontFamily;

  bool? novelShowScrollPercentage = true;

  bool? novelRemoveExtraParagraphSpacing = false;

  bool? novelTapToScroll = false;

  List<String>? navigationOrder;

  List<String>? hideItems;

  /// Keys the user rebound, as `player.mute=keyId`; see `resolveKeyBindings`.
  List<String>? keyboardShortcuts;

  bool? clearChapterCacheOnAppLaunch = false;

  String? lastTrackerLibraryLocation;

  bool? mergeLibraryNavMobile = false;

  bool? showNavDoubleTapTooltip = true;

  /// Uses the optional floating capsule for primary navigation.
  ///
  /// False by default so existing installs keep the standard attached bar.
  @JsonKey(defaultValue: false)
  bool? useFloatingNavigationBar = false;

  /// Shows how many chapters were found since Updates was last opened as a
  /// badge on its navigation icon. On by default.
  @JsonKey(defaultValue: true)
  bool? showUpdatesBadge = true;

  /// When Updates was last opened or left, as epoch milliseconds. The badge
  /// counts the unread updates found after it. App state rather than a
  /// preference: kept on this device and out of sync.
  int? updatesLastSeenAt;

  /// Lets the chosen palette colour the surfaces (backgrounds, cards, bars)
  /// as well as the accent, the way the app looked before Shiori.
  ///
  /// False by default: surfaces stay on Shiori's neutrals and the palette
  /// only drives the accent.
  @JsonKey(defaultValue: false)
  bool? tintSurfacesWithPalette = false;

  /// Whether the navigation groups the three libraries into one Library
  /// destination and Updates and History into one Activity destination,
  /// each with a switcher on its screen. Null, for a library saved before
  /// the option existed, means on.
  @JsonKey(defaultValue: true)
  bool? groupNavDestinations = true;

  /// Whether a library opens on a row of the series in progress. Null, for a
  /// library saved before the option existed, means on.
  @JsonKey(defaultValue: true)
  bool? showContinueShelf = true;

  /// Whether the video player's gesture guide has been shown once already.
  @JsonKey(defaultValue: false)
  bool? playerGestureHintSeen = false;

  /// The series whose chapters are listed by their number ("Chapter 12")
  /// instead of the title the source gives them.
  @JsonKey(defaultValue: [])
  List<int>? chapterNumberDisplayMangaIds = const [];

  /// Whether the volume buttons turn the reader's pages (Android, iOS).
  @JsonKey(defaultValue: false)
  bool? volumeKeysPaging = false;

  /// Whether volume up turns forward rather than back.
  @JsonKey(defaultValue: false)
  bool? volumeKeysInverted = false;

  /// How the readers hold the screen: 0 follows the device, 1 portrait,
  /// 2 landscape.
  @JsonKey(defaultValue: 0)
  int? readerOrientation = 0;

  /// The screen's brightness while a reader is open, from 1 to 100; -1
  /// leaves it to the system.
  @JsonKey(defaultValue: -1)
  int? readerScreenBrightness = -1;

  bool? enableDiscordRpc = true;

  bool? hideDiscordRpcInIncognito = true;

  bool? rpcShowReadingWatchingProgress = true;

  bool? rpcShowTitle = true;

  bool? rpcShowCoverImage = true;

  bool? useMpvConfig = true;

  @enumerated
  @JsonKey(defaultValue: DebandingType.none)
  DebandingType debandingType = DebandingType.none;

  bool? enableGpuNext = false;

  bool? useYUV420P = false;

  String? audioPreferredLanguages;

  bool? enableAudioPitchCorrection;

  @enumerated
  @JsonKey(defaultValue: AudioChannel.autoSafe)
  AudioChannel audioChannels = AudioChannel.autoSafe;

  int? volumeBoostCap;

  bool? downloadedOnlyMode = false;

  @JsonKey(includeIfNull: false)
  AlgorithmWeights? algorithmWeights;

  /// Legacy custom local folders stored before folders had user-facing names.
  @JsonKey(fromJson: _stringsFromJson)
  List<String>? localFolders;

  List<LocalFolder>? namedLocalFolders;

  String? downloadLocalFolderName;

  bool? askDownloadDestination = true;

  bool? appLockEnabled = false;

  int? libraryFilterMangasCompletedType = 0;

  int? libraryFilterAnimeCompletedType = 0;

  int? libraryFilterNovelCompletedType = 0;

  int? libraryFilterMangasTrackingType = 0;

  int? libraryFilterAnimeTrackingType = 0;

  int? libraryFilterNovelTrackingType = 0;

  bool? keepScreenOnReader = true;

  int? webtoonSidePadding = 0;

  bool? showPageGaps = true;

  bool? autoReadDuplicateChapters = false;

  bool? invertColors = false;

  bool? grayscale = false;

  double? readerBrightness = 0.0;

  double? readerContrast = 1.0;

  double? readerSaturation = 1.0;

  int? readerNavigationLayout = 0;

  int? backupCompressionLevel;

  bool? backupEncryptionEnabled = false;

  bool? showNSFW = false;

  /// Show a small source badge on library covers. Off by default.
  bool? showSourceBadge = false;

  double? ttsSpeechRate = 0.5;

  double? ttsPitch = 1.0;

  String? ttsLanguage;

  String? ttsVoice;

  bool? splitWidePages = false;

  bool? dualPageInvert = false;
  bool? dualPageRotateToFit = false;
  bool? dualPageRotateToFitInvert = false;
  bool? landscapeZoom = false;
  int? zoomStartPosition = 1;
  bool? automaticBackground = false;
  bool? navigateToPan = true;
  int? tappingInversion = 0;
  bool? flashOnPageChange = false;
  int? flashDuration = 100;
  int? flashInterval = 1;
  int? flashColor = 0;
  bool? showNavigationOverlayOnStart = false;
  bool? webtoonDisableZoomOut = false;
  bool? webtoonDoubleTapZoomEnabled = true;
  int? readerHideThreshold = 1;
  @JsonKey(defaultValue: 0)
  int? chapterSwipeStartAction = 0;
  @JsonKey(defaultValue: 1)
  int? chapterSwipeEndAction = 1;

  // Android TV preferences (null = follow the default). See #729.
  bool? autoPlayNextEpisode;
  bool? tvAnimeOnlyOverride;
  bool? tvPlayerStyle;
  bool? tvHomeStyle;
  bool? tvHomeGenreRows;

  bool? doublePageSingleFirstPage = false;
  bool? doublePageAuto = false;

  bool? rememberPlayerVolume = false;

  bool? rememberPlayerBrightness = false;

  double? playerVolume;

  double? playerBrightness;

  List<int>? playerVideoFilters;

  int? audioDelayMs = 0;

  int? secureScreen = 0;

  int? appLockDelayMinutes = 0;

  bool? splitTallImages = false;

  bool? skipReadChapters = false;

  bool? skipFilteredChapters = true;

  bool? skipDuplicateChapters = true;

  int? deleteAfterReadingSlot = 0;

  bool? deleteBookmarkedAfterReading = false;

  int? downloadAheadWhileReading = 0;

  bool? downloadNewChapters = false;

  List<int>? downloadNewChaptersCategories;

  List<int>? downloadNewChaptersExcludedCategories;

  bool? libraryUpdateSkipCompleted = false;

  bool? libraryUpdateSkipUnread = false;

  bool? libraryUpdateSkipNotStarted = false;
  bool? hideNotificationContent = false;

  Settings({this.id = 227});

  factory Settings.fromJson(Map<String, dynamic> json) {
    final settings = _$SettingsFromJson(json);
    // Backups from before named folders only list paths.
    settings.namedLocalFolders ??= settings.localFolders
        ?.map((e) => LocalFolder.fromPath(path: e))
        .toList();
    return settings;
  }

  Map<String, dynamic> toJson() => _$SettingsToJson(this);
}

/// Settings JSON keeps enums as their index, which older backups and other
/// synced devices expect; json_serializable would write names. It only takes
/// converters without constructor arguments, hence one class per enum.
abstract class _EnumIndexConverter<T extends Enum>
    implements JsonConverter<T, int> {
  const _EnumIndexConverter();

  List<T> get values;

  @override
  T fromJson(int json) => values[json];

  @override
  int toJson(T object) => object.index;
}

class _AudioChannelIndex extends _EnumIndexConverter<AudioChannel> {
  const _AudioChannelIndex();
  @override
  List<AudioChannel> get values => AudioChannel.values;
}

class _BackgroundColorIndex extends _EnumIndexConverter<BackgroundColor> {
  const _BackgroundColorIndex();
  @override
  List<BackgroundColor> get values => BackgroundColor.values;
}

class _ColorFilterBlendModeIndex
    extends _EnumIndexConverter<ColorFilterBlendMode> {
  const _ColorFilterBlendModeIndex();
  @override
  List<ColorFilterBlendMode> get values => ColorFilterBlendMode.values;
}

class _CommentsSourceIndex extends _EnumIndexConverter<CommentsSource> {
  const _CommentsSourceIndex();
  @override
  List<CommentsSource> get values => CommentsSource.values;
}

class _DebandingTypeIndex extends _EnumIndexConverter<DebandingType> {
  const _DebandingTypeIndex();
  @override
  List<DebandingType> get values => DebandingType.values;
}

class _DisplayTypeIndex extends _EnumIndexConverter<DisplayType> {
  const _DisplayTypeIndex();
  @override
  List<DisplayType> get values => DisplayType.values;
}

class _NovelTextAlignIndex extends _EnumIndexConverter<NovelTextAlign> {
  const _NovelTextAlignIndex();
  @override
  List<NovelTextAlign> get values => NovelTextAlign.values;
}

class _ReaderModeIndex extends _EnumIndexConverter<ReaderMode> {
  const _ReaderModeIndex();
  @override
  List<ReaderMode> get values => ReaderMode.values;
}

class _ScaleTypeIndex extends _EnumIndexConverter<ScaleType> {
  const _ScaleTypeIndex();
  @override
  List<ScaleType> get values => ScaleType.values;
}

class _SectionTypeIndex extends _EnumIndexConverter<SectionType> {
  const _SectionTypeIndex();
  @override
  List<SectionType> get values => SectionType.values;
}

/// Repos used to be a single URL string before several were allowed.
List<Repo>? _reposFromJson(Object? json) => switch (json) {
  null => null,
  String url => [Repo(jsonUrl: url)],
  _ =>
    (json as List)
        .map((e) => Repo.fromJson(e as Map<String, dynamic>))
        .toList(),
};

List<String>? _stringsFromJson(Object? json) =>
    (json as List?)?.whereType<String>().toList();

enum DebandingType { none, cpu, gpu }

enum AudioChannel {
  auto(mpvName: "auto"),
  autoSafe(mpvName: "auto-safe"),
  mono(mpvName: "mono"),
  stereo(mpvName: "stereo"),
  reverseStereo(mpvName: "pan=[stereo|c0=c1|c1=c0]");

  final String mpvName;

  const AudioChannel({required this.mpvName});
}

enum SectionType { all, anime, manga }

/// Where title comments come from: the extension's own web page (falling back
/// to Bangumi when it has none), or Bangumi directly. Stored by index, so
/// only append.
enum CommentsSource { extension, bangumi }

enum DisplayType { compactGrid, comfortableGrid, coverOnlyGrid, list }

enum ScaleType {
  fitScreen,
  stretch,
  fitWidth,
  fitHeight,
  originalSize,
  smartFit,
}

enum BackgroundColor { black, grey, white, automatic }

@embedded
class UpdateError {
  int mangaId;
  String name;
  String error;
  UpdateError({this.mangaId = 0, this.name = '', this.error = ''});
  UpdateError.fromJson(Map<String, dynamic> json)
    : mangaId = json['mangaId'] ?? 0,
      name = json['name'] ?? '',
      error = json['error'] ?? '';
  Map<String, dynamic> toJson() => {
    'mangaId': mangaId,
    'name': name,
    'error': error,
  };
}

@embedded
class SavedSearch {
  int? sourceId;
  String name;
  String query;
  SavedSearch({this.sourceId, this.name = '', this.query = ''});
  SavedSearch.fromJson(Map<String, dynamic> json)
    : sourceId = json['sourceId'],
      name = json['name'] ?? '',
      query = json['query'] ?? '';
  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'name': name,
    'query': query,
  };
}

@embedded
class MCookie {
  String? host;
  String? cookie;
  MCookie({this.host, this.cookie});

  MCookie.fromJson(Map<String, dynamic> json) {
    host = json['host'];
    cookie = json['cookie'];
  }

  Map<String, dynamic> toJson() => {'host': host, 'cookie': cookie};
}

@embedded
class SortLibraryManga {
  bool? reverse;
  int? index;
  SortLibraryManga({this.reverse = false, this.index = 0});
  SortLibraryManga.fromJson(Map<String, dynamic> json) {
    index = json['index'];
    reverse = json['reverse'];
  }

  Map<String, dynamic> toJson() => {'index': index, 'reverse': reverse};
}

@embedded
class SortLibraryCategory {
  int? categoryId;
  bool? reverse;
  int? index;
  SortLibraryCategory({this.categoryId, this.reverse = false, this.index = 0});
  SortLibraryCategory.fromJson(Map<String, dynamic> json) {
    categoryId = json['categoryId'];
    index = json['index'];
    reverse = json['reverse'];
  }

  Map<String, dynamic> toJson() => {
    'categoryId': categoryId,
    'index': index,
    'reverse': reverse,
  };
}

@embedded
class SortChapter {
  int? mangaId;
  bool? reverse;
  int? index;
  SortChapter({this.mangaId, this.reverse = false, this.index = 1});
  SortChapter.fromJson(Map<String, dynamic> json) {
    index = json['index'];
    mangaId = json['mangaId'];
    reverse = json['reverse'];
  }

  Map<String, dynamic> toJson() => {
    'index': index,
    'mangaId': mangaId,
    'reverse': reverse,
  };
}

@embedded
class ChapterFilterDownloaded {
  int? mangaId;
  int? type;
  ChapterFilterDownloaded({this.mangaId, this.type = 0});
  ChapterFilterDownloaded.fromJson(Map<String, dynamic> json) {
    mangaId = json['mangaId'];
    type = json['type'];
  }

  Map<String, dynamic> toJson() => {'mangaId': mangaId, 'type': type};
}

@embedded
class ChapterFilterUnread {
  int? mangaId;
  int? type;
  ChapterFilterUnread({this.mangaId, this.type = 0});
  ChapterFilterUnread.fromJson(Map<String, dynamic> json) {
    mangaId = json['mangaId'];
    type = json['type'];
  }

  Map<String, dynamic> toJson() => {'mangaId': mangaId, 'type': type};
}

@embedded
class ChapterFilterBookmarked {
  int? mangaId;
  int? type;
  ChapterFilterBookmarked({this.mangaId, this.type = 0});
  ChapterFilterBookmarked.fromJson(Map<String, dynamic> json) {
    mangaId = json['mangaId'];
    type = json['type'];
  }

  Map<String, dynamic> toJson() => {'mangaId': mangaId, 'type': type};
}

@embedded
class ChapterPageurls {
  int? chapterId;
  String? chapterUrl;
  List<String>? urls;
  List<String>? headers;

  ChapterPageurls({this.chapterId, this.urls});
  ChapterPageurls.fromJson(Map<String, dynamic> json) {
    chapterId = json['chapterId'];
    urls = json['urls']?.cast<String>();
    headers = json['headers']?.cast<String>();
  }

  Map<String, dynamic> toJson() => {
    'chapterId': chapterId,
    'urls': urls,
    'headers': headers,
  };
}

@embedded
class ChapterPageIndex {
  int? chapterId;
  int? index;

  ChapterPageIndex({this.chapterId, this.index});
  ChapterPageIndex.fromJson(Map<String, dynamic> json) {
    chapterId = json['chapterId'];
    index = json['index'];
  }

  Map<String, dynamic> toJson() => {'chapterId': chapterId, 'index': index};
}

@embedded
class PersonalReaderMode {
  int? mangaId;

  @enumerated
  ReaderMode readerMode = ReaderMode.vertical;
  PersonalReaderMode({this.mangaId, this.readerMode = ReaderMode.vertical});

  PersonalReaderMode.fromJson(Map<String, dynamic> json) {
    mangaId = json['mangaId'];
    readerMode = ReaderMode.values[json['readerMode']];
  }

  Map<String, dynamic> toJson() => {
    'mangaId': mangaId,
    'readerMode': readerMode.index,
  };
}

@embedded
class AutoScrollPages {
  int? mangaId;
  double? pageOffset;
  bool? autoScroll;
  AutoScrollPages({
    this.mangaId,
    this.pageOffset = 10,
    this.autoScroll = false,
  });

  AutoScrollPages.fromJson(Map<String, dynamic> json) {
    mangaId = json['mangaId'];
    pageOffset = (json['pageOffset'] as num?)?.toDouble();
    autoScroll = json['autoScroll'];
  }

  Map<String, dynamic> toJson() => {
    'mangaId': mangaId,
    'pageOffset': pageOffset,
    'autoScroll': autoScroll,
  };
}

@embedded
class Repo {
  String? name;
  String? website;
  String? jsonUrl;
  bool? hidden;

  Repo({this.name, this.website, this.jsonUrl, this.hidden});

  Repo.fromJson(Map<String, dynamic> json) {
    name = json['meta']?['name'] ?? json['name'];
    website = json['meta']?['website'] ?? json['website'];
    jsonUrl = json['jsonUrl'];
    hidden = json['hidden'];
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'website': website,
    'jsonUrl': jsonUrl,
    'hidden': hidden,
  };

  @override
  bool operator ==(Object other) {
    return other is Repo &&
        name == other.name &&
        website == other.website &&
        jsonUrl == other.jsonUrl;
  }

  @override
  int get hashCode => Object.hash(name, website, jsonUrl);
}

@embedded
class PersonalPageMode {
  int? mangaId;

  @enumerated
  PageMode pageMode = PageMode.onePage;
  PersonalPageMode({this.mangaId, this.pageMode = PageMode.onePage});

  PersonalPageMode.fromJson(Map<String, dynamic> json) {
    mangaId = json['mangaId'];
    pageMode = PageMode.values[json['pageMode']];
  }

  Map<String, dynamic> toJson() => {
    'mangaId': mangaId,
    'pageMode': pageMode.index,
  };
}

enum ReaderMode {
  vertical,
  ltr,
  rtl,
  verticalContinuous,
  webtoon,
  horizontalContinuous,
  horizontalContinuousRTL,
}

extension ReaderModeExtension on ReaderMode {
  /// Vertical continuous || Webtoon || Horizontal continuous || Horizontal continuous (RTL)
  bool get isContinuous => isVerticalContinuous || isHorizontalContinuous;

  /// Vertical || Vertical continuous || Webtoon
  bool get isVertical => this == ReaderMode.vertical || isVerticalContinuous;

  /// Vertical continuous || Webtoon
  bool get isVerticalContinuous =>
      this == ReaderMode.verticalContinuous || this == ReaderMode.webtoon;

  /// Horizontal continuous || Horizontal continuous (RTL)
  bool get isHorizontalContinuous =>
      this == ReaderMode.horizontalContinuous ||
      this == ReaderMode.horizontalContinuousRTL;

  /// Right to Left || Horizontal continuous (RTL)
  bool get isRTL =>
      this == ReaderMode.rtl || this == ReaderMode.horizontalContinuousRTL;

  /// Left to Right || Right to Left
  bool get isHorizontalPaged =>
      this == ReaderMode.ltr || this == ReaderMode.rtl;
}

enum NovelTextAlign { left, center, right, block }

enum PageMode { onePage, doublePage }

@embedded
class FilterScanlator {
  int? mangaId;
  List<String>? scanlators;

  FilterScanlator({this.mangaId, this.scanlators});
  FilterScanlator.fromJson(Map<String, dynamic> json) {
    mangaId = json['mangaId'];
    scanlators = json['scanlators']?.cast<String>();
  }

  Map<String, dynamic> toJson() => {
    'mangaId': mangaId,
    'scanlators': scanlators,
  };
}

@embedded
class L10nLocale {
  String? languageCode;
  String? countryCode;
  L10nLocale({this.languageCode, this.countryCode});

  L10nLocale.fromJson(Map<String, dynamic> json) {
    countryCode = json['countryCode'];
    languageCode = json['languageCode'];
  }

  Map<String, dynamic> toJson() => {
    'countryCode': countryCode,
    'languageCode': languageCode,
  };
}

@embedded
class CustomColorFilter {
  int? a;
  int? r;
  int? g;
  int? b;
  CustomColorFilter({this.a, this.r, this.g, this.b});
  CustomColorFilter.fromJson(Map<String, dynamic> json) {
    a = json['a'];
    r = json['r'];
    g = json['g'];
    b = json['b'];
  }

  Map<String, dynamic> toJson() => {'a': a, 'r': r, 'g': g, 'b': b};
}

@embedded
class PlayerSubtitleSettings {
  int? fontSize;
  bool? useBold;
  bool? useItalic;
  int? textColorA;
  int? textColorR;
  int? textColorG;
  int? textColorB;
  int? borderColorA;
  int? borderColorR;
  int? borderColorG;
  int? borderColorB;
  int? backgroundColorA;
  int? backgroundColorR;
  int? backgroundColorG;
  int? backgroundColorB;
  bool? overrideAssSubtitles;
  PlayerSubtitleSettings({
    this.fontSize = 45,
    this.useBold = true,
    this.useItalic = false,
    this.textColorA = 255,
    this.textColorR = 255,
    this.textColorG = 255,
    this.textColorB = 255,
    this.borderColorA = 255,
    this.borderColorR = 0,
    this.borderColorG = 0,
    this.borderColorB = 0,
    this.backgroundColorA = 0,
    this.backgroundColorR = 0,
    this.backgroundColorG = 0,
    this.backgroundColorB = 0,
    this.overrideAssSubtitles = false,
  });
  PlayerSubtitleSettings.fromJson(Map<String, dynamic> json) {
    fontSize = json['fontSize'];
    useBold = json['useBold'];
    useItalic = json['useItalic'];
    textColorA = json['textColorA'];
    textColorR = json['textColorR'];
    textColorG = json['textColorG'];
    textColorB = json['textColorB'];
    borderColorA = json['borderColorA'];
    borderColorR = json['borderColorR'];
    borderColorG = json['borderColorG'];
    borderColorB = json['borderColorB'];
    backgroundColorA = json['backgroundColorA'];
    backgroundColorR = json['backgroundColorR'];
    backgroundColorG = json['backgroundColorG'];
    backgroundColorB = json['backgroundColorB'];
    overrideAssSubtitles = json['overrideAssSubtitles'];
  }

  Map<String, dynamic> toJson() => {
    'fontSize': fontSize,
    'useBold': useBold,
    'useItalic': useItalic,
    'textColorA': textColorA,
    'textColorR': textColorR,
    'textColorG': textColorG,
    'textColorB': textColorB,
    'borderColorA': borderColorA,
    'borderColorR': borderColorR,
    'borderColorG': borderColorG,
    'borderColorB': borderColorB,
    'backgroundColorA': backgroundColorA,
    'backgroundColorR': backgroundColorR,
    'backgroundColorG': backgroundColorG,
    'backgroundColorB': backgroundColorB,
    'overrideAssSubtitles': overrideAssSubtitles,
  };
}

@embedded
class AlgorithmWeights {
  int? genre;
  int? setting;
  int? synopsis;
  int? theme;

  AlgorithmWeights({
    this.genre = 30,
    this.setting = 15,
    this.synopsis = 40,
    this.theme = 20,
  });

  AlgorithmWeights.fromJson(Map<String, dynamic> json) {
    genre = json['genre'];
    setting = json['setting'];
    synopsis = json['synopsis'];
    theme = json['theme'];
  }

  Map<String, dynamic> toJson() => {
    'genre': genre,
    'setting': setting,
    'synopsis': synopsis,
    'theme': theme,
  };
}

@embedded
class LocalFolder {
  String? name;
  String? path;

  LocalFolder({this.name, this.path});

  LocalFolder.fromPath({required String path, String? name})
    : this(name: name ?? _nameFromPath(path), path: path);

  LocalFolder.fromJson(dynamic json) {
    if (json is String) {
      path = json;
      name = _nameFromPath(json);
      return;
    }
    if (json is Map) {
      name = json['name'];
      path = json['path'];
    }
  }

  Map<String, dynamic> toJson() => {'name': name, 'path': path};

  static String _nameFromPath(String path) {
    final normalized = path.replaceAll('\\', '/');
    final parts = normalized
        .split('/')
        .where((part) => part.trim().isNotEmpty)
        .toList();
    return parts.isEmpty ? 'Local' : parts.last;
  }
}

enum ColorFilterBlendMode {
  none,
  multiply,
  screen,
  overlay,
  colorDodge,
  lighten,
  colorBurn,
  darken,
  difference,
  saturation,
  softLight,
  plus,
  exclusion,
}

enum ChapterSwipeAction { toggleBookmark, toggleRead, download, disabled }

/// Settings that belong to this device: paths, logins, per-device state, and
/// lists keyed by this device's local manga, chapter and category ids. They
/// are never uploaded, never overwritten by a pull, and carry no sync stamp.
/// A new device-specific field only needs adding here.
const deviceLocalSettingsKeys = <String>{
  'id',
  'updatedAt',
  'cookiesList',
  'localFolders',
  'namedLocalFolders',
  'downloadLocalFolderName',
  'askDownloadDestination',
  'androidProxyServer',
  'jrePath',
  'extensionServerPath',
  'updatesLastSeenAt',
  'downloadLocation',
  'autoBackupLocation',
  'externalBrowser',
  'lastAutoLibraryUpdate',
  'chapterPageIndexList',
  'personalReaderModeList',
  'personalPageModeList',
  'autoScrollPages',
  'filterScanlatorList',
  'chapterNumberDisplayMangaIds',
  'downloadQueueOrder',
  'updateErrorsList',
  // Library filters, sorting and layout belong to the device.
  'displayType',
  'libraryFilterMangasDownloadType',
  'libraryFilterMangasUnreadType',
  'libraryFilterMangasStartedType',
  'libraryFilterMangasBookMarkedType',
  'libraryFilterMangasCompletedType',
  'libraryFilterMangasTrackingType',
  'libraryFilterMangasSourceIds',
  'libraryShowCategoryTabs',
  'libraryDownloadedChapters',
  'libraryShowLanguage',
  'libraryShowNumbersOfItems',
  'libraryShowContinueReadingButton',
  'libraryLocalSource',
  'sortLibraryManga',
  'animeDisplayType',
  'libraryFilterAnimeDownloadType',
  'libraryFilterAnimeUnreadType',
  'libraryFilterAnimeStartedType',
  'libraryFilterAnimeBookMarkedType',
  'libraryFilterAnimeCompletedType',
  'libraryFilterAnimeTrackingType',
  'libraryFilterAnimeSourceIds',
  'animeLibraryShowCategoryTabs',
  'animeLibraryDownloadedChapters',
  'animeLibraryShowLanguage',
  'animeLibraryShowNumbersOfItems',
  'animeLibraryShowContinueReadingButton',
  'animeLibraryLocalSource',
  'sortLibraryAnime',
  'novelDisplayType',
  'libraryFilterNovelDownloadType',
  'libraryFilterNovelUnreadType',
  'libraryFilterNovelStartedType',
  'libraryFilterNovelBookMarkedType',
  'libraryFilterNovelCompletedType',
  'libraryFilterNovelTrackingType',
  'libraryFilterNovelSourceIds',
  'novelLibraryShowCategoryTabs',
  'novelLibraryDownloadedChapters',
  'novelLibraryShowLanguage',
  'novelLibraryShowNumbersOfItems',
  'novelLibraryShowContinueReadingButton',
  'novelLibraryLocalSource',
  'sortLibraryNovel',
  'sortLibraryCategoryList',
  // Per-title chapter sorting and filters, keyed by local manga ids.
  'sortChapterList',
  'chapterFilterDownloadedList',
  'chapterFilterUnreadList',
  'chapterFilterBookmarkedList',
};

Map<String, int> decodeSettingStamps(String? json) => json == null
    ? {}
    : (jsonDecode(json) as Map).map((k, v) => MapEntry(k as String, v as int));

/// Stamps every synced key whose value differs between [before] and [after]
/// (both `Settings.toJson()`) with [now]; returns the new stamps JSON.
// shortcut: two full toJson() per settings write, which grows with the
// per-title lists; give settings per-key storage if writes show in profiles.
String? stampChangedSettings(
  Map<String, dynamic> before,
  Map<String, dynamic> after,
  String? stampsJson,
  int now,
) {
  const eq = DeepCollectionEquality();
  final stamps = decodeSettingStamps(stampsJson);
  var changed = false;
  for (final key in {...before.keys, ...after.keys}) {
    if (deviceLocalSettingsKeys.contains(key)) continue;
    if (!eq.equals(before[key], after[key])) {
      stamps[key] = now;
      changed = true;
    }
  }
  return changed ? jsonEncode(stamps) : stampsJson;
}
