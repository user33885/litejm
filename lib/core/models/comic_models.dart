import '../network/jm_config.dart';
import 'json_parsers.dart';

class ComicSummary {
  const ComicSummary({
    required this.id,
    required this.name,
    this.author = '',
    this.description = '',
    this.categoryTitle = '',
    this.categorySubTitle = '',
    this.tags = const [],
    this.liked = false,
    this.isFavorite = false,
  });

  final String id;
  final String name;
  final String author;
  final String description;
  final String categoryTitle;
  final String categorySubTitle;
  final List<String> tags;
  final bool liked;
  final bool isFavorite;

  factory ComicSummary.fromJson(Map<String, dynamic> json) {
    final catMap = JsonParsers.asMap(json['category']);
    final catSubMap = JsonParsers.asMap(json['category_sub']);
    final authorRaw = json['author'];
    final author = authorRaw is List
        ? JsonParsers.asStringList(authorRaw).join(' / ')
        : JsonParsers.asString(authorRaw);

    return ComicSummary(
      id: JsonParsers.asString(json['id']),
      name: JsonParsers.stripHtml(JsonParsers.asString(json['name'])),
      author: author.trim(),
      description: JsonParsers.stripHtml(
        JsonParsers.asString(json['description']),
      ),
      categoryTitle: JsonParsers.asString(catMap['title']),
      categorySubTitle: JsonParsers.asString(catSubMap['title']),
      tags: JsonParsers.asStringList(json['tags']),
      liked: JsonParsers.asBool(json['liked']),
      isFavorite: JsonParsers.asBool(json['is_favorite']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'author': author,
        'description': description,
        'category': {'title': categoryTitle},
        'category_sub': {'title': categorySubTitle},
        'tags': tags,
        'liked': liked,
        'is_favorite': isFavorite,
      };
}

class AlbumEpisode {
  const AlbumEpisode({
    required this.id,
    required this.sort,
    required this.name,
  });

  final String id;
  final String sort;
  final String name;

  String get displayTitle {
    final trimmed = name.trim();
    if (trimmed.isNotEmpty) return trimmed;
    if (sort.isNotEmpty) return '第 $sort 话';
    return '章节 $id';
  }

  static List<AlbumEpisode> dedupeById(Iterable<AlbumEpisode> raw) {
    final seen = <String>{};
    final out = <AlbumEpisode>[];
    for (final ep in raw) {
      if (ep.id.isNotEmpty && seen.add(ep.id)) {
        out.add(ep);
      }
    }
    return out;
  }

  factory AlbumEpisode.fromJson(Map<String, dynamic> json) {
    return AlbumEpisode(
      id: JsonParsers.asString(json['id']),
      sort: JsonParsers.asString(json['sort']),
      name: JsonParsers.stripHtml(JsonParsers.asString(json['name'])),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'name': name,
      };
}

class AlbumDetail {
  const AlbumDetail({
    required this.id,
    required this.name,
    required this.authors,
    required this.description,
    required this.views,
    required this.likes,
    required this.totalPhotos,
    required this.commentTotal,
    required this.tags,
    required this.works,
    required this.actors,
    required this.seriesId,
    required this.episodes,
    required this.relatedList,
    required this.pubDate,
    required this.liked,
    required this.isFavorite,
  });

  final String id;
  final String name;
  final List<String> authors;
  final String description;
  final String views;
  final String likes;
  final int totalPhotos;
  final int commentTotal;
  final List<String> tags;
  final List<String> works;
  final List<String> actors;
  final String seriesId;
  final List<AlbumEpisode> episodes;
  final List<ComicSummary> relatedList;
  final String pubDate;
  final bool liked;
  final bool isFavorite;

  bool get isSingleChapter => episodes.isEmpty;

  List<AlbumEpisode> get effectiveEpisodes {
    if (episodes.isNotEmpty) return episodes;
    return [AlbumEpisode(id: id, sort: '1', name: '全一话')];
  }

  AlbumDetail copyWith({
    bool? liked,
    bool? isFavorite,
    String? likes,
  }) {
    return AlbumDetail(
      id: id,
      name: name,
      authors: authors,
      description: description,
      views: views,
      likes: likes ?? this.likes,
      totalPhotos: totalPhotos,
      commentTotal: commentTotal,
      tags: tags,
      works: works,
      actors: actors,
      seriesId: seriesId,
      episodes: episodes,
      relatedList: relatedList,
      pubDate: pubDate,
      liked: liked ?? this.liked,
      isFavorite: isFavorite ?? this.isFavorite,
    );
  }

  ComicSummary toSummary() {
    return ComicSummary(
      id: id,
      name: name,
      author: authors.join(' / '),
      description: description,
      tags: tags,
      liked: liked,
      isFavorite: isFavorite,
    );
  }

  factory AlbumDetail.fromJson(Map<String, dynamic> json) {
    final seriesRaw = JsonParsers.asList(json['series']);
    final episodes = AlbumEpisode.dedupeById(
      seriesRaw.map((e) => AlbumEpisode.fromJson(JsonParsers.asMap(e))),
    );

    final relatedRaw = JsonParsers.asList(json['related_list']);
    final related = relatedRaw
        .map((e) => ComicSummary.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();

    return AlbumDetail(
      id: JsonParsers.asString(json['id']),
      name: JsonParsers.stripHtml(JsonParsers.asString(json['name'])),
      authors: JsonParsers.asStringList(json['author']),
      description: JsonParsers.stripHtml(
        JsonParsers.asString(json['description']),
      ),
      views: JsonParsers.asString(json['total_views'], fallback: '0'),
      likes: JsonParsers.asString(json['likes'], fallback: '0'),
      totalPhotos: JsonParsers.asInt(json['total_photos']),
      commentTotal: JsonParsers.asInt(json['comment_total']),
      tags: JsonParsers.asStringList(json['tags']),
      works: JsonParsers.asStringList(json['works']),
      actors: JsonParsers.asStringList(json['actors']),
      seriesId: JsonParsers.asString(json['series_id'], fallback: '0'),
      episodes: episodes,
      relatedList: related,
      pubDate: JsonParsers.asString(json['pub_date']).isNotEmpty
          ? JsonParsers.asString(json['pub_date'])
          : JsonParsers.formatUnixDate(json['addtime']),
      liked: JsonParsers.asBool(json['liked']),
      isFavorite: JsonParsers.asBool(json['is_favorite']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'author': authors,
        'description': description,
        'total_views': views,
        'likes': likes,
        'total_photos': totalPhotos,
        'comment_total': commentTotal,
        'tags': tags,
        'works': works,
        'actors': actors,
        'series_id': seriesId,
        'series': episodes.map((e) => e.toJson()).toList(),
        'related_list': relatedList.map((e) => e.toJson()).toList(),
        'pub_date': pubDate,
        'liked': liked,
        'is_favorite': isFavorite,
      };
}

class ChapterRead {
  const ChapterRead({
    required this.id,
    required this.name,
    required this.images,
    required this.scrambleId,
    required this.seriesId,
    required this.series,
  });

  final String id;
  final String name;
  final List<String> images;
  final int scrambleId;
  final String seriesId;
  final List<AlbumEpisode> series;

  int get numericId => int.tryParse(id) ?? 0;

  factory ChapterRead.fromComicReadJson(Map<String, dynamic> json) {
    final seriesRaw = JsonParsers.asList(json['series']);
    final episodes = AlbumEpisode.dedupeById(
      seriesRaw.map((e) => AlbumEpisode.fromJson(JsonParsers.asMap(e))),
    );

    return ChapterRead(
      id: JsonParsers.asString(json['id']),
      name: JsonParsers.stripHtml(JsonParsers.asString(json['name'])),
      images: JsonParsers.asStringList(json['images']),
      scrambleId: JsonParsers.asInt(
        json['scramble_id'],
        fallback: JmConfig.defaultScrambleId,
      ),
      seriesId: JsonParsers.asString(json['series_id'], fallback: '0'),
      series: episodes,
    );
  }
}

class PromoteSection {
  const PromoteSection({
    required this.id,
    required this.title,
    required this.slug,
    required this.type,
    required this.filterVal,
    required this.content,
  });

  final String id;
  final String title;
  final String slug;
  final String type;
  final String filterVal;
  final List<ComicSummary> content;

  /// Filters out non-comic JM sections (e.g. "禁漫書庫" library / "禁漫小說"
  /// novels) whose items are not comic albums and cannot open in `/album` or
  /// `/promote_list`.
  bool get isSupportedComicSection {
    final t = type.trim().toLowerCase();
    final s = slug.trim().toLowerCase();
    if (t == 'library' || t == 'novels' || t == 'novel') return false;
    if (s == 'creator' || s == 'novels' || s == 'novel') return false;
    return content.isNotEmpty;
  }

  /// Sections backed by category filters (`category_id` / `not_in_category_id`)
  /// return empty results on `/promote_list` and must query `/categories/filter`.
  bool get usesCategoryFilter {
    final t = type.trim().toLowerCase();
    return (t == 'category_id' || t == 'not_in_category_id') &&
        slug.trim().isNotEmpty;
  }

  factory PromoteSection.fromJson(Map<String, dynamic> json) {
    final items = JsonParsers.asList(json['content'])
        .map((e) => ComicSummary.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();

    return PromoteSection(
      id: JsonParsers.asString(json['id']),
      title: JsonParsers.stripHtml(JsonParsers.asString(json['title'])),
      slug: JsonParsers.asString(json['slug']),
      type: JsonParsers.asString(json['type']),
      filterVal: JsonParsers.asString(json['filter_val']),
      content: items,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'slug': slug,
        'type': type,
        'filter_val': filterVal,
        'content': content.map((e) => e.toJson()).toList(),
      };
}

class CategoryItem {
  const CategoryItem({
    required this.id,
    required this.name,
    required this.slug,
    required this.totalAlbums,
    this.type = '',
  });

  final String id;
  final String name;
  final String slug;
  final String totalAlbums;
  final String type;

  int get totalAlbumsCount => JsonParsers.asInt(totalAlbums);

  String get effectiveFilterSlug => slug.trim().isNotEmpty ? slug.trim() : '0';

  factory CategoryItem.fromJson(Map<String, dynamic> json) {
    return CategoryItem(
      id: JsonParsers.asString(json['CID'] ?? json['id']),
      name: JsonParsers.stripHtml(JsonParsers.asString(json['name'])),
      slug: JsonParsers.asString(json['slug']),
      totalAlbums: JsonParsers.asString(json['total_albums']),
      type: JsonParsers.asString(json['type']),
    );
  }
}

class CategoryBlock {
  const CategoryBlock({
    required this.title,
    required this.tags,
  });

  final String title;
  final List<String> tags;

  factory CategoryBlock.fromJson(Map<String, dynamic> json) {
    return CategoryBlock(
      title: JsonParsers.stripHtml(JsonParsers.asString(json['title'])),
      tags: JsonParsers.asStringList(json['content']),
    );
  }
}

class CategoryOverview {
  const CategoryOverview({
    required this.categories,
    required this.blocks,
  });

  final List<CategoryItem> categories;
  final List<CategoryBlock> blocks;

  factory CategoryOverview.fromJson(Map<String, dynamic> json) {
    final cats = JsonParsers.asList(json['categories'])
        .map((e) => CategoryItem.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.name.isNotEmpty)
        .toList();
    final blocks = JsonParsers.asList(json['blocks'])
        .map((e) => CategoryBlock.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.title.isNotEmpty || e.tags.isNotEmpty)
        .toList();
    return CategoryOverview(categories: cats, blocks: blocks);
  }
}

class WeekCategory {
  const WeekCategory({
    required this.id,
    required this.time,
    required this.title,
  });

  final String id;
  final String time;
  final String title;

  String get displayLabel => title.isNotEmpty ? title : time;

  factory WeekCategory.fromJson(Map<String, dynamic> json) {
    return WeekCategory(
      id: JsonParsers.asString(json['id']),
      time: JsonParsers.asString(json['time']),
      title: JsonParsers.stripHtml(JsonParsers.asString(json['title'])),
    );
  }
}

class WeekType {
  const WeekType({
    required this.id,
    required this.title,
  });

  final String id;
  final String title;

  static const Map<String, String> _fallbackTitles = {
    'manga': '日漫',
    'hanman': '韩漫',
    'another': '其他',
  };

  factory WeekType.fromJson(Map<String, dynamic> json) {
    final id = JsonParsers.asString(json['id']).trim();
    final rawTitle = JsonParsers.stripHtml(JsonParsers.asString(json['title']));
    final resolvedTitle =
        rawTitle.isNotEmpty ? rawTitle : (_fallbackTitles[id] ?? '');
    return WeekType(
      id: id,
      title: resolvedTitle,
    );
  }
}

class WeekMeta {
  const WeekMeta({
    required this.categories,
    required this.types,
  });

  final List<WeekCategory> categories;
  final List<WeekType> types;

  factory WeekMeta.fromJson(Map<String, dynamic> json) {
    final cats = JsonParsers.asList(json['categories'])
        .map((e) => WeekCategory.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
    final types = JsonParsers.asList(json['type'])
        .map((e) => WeekType.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty && e.title.isNotEmpty)
        .toList();
    return WeekMeta(categories: cats, types: types);
  }
}

class PagedComics {
  const PagedComics({
    required this.items,
    required this.total,
    required this.page,
    this.hasMore = false,
  });

  final List<ComicSummary> items;
  final int total;
  final int page;
  final bool hasMore;
}

class SearchResult {
  const SearchResult({
    required this.items,
    required this.total,
    required this.page,
    this.redirectAlbumId,
  });

  final List<ComicSummary> items;
  final int total;
  final int page;
  final String? redirectAlbumId;

  bool get hasMore => items.isNotEmpty && page * 80 < total;
}

class CommentItem {
  const CommentItem({
    required this.cid,
    required this.uid,
    required this.username,
    required this.nickname,
    required this.content,
    required this.addTime,
    required this.likes,
    required this.isSpoiler,
    required this.replies,
  });

  final String cid;
  final String uid;
  final String username;
  final String nickname;
  final String content;
  final String addTime;
  final int likes;
  final bool isSpoiler;
  final List<CommentItem> replies;

  String get displayAuthor =>
      nickname.trim().isNotEmpty ? nickname.trim() : username.trim();

  factory CommentItem.fromJson(Map<String, dynamic> json) {
    final repliesRaw = JsonParsers.asList(json['replys']);
    final replies = repliesRaw
        .map((e) => CommentItem.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.content.isNotEmpty)
        .toList();

    return CommentItem(
      cid: JsonParsers.asString(json['CID'] ?? json['cid']),
      uid: JsonParsers.asString(json['UID'] ?? json['uid']),
      username: JsonParsers.asString(json['username']),
      nickname: JsonParsers.asString(json['nickname']),
      content: JsonParsers.stripHtml(JsonParsers.asString(json['content'])),
      addTime: JsonParsers.asString(json['addtime']),
      likes: JsonParsers.asInt(json['likes']),
      isSpoiler: JsonParsers.asBool(json['spoiler']),
      replies: replies,
    );
  }
}

class PagedComments {
  const PagedComments({
    required this.items,
    required this.total,
    required this.page,
  });

  final List<CommentItem> items;
  final int total;
  final int page;

  bool get hasMore => items.isNotEmpty && page * 10 < total;
}
