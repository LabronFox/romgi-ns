import 'package:flutter_test/flutter_test.dart';
import 'package:romgi/services/rom_database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _InMemoryRomDb extends RomDatabaseService {
  _InMemoryRomDb(this._db);
  final Database _db;

  @override
  Future<Database> get database async => _db;
}

Future<Database> _seedWithScores() async {
  sqfliteFfiInit();
  final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
  await db.execute('''
    CREATE TABLE entries (
      slug TEXT PRIMARY KEY,
      rom_id TEXT,
      title TEXT NOT NULL,
      platform TEXT NOT NULL,
      boxart_url TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE scores (
      slug TEXT PRIMARY KEY,
      metacritic INTEGER,
      user_rating REAL,
      playtime INTEGER,
      genres TEXT,
      released TEXT
    )
  ''');

  final entries = [
    ['zelda-botw', 'Breath of the Wild', 'switch'],
    ['mario-odyssey', 'Super Mario Odyssey', 'switch'],
    ['celeste', 'Celeste', 'switch'],
    ['hades', 'Hades', 'pc'],
    ['doom', 'DOOM', 'pc'],
    ['portal', 'Portal', 'pc'],
    ['unknown-score', 'Unscored Game', 'switch'],
    ['persona-5', 'Persona 5', 'ps3'],
    ['multiplayer', 'Multiplayer Only', 'pc'],
    ['no-scores-row', 'No Scores Row', 'switch'],
  ];
  for (final e in entries) {
    await db.insert('entries', {
      'slug': e[0],
      'rom_id': 'rom-${e[0]}',
      'title': e[1],
      'platform': e[2],
      'boxart_url': 'https://example.test/${e[0]}.jpg',
    });
  }

  final scores = [
    ['zelda-botw', 97, 4.7, 50, 'Action,Adventure', '2017-03-03'],
    ['mario-odyssey', 97, 4.5, 15, 'Platformer,Adventure', '2017-10-27'],
    ['celeste', 92, null, 8, 'Platformer,Indie', '2018-01-25'],
    ['hades', 93, 4.9, 20, 'Action||Roguelike', '2020-09-17'],
    ['doom', 85, 4.0, 12, 'Action, FPS', '2016-05-13'],
    ['portal', 90, 4.8, null, 'Puzzle', '2007-10-10'],
    ['unknown-score', null, 3.0, 10, 'Action', null],
    ['persona-5', 93, null, 100, 'RPG', '2017-04-04'],
    ['multiplayer', 88, 4.1, 0, 'Action', '2020-01-01'],
  ];
  for (final s in scores) {
    await db.insert('scores', {
      'slug': s[0],
      'metacritic': s[1],
      'user_rating': s[2],
      'playtime': s[3],
      'genres': s[4],
      'released': s[5],
    });
  }
  return db;
}

