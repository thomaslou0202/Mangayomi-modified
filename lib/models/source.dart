import 'dart:convert';

import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/filter.dart';
import 'package:mangayomi/eval/model/m_source.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
part 'source.g.dart';

@collection
@Name("Sources")
class Source {
  Id? id;

  String? name;

  String? baseUrl;

  String? lang;

  @Index()
  bool? isActive;

  @Index()
  bool? isAdded;

  bool? isPinned;

  bool? isNsfw;

  String? sourceCode;

  String? sourceCodeUrl;

  String? typeSource;

  String? iconUrl;

  bool? isFullData;

  bool? hasCloudflare;

  bool? lastUsed;

  String? dateFormat;

  String? dateFormatLocale;

  String? apiUrl;

  String? version;

  String? versionLast;

  String? headers;

  /// For Mihon ext
  bool? supportLatest;

  /// For Mihon ext
  String? filterList;

  /// For Mihon ext
  String? preferenceList;

  bool? isManga;

  @Index(composite: [CompositeIndex('isAdded')])
  @enumerated
  late ItemType itemType;

  String? appMinVerReq;

  String? additionalParams;

  bool? isLocal;

  bool? isObsolete;

  @enumerated
  SourceCodeLanguage sourceCodeLanguage = SourceCodeLanguage.dart;

  String? notes;

  Repo? repo;

  /// Where the update in [versionLast] comes from, when there is one. It is
  /// [repo] unless only another repository offers a newer build, which is
  /// then installed only once the reader agrees to it.
  Repo? updateRepo;

  int? updatedAt;

  Source({
    this.id = 0,
    this.name = '',
    this.baseUrl = '',
    this.lang = '',
    this.typeSource = '',
    this.iconUrl = '',
    this.dateFormat = '',
    this.dateFormatLocale = '',
    this.isActive = true,
    this.isAdded = false,
    this.isNsfw = false,
    this.isFullData = false,
    this.hasCloudflare = false,
    this.isPinned = false,
    this.lastUsed = false,
    this.apiUrl = "",
    this.sourceCodeUrl = "",
    this.version = "0.0.1",
    this.versionLast = "0.0.1",
    this.sourceCode = '',
    this.headers = '',
    this.supportLatest,
    this.filterList,
    this.preferenceList,
    this.isManga,
    this.itemType = ItemType.manga,
    this.appMinVerReq = "",
    this.additionalParams = "",
    this.isLocal = false,
    this.isObsolete = false,
    this.notes = '',
    this.repo,
    this.updatedAt = 0,
  });

  FilterList? getFilterList() => filterList != null
      ? FilterList.fromJson(jsonDecode(filterList!) as Map<String, dynamic>)
      : null;

  Source.fromJson(Map<String, dynamic> json) {
    apiUrl = json['apiUrl'];
    appMinVerReq = json['appMinVerReq'];
    baseUrl = json['baseUrl'];
    dateFormat = json['dateFormat'];
    dateFormatLocale = json['dateFormatLocale'];
    hasCloudflare = json['hasCloudflare'] ?? false;
    headers = json['headers'];
    supportLatest = json['supportLatest'];
    filterList = json['filterList'];
    preferenceList = json['preferenceList'];
    iconUrl = json['iconUrl'] ?? '';
    id = json['id'] is int ? json['id'] : null;
    isActive = json['isActive'] ?? true;
    isAdded = json['isAdded'] ?? false;
    isFullData = json['isFullData'] ?? false;
    isManga = json['isManga'];
    itemType = ItemType.values[json['itemType'] ?? 0];
    isNsfw = json['isNsfw'] ?? false;
    isPinned = json['isPinned'] ?? false;
    lang = json['lang'] ?? '';
    lastUsed = json['lastUsed'] ?? false;
    name = json['name'] ?? '';
    sourceCode = json['sourceCode'];
    sourceCodeUrl = json['sourceCodeUrl'];
    typeSource = json['typeSource'];
    version = json['version'];
    versionLast = json['versionLast'];
    additionalParams = json['additionalParams'] ?? "";
    isObsolete = json['isObsolete'] ?? false;
    isLocal = json['isLocal'] ?? false;
    sourceCodeLanguage =
        SourceCodeLanguage.values[json['sourceCodeLanguage'] ?? 0];
    notes = json['notes'] ?? "";
    repo = json['repo'] != null ? Repo.fromJson(json['repo']) : null;
    updateRepo = json['updateRepo'] != null
        ? Repo.fromJson(json['updateRepo'])
        : null;
    updatedAt = json['updatedAt'];
  }

  Map<String, dynamic> toJson() => {
    'apiUrl': apiUrl,
    'appMinVerReq': appMinVerReq,
    'baseUrl': baseUrl,
    'dateFormat': dateFormat,
    'dateFormatLocale': dateFormatLocale,
    'hasCloudflare': hasCloudflare,
    'headers': headers,
    'supportLatest': supportLatest,
    'filterList': filterList,
    'preferenceList': preferenceList,
    'iconUrl': iconUrl,
    'id': id,
    'isActive': isActive,
    'isAdded': isAdded,
    'isFullData': isFullData,
    'isManga': isManga,
    'itemType': itemType.index,
    'isNsfw': isNsfw,
    'isPinned': isPinned,
    'lang': lang,
    'lastUsed': lastUsed,
    'name': name,
    'sourceCode': sourceCode,
    'sourceCodeUrl': sourceCodeUrl,
    'typeSource': typeSource,
    'version': version,
    'versionLast': versionLast,
    'additionalParams': additionalParams,
    'sourceCodeLanguage': sourceCodeLanguage.index,
    'isObsolete': isObsolete,
    'isLocal': isLocal,
    'notes': notes,
    'repo': repo?.toJson(),
    'updateRepo': updateRepo?.toJson(),
    'updatedAt': updatedAt ?? 0,
  };

  bool get isTorrent => (typeSource?.toLowerCase() ?? "") == "torrent";

  MSource toMSource() {
    return MSource(
      id: id,
      name: name,
      hasCloudflare: hasCloudflare,
      isFullData: isFullData,
      lang: lang,
      baseUrl: baseUrl,
      apiUrl: apiUrl,
      dateFormat: dateFormat,
      dateFormatLocale: dateFormatLocale,
      additionalParams: additionalParams,
    );
  }
}

/// Stored by index, in the library and in synced data: never reorder or
/// remove a value, even one whose runtime is gone.
enum SourceCodeLanguage { dart, javascript, mihon, lnreader, aidoku }

extension SourceRetirement on Source {
  /// Its runtime is no longer shipped (LNReader, Aidoku): it can only be
  /// migrated from, and is shown and uninstalled as obsolete.
  bool get isRetired => sourceCodeLanguage.isRetired;
}

extension SourceCodeLanguageRetirement on SourceCodeLanguage {
  /// The app no longer ships this runtime. The value stays in the enum
  /// because it is stored by index; only its sources stop running.
  bool get isRetired =>
      this == SourceCodeLanguage.lnreader || this == SourceCodeLanguage.aidoku;

  /// The runtime's user-facing name, for the "no longer supported" message.
  String get runtimeName => switch (this) {
    SourceCodeLanguage.dart => 'Dart',
    SourceCodeLanguage.javascript => 'JavaScript',
    SourceCodeLanguage.mihon => 'Mihon',
    SourceCodeLanguage.lnreader => 'LNReader',
    SourceCodeLanguage.aidoku => 'Aidoku',
  };
}
