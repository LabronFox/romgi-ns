import 'package:flutter_test/flutter_test.dart';
import 'package:romgi/models/models.dart';

void main() {
  group('ScoredEntry.fromRow', () {
    test('parses entry fields and score columns', () {
      final scored = ScoredEntry.fromRow({
        'slug': 'zelda-botw',
        'rom_id': 'rom-1',
        'title': 'Breath of the Wild',
        'platform': 'switch',
        'boxart_url': 'https://example.test/botw.jpg',
        'metacritic': 97,
        'user_rating': 4.7,
        'playtime': 50,
        'genres': 'Action,Adventure',
        'released': '2017-03-03',
      });

      expect(scored.entry.slug, 'zelda-botw');
      expect(scored.entry.romId, 'rom-1');
      expect(scored.entry.title, 'Breath of the Wild');
      expect(scored.entry.platform, 'switch');
      expect(scored.entry.boxartUrl, 'https://example.test/botw.jpg');
      expect(scored.entry.regions, isEmpty);
      expect(scored.entry.links, isEmpty);
      expect(scored.metacritic, 97);
      expect(scored.userRating, 4.7);
      expect(scored.playtimeHours, 50);
      expect(scored.genres, 'Action,Adventure');
      expect(scored.released, '2017-03-03');
      expect(scored.hasMetacritic, isTrue);
      expect(scored.scoreLabel, '97');
    });

    test('handles NULL score columns', () {
      final scored = ScoredEntry.fromRow({
        'slug': 'unscored',
        'rom_id': null,
        'title': 'Unscored',
        'platform': 'pc',
        'boxart_url': null,
        'metacritic': null,
        'user_rating': null,
        'playtime': null,
        'genres': null,
        'released': null,
      });

      expect(scored.entry.romId, isNull);
      expect(scored.entry.boxartUrl, isNull);
      expect(scored.metacritic, isNull);
      expect(scored.userRating, isNull);
      expect(scored.playtimeHours, isNull);
      expect(scored.genres, isNull);
      expect(scored.released, isNull);
      expect(scored.hasMetacritic, isFalse);
      expect(scored.scoreLabel, '—');
      expect(scored.genreList, isEmpty);
      expect(scored.scoreTier, ScoreTier.low);
    });

    test('handles numeric coercion and blank strings', () {
      final scored = ScoredEntry.fromRow({
        'slug': 'coerced',
        'title': 'Coerced',
        'platform': 'pc',
        'metacritic': '84',
        'user_rating': 4,
        'playtime': '12',
        'genres': '  ',
        'released': '  ',
      });

      expect(scored.metacritic, 84);
      expect(scored.userRating, 4.0);
      expect(scored.playtimeHours, 12);
      expect(scored.genres, isNull);
      expect(scored.released, isNull);
    });
  });

  group('scoreLabel and thresholds', () {
    test('scoreLabel uses the numeric score', () {
      ScoredEntry scored(int? score) => ScoredEntry(
            entry: const RomEntry(
              slug: 's',
              title: 'T',
              platform: 'pc',
              regions: [],
              links: [],
            ),
            metacritic: score,
          );

      expect(scored(100).scoreLabel, '100');
      expect(scored(0).scoreLabel, '0');
      expect(scored(null).scoreLabel, '—');
    });

    test('tierForScore maps boundaries to high/mid/low', () {
      expect(ScoredEntry.tierForScore(null), ScoreTier.low);
      expect(ScoredEntry.tierForScore(0), ScoreTier.low);
      expect(ScoredEntry.tierForScore(69), ScoreTier.low);
      expect(ScoredEntry.tierForScore(70), ScoreTier.mid);
      expect(ScoredEntry.tierForScore(84), ScoreTier.mid);
      expect(ScoredEntry.tierForScore(85), ScoreTier.high);
      expect(ScoredEntry.tierForScore(100), ScoreTier.high);
    });
  });

  group('genreList', () {
    test('splits comma and pipe-pipe separators', () {
      ScoredEntry withGenres(String? genres) => ScoredEntry(
            entry: const RomEntry(
              slug: 's',
              title: 'T',
              platform: 'pc',
              regions: [],
              links: [],
            ),
            genres: genres,
          );

      expect(withGenres('Action,Adventure').genreList, ['Action', 'Adventure']);
      expect(withGenres('Action, Adventure').genreList, ['Action', 'Adventure']);
      expect(withGenres('Action||Roguelike').genreList, ['Action', 'Roguelike']);
      expect(withGenres('Action,||,Adventure').genreList, ['Action', 'Adventure']);
      expect(withGenres(null).genreList, isEmpty);
      expect(withGenres('').genreList, isEmpty);
    });
  });
}