Future<Database> _seedOldCatalog() async {
  sqfliteFfiInit();
  final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
  await db.execute('''
    CREATE TABLE entries (
      slug TEXT PRIMARY KEY,
      rom_id TEXT,
      title TEXT NOT NULL,
      platform TEXT NOT NULL,
      boxart_url TEXT
    )
  ''');
  await db.insert('entries', {
    'slug': 'old-entry',
    'rom_id': 'rom-old',
    'title': 'Old Entry',
    'platform': 'switch',
    'boxart_url': null,
  });
  return db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('getBestEntries with scores table', () {
    late Database db;
    late _InMemoryRomDb service;

    setUp(() async {
      db = await _seedWithScores();
      service = _InMemoryRomDb(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('orders by metacritic then user rating, excluding unscored', () async {
      final rows = await service.getBestEntries();
      expect(rows.map((r) => r.entry.slug), [
        'zelda-botw',
        'mario-odyssey',
        'hades',
        'persona-5',
        'celeste',
        'portal',
        'multiplayer',
        'doom',
      ]);
      expect(service.hasScoresTable, isTrue);
      final zelda = rows.first;
      expect(zelda.entry.title, 'Breath of the Wild');
      expect(zelda.metacritic, 97);
      expect(zelda.userRating, 4.7);
      expect(zelda.playtimeHours, 50);
      expect(zelda.released, '2017-03-03');
      expect(zelda.entry.regions, isEmpty);
      expect(zelda.entry.links, isEmpty);
    });

    test('filters by platform', () async {
      final rows = await service.getBestEntries(platform: 'switch');
      expect(rows.map((r) => r.entry.slug), [
        'zelda-botw',
        'mario-odyssey',
        'celeste',
      ]);
    });

    test('filters by minimum score', () async {
      final rows = await service.getBestEntries(minScore: 90);
      expect(rows.map((r) => r.entry.slug), [
        'zelda-botw',
        'mario-odyssey',
        'hades',
        'persona-5',
        'celeste',
        'portal',
      ]);
    });

    test('filters by short playtime, excluding null and zero', () async {
      final rows = await service.getBestEntries(maxPlaytimeHours: 15);
      expect(rows.map((r) => r.entry.slug), [
        'mario-odyssey',
        'celeste',
        'doom',
      ]);
    });

    test('matches comma and pipe-pipe genres, ignoring comma-space', () async {
      expect(
        (await service.getBestEntries(genre: 'Action'))
            .map((r) => r.entry.slug),
        ['zelda-botw', 'hades', 'multiplayer', 'doom'],
      );
      expect(
        (await service.getBestEntries(genre: 'Adventure'))
            .map((r) => r.entry.slug),
        ['zelda-botw', 'mario-odyssey'],
      );
      expect(
        (await service.getBestEntries(genre: 'Roguelike'))
            .map((r) => r.entry.slug),
        ['hades'],
      );
      expect(
        (await service.getBestEntries(genre: 'FPS')).map((r) => r.entry.slug),
        ['doom'],
      );
    });

    test('combines filters', () async {
      final rows = await service.getBestEntries(
        platform: 'switch',
        minScore: 90,
        maxPlaytimeHours: 20,
      );
      expect(rows.map((r) => r.entry.slug), [
        'mario-odyssey',
        'celeste',
      ]);
    });

    test('paginates with limit and offset', () async {
      final page1 = await service.getBestEntries(limit: 2, offset: 0);
      expect(page1.map((r) => r.entry.slug), ['zelda-botw', 'mario-odyssey']);
      final page2 = await service.getBestEntries(limit: 2, offset: 2);
      expect(page2.map((r) => r.entry.slug), ['hades', 'persona-5']);
    });

    test('getScorePlatforms returns distinct scored platforms', () async {
      expect(await service.getScorePlatforms(), ['pc', 'ps3', 'switch']);
    });

    test('getScoreGenres returns distinct tokens from both separators',
        () async {
      final genres = await service.getScoreGenres();
      expect(
        genres,
        containsAll([
          'Action',
          'Adventure',
          'FPS',
          'Indie',
          'Platformer',
          'Puzzle',
          'RPG',
          'Roguelike',
        ]),
      );
      expect(genres.toSet().length, genres.length);
    });

    test('getScoreForSlug returns the row and null for unknown slugs', () async {
      final hades = await service.getScoreForSlug('hades');
      expect(hades, isNotNull);
      expect(hades!.entry.title, 'Hades');
      expect(hades.metacritic, 93);
      expect(hades.userRating, 4.9);
      expect(hades.playtimeHours, 20);
      expect(hades.genres, 'Action||Roguelike');
      expect(hades.released, '2020-09-17');

      expect(await service.getScoreForSlug('does-not-exist'), isNull);
    });
  });

  group('old catalog without scores table', () {
    late Database db;
    late _InMemoryRomDb service;

    setUp(() async {
      db = await _seedOldCatalog();
      service = _InMemoryRomDb(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('degrades to empty results without throwing', () async {
      expect(service.hasScoresTable, isFalse);
      expect(await service.getBestEntries(), isEmpty);
      expect(service.hasScoresTable, isFalse);
      expect(await service.getScorePlatforms(), isEmpty);
      expect(await service.getScoreGenres(), isEmpty);
      expect(await service.getScoreForSlug('old-entry'), isNull);
    });
  });
}
