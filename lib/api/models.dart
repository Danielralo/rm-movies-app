class JUser {
  final String id;
  final String name;
  final bool isAdmin;
  final bool canDelete;
  final String? imageTag;

  JUser({required this.id, required this.name, required this.isAdmin, required this.canDelete, this.imageTag});

  factory JUser.fromJson(Map<String, dynamic> j) {
    final p = (j['Policy'] as Map<String, dynamic>?) ?? const {};
    return JUser(
      id: j['Id'] as String,
      name: j['Name'] as String? ?? '',
      isAdmin: p['IsAdministrator'] == true,
      canDelete: p['EnableContentDeletion'] == true || p['IsAdministrator'] == true,
      imageTag: j['PrimaryImageTag'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'Id': id,
        'Name': name,
        'PrimaryImageTag': imageTag,
        'Policy': {'IsAdministrator': isAdmin, 'EnableContentDeletion': canDelete},
      };
}

class Library {
  final String id;
  final String name;
  final String? type; // movies, tvshows, photos, homevideos, livetv, music...
  Library(this.id, this.name, this.type);
  factory Library.fromJson(Map<String, dynamic> j) =>
      Library(j['Id'] as String, j['Name'] as String? ?? '', j['CollectionType'] as String?);

  bool get isMovies => type == 'movies';
  bool get isShows => type == 'tvshows';
  bool get isPhotos => type == 'photos' || type == 'homevideos';
}

class Item {
  final Map<String, dynamic> raw;
  Item(this.raw);
  factory Item.fromJson(Map<String, dynamic> j) => Item(j);

  String get id => raw['Id'] as String;
  String get name => raw['Name'] as String? ?? '';
  String get type => raw['Type'] as String? ?? '';
  String? get mediaType => raw['MediaType'] as String?;
  String? get overview => raw['Overview'] as String?;
  int? get year => (raw['ProductionYear'] as num?)?.toInt();
  double? get rating => (raw['CommunityRating'] as num?)?.toDouble();
  String? get officialRating => raw['OfficialRating'] as String?;
  List<String> get genres => [for (final g in (raw['Genres'] as List? ?? const [])) '$g'];
  int get runTimeTicks => (raw['RunTimeTicks'] as num?)?.toInt() ?? 0;
  Duration get runtime => Duration(microseconds: runTimeTicks ~/ 10);
  String? get seriesId => raw['SeriesId'] as String?;
  String? get seriesName => raw['SeriesName'] as String?;
  String? get seasonId => raw['SeasonId'] as String?;
  int? get indexNumber => (raw['IndexNumber'] as num?)?.toInt();
  int? get parentIndexNumber => (raw['ParentIndexNumber'] as num?)?.toInt();
  int? get childCount => (raw['ChildCount'] as num?)?.toInt();
  DateTime? get dateCreated => DateTime.tryParse(raw['DateCreated'] as String? ?? '')?.toLocal();
  DateTime? get premiere => DateTime.tryParse(raw['PremiereDate'] as String? ?? '')?.toLocal();
  String? get container => raw['Container'] as String?;
  String? get path => raw['Path'] as String?;
  List<String> get tags => [for (final t in (raw['Tags'] as List? ?? const [])) '$t'];

  bool get isMovie => type == 'Movie';
  bool get isSeries => type == 'Series';
  bool get isEpisode => type == 'Episode';
  bool get isSeason => type == 'Season';
  bool get isPhoto => type == 'Photo';
  /// Video de familia o casero (bibliotecas de videos caseros): no lleva subtítulos.
  bool get isHomeVideo => type == 'Video';
  bool get isVideo => mediaType == 'Video' || type == 'Video' || isMovie || isEpisode;

  Map<String, dynamic> get _ud => (raw['UserData'] as Map<String, dynamic>?) ?? const {};
  bool get played => _ud['Played'] == true;
  bool get favorite => _ud['IsFavorite'] == true;
  int get positionTicks => (_ud['PlaybackPositionTicks'] as num?)?.toInt() ?? 0;
  int? get unplayedCount => (_ud['UnplayedItemCount'] as num?)?.toInt();
  double get progress =>
      runTimeTicks > 0 && positionTicks > 0 ? (positionTicks / runTimeTicks).clamp(0, 1).toDouble() : 0;

  Map<String, dynamic> get _tags => (raw['ImageTags'] as Map<String, dynamic>?) ?? const {};
  String? get primaryTag => _tags['Primary'] as String?;
  String? get thumbTag => _tags['Thumb'] as String?;
  String? get backdropTag {
    final b = raw['BackdropImageTags'] as List?;
    return (b != null && b.isNotEmpty) ? b.first as String : null;
  }

  String? get parentBackdropId => raw['ParentBackdropItemId'] as String?;
  String? get parentBackdropTag {
    final b = raw['ParentBackdropImageTags'] as List?;
    return (b != null && b.isNotEmpty) ? b.first as String : null;
  }

  String? get seriesPrimaryTag => raw['SeriesPrimaryImageTag'] as String?;
  String? get parentThumbId => raw['ParentThumbItemId'] as String?;
  String? get parentThumbTag => raw['ParentThumbImageTag'] as String?;

  /// "T1 · E3"
  String get episodeLabel {
    final s = parentIndexNumber, e = indexNumber;
    if (s == null && e == null) return '';
    return [if (s != null) 'T$s', if (e != null) 'E$e'].join(' · ');
  }

  void setUserData(String key, dynamic value) {
    final ud = Map<String, dynamic>.from(_ud);
    ud[key] = value;
    raw['UserData'] = ud;
  }
}

class MediaStream {
  final int index;
  final String type; // Video, Audio, Subtitle
  final String? language;
  final String? title;
  final String? codec;
  final bool isExternal;
  final bool isDefault;
  MediaStream(this.index, this.type, this.language, this.title, this.codec, this.isExternal, this.isDefault);
  factory MediaStream.fromJson(Map<String, dynamic> j) => MediaStream(
        (j['Index'] as num).toInt(),
        j['Type'] as String? ?? '',
        j['Language'] as String?,
        (j['DisplayTitle'] ?? j['Title']) as String?,
        j['Codec'] as String?,
        j['IsExternal'] == true,
        j['IsDefault'] == true,
      );
}

class MediaSource {
  final String id;
  final String? container;
  final List<MediaStream> streams;
  MediaSource(this.id, this.container, this.streams);
  factory MediaSource.fromJson(Map<String, dynamic> j) => MediaSource(
        j['Id'] as String,
        j['Container'] as String?,
        [for (final s in (j['MediaStreams'] as List? ?? const [])) MediaStream.fromJson(s)],
      );
}

class PlaybackInfo {
  final List<MediaSource> sources;
  final String playSessionId;
  PlaybackInfo(this.sources, this.playSessionId);
  factory PlaybackInfo.fromJson(Map<String, dynamic> j) => PlaybackInfo(
        [for (final s in (j['MediaSources'] as List? ?? const [])) MediaSource.fromJson(s)],
        j['PlaySessionId'] as String? ?? '',
      );
}


// ---------------------------------------------------------------------
// Idiomas
// ---------------------------------------------------------------------
final _esTitle = RegExp(r'espa|latin|castell|spanish|mexic|(^|[^a-z])lat([^a-z]|$)', caseSensitive: false);

/// ¿Esta pista (audio o subtítulo) es en español?
bool isSpanish(String? language, String? title) {
  final l = (language ?? '').toLowerCase();
  if (l == 'spa' || l == 'es' || l == 'esp' || l == 'spanish' || l == 'lat' || l.startsWith('es-') || l.startsWith('es_')) {
    return true;
  }
  return _esTitle.hasMatch(title ?? '');
}

const _langNames = {
  'spa': 'Español', 'es': 'Español', 'eng': 'Inglés', 'en': 'Inglés', 'jpn': 'Japonés', 'ja': 'Japonés',
  'kor': 'Coreano', 'ko': 'Coreano', 'fre': 'Francés', 'fra': 'Francés', 'fr': 'Francés', 'ger': 'Alemán',
  'deu': 'Alemán', 'de': 'Alemán', 'ita': 'Italiano', 'it': 'Italiano', 'por': 'Portugués', 'pt': 'Portugués',
  'chi': 'Chino', 'zho': 'Chino', 'zh': 'Chino', 'rus': 'Ruso', 'hin': 'Hindi',
};

/// Nombre legible del idioma de una pista ("Español latino", "Inglés", "Sin etiqueta").
String langName(String? language, String? title) {
  if (isSpanish(language, title)) {
    final t = (title ?? '').toLowerCase();
    return t.contains('latin') || t.contains('lat') || t.contains('mex')
        ? 'Español latino'
        : t.contains('castell') || t.contains('españa') ? 'Español (España)' : 'Español';
  }
  final l = (language ?? '').toLowerCase();
  return _langNames[l] ?? (l.isEmpty || l == 'und' ? 'Sin etiqueta' : l.toUpperCase());
}

extension ItemLanguages on Item {
  List<MediaStream> get mediaStreams => [
        for (final m in (raw['MediaStreams'] as List? ?? const []))
          MediaStream.fromJson((m as Map).cast<String, dynamic>()),
      ];
  List<MediaStream> get audioStreams => mediaStreams.where((s) => s.type == 'Audio').toList();
  List<MediaStream> get subtitleStreams => mediaStreams.where((s) => s.type == 'Subtitle').toList();

  /// null = no se sabe (sin información de pistas); true/false = tiene o no audio en español.
  bool? get hasSpanishAudio {
    final a = audioStreams;
    if (a.isEmpty) return null;
    return a.any((s) => isSpanish(s.language, s.title));
  }

  bool get hasSpanishSubs => subtitleStreams.any((s) => isSpanish(s.language, s.title));
}
