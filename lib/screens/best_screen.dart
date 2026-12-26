import 'dart:math';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/models.dart';
import '../providers/providers.dart';
import '../utils/utils.dart';
import '../widgets/error_view.dart';
import 'entry_detail_screen.dart';

/// Metacritic-ranked discovery screen ("Best of" tab).
class BestScreen extends ConsumerStatefulWidget {
  const BestScreen({super.key});

  @override
  ConsumerState<BestScreen> createState() => _BestScreenState();
}

class _BestScreenState extends ConsumerState<BestScreen> {
  static const int _pageSize = 60;
  static const int _shortMaxHours = 15;

  bool _initializing = true;
  bool _hasScores = true;
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  Object? _error;

  String? _platform;
  bool _shortOnly = false;
  int? _minScore;

  List<String> _platforms = const [];
  final List<ScoredEntry> _entries = [];
  int _requestId = 0;
  // Collapse catalog variants of one game (Beta, Rev 1, GameCube, ...).
  final Set<String> _seenKeys = {};
  int _rawOffset = 0;

  bool get _hasActiveFilters =>
      _platform != null || _shortOnly || _minScore != null;

  @override
  void initState() {
    super.initState();
    _init(initial: true);
  }

  Future<void> _init({bool initial = false}) async {
    _requestId++;
    if (!initial) {
      setState(() {
        _initializing = true;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    }
    try {
      final db = ref.read(romDatabaseProvider);
      final platforms = await db.getScorePlatforms();
      if (!mounted) return;
      setState(() {
        _platforms = platforms;
        _hasScores = db.hasScoresTable;
        _initializing = false;
      });
      if (_hasScores) {
        await _reload();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _error = error;
      });
    }
  }

  Future<void> _reload() async {
    final requestId = ++_requestId;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
      _entries.clear();
      _hasMore = true;
    });
    try {
      final db = ref.read(romDatabaseProvider);
      final rows = await db.getBestEntries(
        platform: _platform,
        minScore: _minScore,
        maxPlaytimeHours: _shortOnly ? _shortMaxHours : null,
        limit: _pageSize,
        offset: 0,
      );
      if (!mounted || requestId != _requestId) return;
      final fresh = <ScoredEntry>[];
      final keys = <String>{};
      for (final row in rows) {
        if (keys.add(scoredTitleKey(row.entry.title))) fresh.add(row);
      }
      setState(() {
        _entries
          ..clear()
          ..addAll(fresh);
        _seenKeys
          ..clear()
          ..addAll(keys);
        _rawOffset = rows.length;
        _hasMore = rows.length == _pageSize;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    final requestId = _requestId;
    setState(() => _loadingMore = true);
    try {
      final db = ref.read(romDatabaseProvider);
      final rows = await db.getBestEntries(
        platform: _platform,
        minScore: _minScore,
        maxPlaytimeHours: _shortOnly ? _shortMaxHours : null,
        limit: _pageSize,
        offset: _rawOffset,
      );
      if (!mounted || requestId != _requestId) return;
      final fresh = <ScoredEntry>[];
      for (final row in rows) {
        if (_seenKeys.add(scoredTitleKey(row.entry.title))) fresh.add(row);
      }
      setState(() {
        _entries.addAll(fresh);
        _rawOffset += rows.length;
        _hasMore = rows.length == _pageSize;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() => _loadingMore = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ErrorUtils.getUserFriendlyMessage(error))),
      );
    }
  }

  Future<void> _surpriseMe() async {
    try {
      final db = ref.read(romDatabaseProvider);
      final pool = await db.getBestEntries(
        platform: _platform,
        minScore: _minScore,
        maxPlaytimeHours: _shortOnly ? _shortMaxHours : null,
        limit: 200,
        offset: 0,
      );
      if (!mounted) return;
      if (pool.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No scored entries match these filters'),
          ),
        );
        return;
      }
      final unique = <ScoredEntry>[];
      final poolKeys = <String>{};
      for (final row in pool) {
        if (poolKeys.add(scoredTitleKey(row.entry.title))) unique.add(row);
      }
      final pick = unique[Random().nextInt(unique.length)];
      _openEntry(pick.entry.slug);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ErrorUtils.getUserFriendlyMessage(error))),
      );
    }
  }

  void _selectPlatform(String? value) {
    if (_platform == value) return;
    setState(() => _platform = value);
    _reload();
  }

  void _clearFilters() {
    setState(() {
      _platform = null;
      _shortOnly = false;
      _minScore = null;
    });
    _reload();
  }

  void _openEntry(String slug) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => EntryDetailScreen(slug: slug)),
    );
  }

  Widget _scoreChip(String label, int? value) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: _minScore == value,
        visualDensity: VisualDensity.compact,
        onSelected: (_) {
          if (_minScore == value) return;
          setState(() => _minScore = value);
          _reload();
        },
      ),
    );
  }

  Widget _buildFilters() {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Column(
        children: [
          SizedBox(
            height: 40,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('All'),
                      selected: _platform == null,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => _selectPlatform(null),
                    ),
                  ),
                  for (final platform in _platforms)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(PlatformNames.getDisplayName(platform)),
                        selected: _platform == platform,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => _selectPlatform(platform),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(
            height: 40,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: const Text('Short (≤15h)'),
                      selected: _shortOnly,
                      visualDensity: VisualDensity.compact,
                      onSelected: (selected) {
                        setState(() => _shortOnly = selected);
                        _reload();
                      },
                    ),
                  ),
                  _scoreChip('Any', null),
                  _scoreChip('75+', 75),
                  _scoreChip('85+', 85),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessage({
    required IconData icon,
    required String message,
    String? subtitle,
    Widget? action,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 56, color: Colors.grey),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: 16),
              action,
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFooter() {
    if (!_hasMore) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: Text(
            'Showing all ${_entries.length} scored entries',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: _loadingMore
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : OutlinedButton.icon(
                onPressed: _loadMore,
                icon: const Icon(Icons.expand_more),
                label: const Text('Load more'),
              ),
      ),
    );
  }

  Widget _buildBody() {
    if (_initializing) {
      return const Center(child: CircularProgressIndicator());
    }

    if (!_hasScores) {
      return _buildMessage(
        icon: Icons.leaderboard_outlined,
        message: 'This catalog has no scores yet — update the catalog',
        subtitle: 'Update the catalog in Settings to see Metacritic picks.',
      );
    }

    if (_loading && _entries.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null && _entries.isEmpty) {
      return ErrorView(error: _error, onRetry: () => _init());
    }

    if (_entries.isEmpty) {
      return _buildMessage(
        icon: Icons.emoji_events_outlined,
        message: 'No scored entries match these filters',
        action: _hasActiveFilters
            ? TextButton(
                onPressed: _clearFilters,
                child: const Text('Clear filters'),
              )
            : null,
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _entries.length == 1
                  ? '1 scored entry'
                  : '${_entries.length} scored entries',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
            itemCount: _entries.length + 1,
            itemBuilder: (context, index) {
              if (index >= _entries.length) {
                return _buildFooter();
              }
              final scored = _entries[index];
              return _ScoredTile(
                scored: scored,
                onTap: () => _openEntry(scored.entry.slug),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Best of'),
            Text(
              'Metacritic picks from the catalog',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: _hasScores && !_initializing
          ? FloatingActionButton.extended(
              onPressed: _surpriseMe,
              icon: const Icon(Icons.casino_outlined),
              label: const Text('Surprise me'),
            )
          : null,
      body: Column(
        children: [
          if (_hasScores && !_initializing) _buildFilters(),
          const Divider(height: 1),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }
}

class _ScoredTile extends StatelessWidget {
  final ScoredEntry scored;
  final VoidCallback onTap;

  const _ScoredTile({required this.scored, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = scored.entry;
    final genres = scored.genreList;
    final releasedYear = scored.released != null &&
            scored.released!.length >= 4
        ? scored.released!.substring(0, 4)
        : scored.released;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: _boxart(context, entry.boxartUrl),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            PlatformNames.getDisplayName(entry.platform),
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                        if (scored.playtimeHours != null)
                          Text(
                            '${scored.playtimeHours} h',
                            style: theme.textTheme.bodySmall,
                          ),
                        if (releasedYear != null && releasedYear.isNotEmpty)
                          Text(
                            releasedYear,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    if (genres.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        genres.join(', '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _ScoreBadge(scored: scored),
            ],
          ),
        ),
      ),
    );
  }

  Widget _boxart(BuildContext context, String? url) {
    if (url == null || url.isEmpty) {
      return Container(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: const Icon(Icons.videogame_asset, size: 28, color: Colors.grey),
      );
    }
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      memCacheWidth: 112,
      memCacheHeight: 112,
      fadeInDuration: const Duration(milliseconds: 150),
      fadeOutDuration: Duration.zero,
      placeholder: (context, url) => Container(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: const Icon(Icons.videogame_asset, size: 28, color: Colors.grey),
      ),
      errorWidget: (context, url, error) => const Icon(
        Icons.videogame_asset,
        size: 28,
      ),
    );
  }
}

class _ScoreBadge extends StatelessWidget {
  final ScoredEntry scored;

  const _ScoreBadge({required this.scored});

  @override
  Widget build(BuildContext context) {
    final color = switch (scored.scoreTier) {
      ScoreTier.high => Colors.green.shade600,
      ScoreTier.mid => Colors.amber.shade800,
      ScoreTier.low => Colors.grey.shade600,
    };
    return Container(
      width: 42,
      padding: const EdgeInsets.symmetric(vertical: 5),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            scored.scoreLabel,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.bold,
              height: 1.1,
            ),
          ),
          const Text(
            'MC',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 9,
              fontWeight: FontWeight.bold,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}


/// Title key used to group catalog variants of the same game in the Best
/// tab: strips bracket tags, flips No-Intro "X, The - Y" into "The X - Y",
/// drops a leading article and compares letters/digits only.
String scoredTitleKey(String title) {
  var s = title.replaceAll(RegExp(r'[\[(\{][^\]\)\}]*[\]\)\}]'), ' ');
  final m = RegExp(r'^(.*?),\s*(The|A|An)\b(.*)$', caseSensitive: false)
      .firstMatch(s);
  if (m != null) s = '${m.group(2)} ${m.group(1)}${m.group(3)}';
  s = s.toLowerCase().replaceAll('&', ' and ');
  s = s.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  s = s.replaceAll(RegExp(r'^(the|a|an) '), '');
  return s.replaceAll(RegExp(r'\s+'), ' ');
}
