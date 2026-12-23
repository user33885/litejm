import 'package:flutter_test/flutter_test.dart';
import 'package:litejm/core/crypto/jm_crypto.dart';
import 'package:litejm/core/crypto/jm_scramble.dart';
import 'package:litejm/core/models/comic_models.dart';
import 'package:litejm/core/models/json_parsers.dart';
import 'package:litejm/core/models/user_models.dart';
import 'package:litejm/core/network/domain_manager.dart';
import 'package:litejm/core/network/jm_config.dart';
import 'package:litejm/core/network/jm_http_client.dart';

void main() {
  group('JmCrypto', () {
    test('AES-256-ECB round-trip with UTF-8 Chinese text and leading junk', () {
      const ts = '1766000000';
      const plain = '{"code":200,"name":"测试漫画作品","list":[1,2,3]}';
      final enc = JmCrypto.encodeRespData(plain, ts);
      expect(JmCrypto.decodeRespData(enc, ts), plain);

      // Verify leading non-ASCII garbage stripping (seen on BytePlus domain files).
      final withPrefix = '\uFEFF\u4E2D$enc\n';
      expect(JmCrypto.decodeRespData(withPrefix, ts), plain);
    });

    test('AES-256-ECB handles exact 16-byte multiple payload', () {
      const ts = '1700000000';
      const plain = '0123456789abcdef'; // 16 bytes -> full 16-byte PKCS7 block
      final enc = JmCrypto.encodeRespData(plain, ts);
      expect(JmCrypto.decodeRespData(enc, ts), plain);
    });

    test('buildTokenHeaders formats tokenparam and MD5 token properly', () {
      const ts = '1700566805';
      final h = JmCrypto.buildTokenHeaders(
        ts,
        version: '2.1.15',
        secret: '185Hcomic3PAPP7R',
      );
      expect(h.tokenParam, '1700566805,2.1.15');
      expect(h.token.length, 32);
      expect(h.token, JmCrypto.md5Hex('1700566805185Hcomic3PAPP7R'));
    });

    test('extractJsonObject survives BOM and prepended PHP warning text', () {
      const raw = '\uFEFFWarning: undefined index\n{"code": 200, "data": "abc"}';
      final parsed = JmCrypto.extractJsonObject(raw);
      expect(parsed['code'], 200);
      expect(parsed['data'], 'abc');
    });
  });

  group('JmScramble', () {
    test('matches Python reference get_num on all 8 boundary vectors', () {
      const vectors = [
        (220980, 200000, '00001', 0),
        (220980, 250000, '00001', 10),
        (220980, 300000, '00001', 16),
        (220980, 421925, '00005', 14),
        (220980, 421926, '00005', 4),
        (220980, 500000, '00012', 2),
        (220980, 1234567, '00099', 6),
        (220980, 287234, '00001', 12),
      ];
      for (final (sid, aid, stem, expected) in vectors) {
        expect(
          JmScramble.getScrambleNum(
            scrambleId: sid,
            photoId: aid,
            filenameWithoutExt: stem,
          ),
          expected,
          reason: 'Vector ($sid, $aid, $stem)',
        );
      }
    });

    test('computeSliceMappings partitions source and dest rows with zero gaps or overlaps', () {
      for (final height in [100, 103, 777, 1280, 1923, 2507]) {
        for (final numSlices in [0, 1, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20]) {
          final slices = JmScramble.computeSliceMappings(
            imageHeight: height,
            numSlices: numSlices,
          );
          expect(slices, isNotEmpty);

          final srcCovered = List<bool>.filled(height, false);
          final dstCovered = List<bool>.filled(height, false);
          var sumHeight = 0;

          for (final s in slices) {
            expect(s.height, greaterThan(0));
            sumHeight += s.height;
            for (var y = s.srcTop; y < s.srcTop + s.height; y++) {
              expect(srcCovered[y], isFalse, reason: 'Duplicate src row $y');
              srcCovered[y] = true;
            }
            for (var y = s.dstTop; y < s.dstTop + s.height; y++) {
              expect(dstCovered[y], isFalse, reason: 'Duplicate dst row $y');
              dstCovered[y] = true;
            }
          }

          expect(sumHeight, height);
          expect(srcCovered.every((v) => v), isTrue);
          expect(dstCovered.every((v) => v), isTrue);
        }
      }
    });

    test('extractFilenameStem handles extensions, paths, and query strings', () {
      expect(JmScramble.extractFilenameStem('00001.webp'), '00001');
      expect(
        JmScramble.extractFilenameStem('https://cdn/media/photos/123/00042.jpg?v=2'),
        '00042',
      );
    });
  });

  group('JmConfig & Defensive Parsers', () {
    test('tryParseJmId parses numeric IDs, JM prefix, and URLs', () {
      expect(JmConfig.tryParseJmId('422866'), '422866');
      expect(JmConfig.tryParseJmId('JM422866'), '422866');
      expect(JmConfig.tryParseJmId('jm10086'), '10086');
      expect(JmConfig.tryParseJmId('https://18comic.vip/album/350234/'), '350234');
      expect(JmConfig.tryParseJmId('https://example.com/photo/99901'), '99901');
      expect(JmConfig.tryParseJmId('normal search keyword'), isNull);
    });

    test('parseDiscoveredServerList handles Server strings and jm3_Server 2D arrays', () {
      final parsed = JmConfig.parseDiscoveredServerList({
        'Server': ['www.cdnutc.club', 'https://www.cdngwc.net/'],
        'jm3_Server': [
          ['www.cdnutc.club', '線路1'],
          ['www.cdnbtd.me', '線路5'],
          ['[invalid domain]', 'bad'],
        ],
      });
      expect(parsed, ['www.cdnutc.club', 'www.cdngwc.net', 'www.cdnbtd.me']);
    });

    test('Models survive mixed int/String/null payloads without type errors', () {
      final album = AlbumDetail.fromJson({
        'id': 287234,
        'name': 'Title &amp; Test<br>Line2',
        'author': ['Author A'],
        'description': null,
        'total_views': 12345,
        'likes': '99',
        'total_photos': '35',
        'comment_total': null,
        'tags': 'Tag1 Tag2',
        'works': [],
        'actors': null,
        'series_id': 0,
        'series': [],
        'related_list': [
          {'id': 111, 'name': 'Rel 1', 'author': ['Auth']},
        ],
        'addtime': '1700000000',
        'liked': 1,
        'is_favorite': 'false',
      });

      expect(album.id, '287234');
      expect(album.name, 'Title & Test\nLine2');
      expect(album.totalPhotos, 35);
      expect(album.tags, ['Tag1', 'Tag2']);
      expect(album.liked, isTrue);
      expect(album.isFavorite, isFalse);
      expect(album.effectiveEpisodes.length, 1);
      expect(album.relatedList.first.id, '111');
      expect(JsonParsers.stripHtml('<b>Hello</b> &nbsp; World'), 'Hello   World');
    });

    test('WeekMeta filters out empty-title types and recovers hanman title', () {
      final meta = WeekMeta.fromJson({
        'categories': [
          {'id': '270', 'time': '12.18', 'title': '2026第270期'},
        ],
        'type': [
          {'id': 'manga', 'title': '日漫'},
          {'id': 'another', 'title': '其他'},
          {'id': 'hanman', 'title': ''},
          {'id': 'empty', 'title': ''},
        ],
      });
      expect(meta.types.map((e) => e.id).toList(), ['manga', 'another', 'hanman']);
      expect(meta.types.map((e) => e.title).toList(), ['日漫', '其他', '韩漫']);
    });

    test('PromoteSection filters out non-comic library/novels and detects category-backed sections', () {
      const dummyComic = ComicSummary(id: '100', name: 'Sample');
      const library = PromoteSection(
        id: '1001',
        title: '禁漫書庫',
        slug: 'creator',
        type: 'library',
        filterVal: '',
        content: [dummyComic],
      );
      const novels = PromoteSection(
        id: '1002',
        title: '禁漫小說',
        slug: 'novels',
        type: 'novels',
        filterVal: '',
        content: [dummyComic],
      );
      const hanman = PromoteSection(
        id: '999',
        title: '韓漫更新',
        slug: 'hanman',
        type: 'category_id',
        filterVal: '',
        content: [dummyComic],
      );
      const jmGroup = PromoteSection(
        id: '998',
        title: '禁漫漢化組',
        slug: '禁漫漢化組',
        type: 'not_in_category_id',
        filterVal: '',
        content: [dummyComic],
      );
      const regularPromote = PromoteSection(
        id: '26',
        title: '連載更新',
        slug: '',
        type: 'promote',
        filterVal: '',
        content: [dummyComic],
      );

      expect(library.isSupportedComicSection, isFalse);
      expect(novels.isSupportedComicSection, isFalse);
      expect(hanman.isSupportedComicSection, isTrue);
      expect(hanman.usesCategoryFilter, isTrue);
      expect(jmGroup.isSupportedComicSection, isTrue);
      expect(jmGroup.usesCategoryFilter, isTrue);
      expect(regularPromote.isSupportedComicSection, isTrue);
      expect(regularPromote.usesCategoryFilter, isFalse);
    });

    test('JmConfig.categoryOptions uses only live-valid slugs and CategoryItem parses type/count', () {
      final ids = JmConfig.categoryOptions.map((c) => c.id).toList();
      expect(ids, containsAll(['0', 'doujin', 'single', 'short', 'another', 'hanman', 'meiman', 'another_cosplay', '3D', '禁漫漢化組']));
      expect(ids, isNot(contains('doujin_cosplay')));
      expect(ids, isNot(contains('english_site')));

      final latestCat = CategoryItem.fromJson({'name': '最新A漫', 'slug': '', 'total_albums': 0});
      expect(latestCat.effectiveFilterSlug, '0');
      expect(latestCat.totalAlbumsCount, 0);

      final cosCat = CategoryItem.fromJson({
        'name': 'Cosplay',
        'slug': 'another_cosplay',
        'type': 'search',
        'total_albums': '0',
      });
      expect(cosCat.type, 'search');
      expect(cosCat.effectiveFilterSlug, 'another_cosplay');
      expect(cosCat.totalAlbumsCount, 0);
    });

    test('AppSettingsData defaults privacyBlur to false', () {
      const defaults = AppSettingsData();
      expect(defaults.privacyBlur, isFalse);
      expect(AppSettingsData.fromJson(const {}).privacyBlur, isFalse);
      expect(AppSettingsData.fromJson({'privacyBlur': true}).privacyBlur, isTrue);
    });

    test('JmHttpClient preserves active AVS cookie against empty guest overwrite', () {
      final http = JmHttpClient();
      http.setCookies({'AVS': 'logged_in_session_123'});
      http.ingestSetCookieHeaders([
        'ipcountry=TW; path=/',
        'AVS=; path=/',
        'AVS=deleted; path=/',
      ]);
      expect(http.cookies['AVS'], 'logged_in_session_123');
      expect(http.cookies['ipcountry'], 'TW');
    });

    test('DomainManager demotes failing CDN and API domains to tail', () {
      final dm = DomainManager(httpClient: JmHttpClient());
      final initialFirstImg = dm.allImageDomains.first;
      dm.demoteImageDomain(initialFirstImg);
      expect(dm.allImageDomains.first, isNot(initialFirstImg));
      expect(dm.allImageDomains.last, initialFirstImg);

      final initialFirstApi = dm.allApiDomains.first;
      dm.demoteApiDomain(initialFirstApi);
      expect(dm.allApiDomains.first, isNot(initialFirstApi));
      expect(dm.allApiDomains.last, initialFirstApi);
    });

    test('DomainManager validates custom hosts and switches away when active custom domain is removed', () {
      final dm = DomainManager(httpClient: JmHttpClient());
      expect(dm.addCustomApiDomain('not a valid host!'), isFalse);
      expect(dm.addCustomApiDomain('https://custom.api.example.com/'), isTrue);
      dm.setActiveApiDomain('custom.api.example.com');
      expect(dm.activeApiDomain, 'custom.api.example.com');

      dm.removeCustomApiDomain('custom.api.example.com');
      expect(dm.activeApiDomain, isNot('custom.api.example.com'));
      expect(dm.allApiDomains, isNot(contains('custom.api.example.com')));

      expect(dm.addCustomImageDomain('bad host'), isFalse);
      expect(dm.addCustomImageDomain('cdn.custom.example.com'), isTrue);
      dm.setActiveImageDomain('cdn.custom.example.com');
      dm.removeCustomImageDomain('cdn.custom.example.com');
      expect(dm.activeImageDomain, isNot('cdn.custom.example.com'));
      expect(dm.allImageDomains, isNot(contains('cdn.custom.example.com')));
    });

    test('AlbumEpisode.dedupeById removes duplicate chapter IDs while preserving order', () {
      final list = AlbumEpisode.dedupeById(const [
        AlbumEpisode(id: '100', sort: '1', name: '第1话'),
        AlbumEpisode(id: '100', sort: '1', name: '第1话'),
        AlbumEpisode(id: '101', sort: '2', name: '第2话'),
        AlbumEpisode(id: '', sort: '3', name: '无效'),
      ]);
      expect(list.map((e) => e.id).toList(), ['100', '101']);
    });
  });
}
