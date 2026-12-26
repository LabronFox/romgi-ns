import 'rom_entry.dart';

/// Colour/quality band derived from a Metacritic score.
///
/// [high] is the "green" band (>= 85), [mid] "amber" (>= 70), and [low]
/// "grey" (below 70 or unknown).
enum ScoreTier { low, mid, high }

/// A catalog entry joined with its row from the `scores` table.
class ScoredEntry {
  static const int highScoreThreshold = 85;
  static const int midScoreThreshold = 70;

  final RomEntry entry;
  final int? metacritic;
  final double? userRating;
  final int? playtimeHours;
  final String? genres;
  final String? released;

  const ScoredEntry({
    required this.entry,
    this.metacritic,
    this.userRating,
    this.playtimeHours,
    this.genres,
    this.released,
  });

  bool get hasMetacritic => metacritic != null;

  /// Badge text for the Metacritic score, or an em dash when unknown.
  String get scoreLabel => metacritic?.toString() ?? '—';

  /// Parsed genre tokens from the comma- or `||`-separated [genres] string.
  List<String> get genreList {
    final raw = genres;
    if (raw == null || raw.trim().isEmpty) return const [];
    return raw
        .split(RegExp(r',|\|\|'))
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty)
        .toList();
  }

  static ScoreTier tierForScore(int? score) {
    if (score == null) return ScoreTier.low;
    if (score >= highScoreThreshold) return ScoreTier.high;
    if (score >= midScoreThreshold) return ScoreTier.mid;
    return ScoreTier.low;
  }

  ScoreTier get scoreTier => tierForScore(metacritic);

  /// Build from a joined `entries e JOIN scores s` row. Missing score
  /// columns (NULL) become null fields; missing entry fields fall back
  /// to safe empties so an old/incomplete row cannot crash the list.
  factory ScoredEntry.fromRow(Map<String, Object?> row) {
    final genresRaw = (row['genres'] as String?)?.trim();
    final releasedRaw = (row['released'] as String?)?.trim();
    return ScoredEntry(
      entry: RomEntry(
        slug: row['slug'] as String? ?? '',
        romId: row['rom_id'] as String?,
        title: row['title'] as String? ?? '',
        platform: row['platform'] as String? ?? '',
        boxartUrl: row['boxart_url'] as String?,
        raGameId: _asInt(row['ra_game_id']),
        raNumAchievements: _asInt(row['ra_num_achievements']),
        regions: const [],
        links: const [],
      ),
      metacritic: _asInt(row['metacritic']),
      userRating: _asDouble(row['user_rating']),
      playtimeHours: _asInt(row['playtime']),
      genres: (genresRaw == null || genresRaw.isEmpty) ? null : genresRaw,
      released: (releasedRaw == null || releasedRaw.isEmpty)
          ? null
          : releasedRaw,
    );
  }

  static int? _asInt(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  static double? _asDouble(Object? value) {
    if (value == null) return null;
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }
}
