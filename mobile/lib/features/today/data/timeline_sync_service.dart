import 'package:luqa/core/network/luqa_api_client.dart';
import 'package:luqa/features/today/data/remote_today_repository.dart';
import 'package:luqa/features/today/data/timeline_local_store.dart';
import 'package:luqa_api/api.dart' as api;

/// Brings this device's copy of the timeline up to date.
class TimelineSyncService {
  TimelineSyncService({required this.client, required this.store});

  static const collections = ['categories', 'timeEntries', 'sleepEntries'];

  static const maxPages = 80;

  final LuqaApi client;
  final TimelineLocalStore store;

  Future<void>? _pulling;
  Future<void>? _queued;

  /// One catch-up at a time. Two side by side would apply their pages in
  /// whatever order the network answered, and the older one could land last.
  ///
  /// A caller that arrives during one is not answered by it: that page may have
  /// been put together before whatever the caller is asking about. Everybody
  /// waiting shares the next.
  Future<void> pull() {
    final running = _pulling;
    if (running == null) return _start();
    return _queued ??= running.then((_) {}, onError: (_) {}).then((_) {
      _queued = null;
      return _start();
    });
  }

  Future<void> _start() {
    final pulling = _pull();
    _pulling = pulling;
    return pulling.whenComplete(() {
      if (identical(_pulling, pulling)) _pulling = null;
    });
  }

  Future<void> _pull() async {
    try {
      await _pages();
    } finally {
      store.endPage();
    }
  }

  Future<void> _pages() async {
    for (var page = 0; page < maxPages; page++) {
      final cursors = <String, String>{};
      for (final name in collections) {
        final saved = await store.cursor(name);
        if (saved != null) cursors[name] = saved;
      }

      store.beginPage();
      final response = await client.syncChanges(
        collections: collections.join(','),
        cursors: cursors,
      );
      if (!await _apply(response.collections, cursors)) return;
    }
  }

  /// Categories land before the blocks filed under them.
  Future<bool> _apply(
    api.SyncCollections page,
    Map<String, String> asked,
  ) async {
    var more = false;

    final categories = page.categories.orElse(null);
    if (categories != null) {
      await store.applyCategories(
        categories.rows.map(categoryFromApi).toList(growable: false),
        categories.deleted.toList(growable: false),
        // An archived category keeps resolving on the blocks that already use
        // it, but stops being offered for new ones.
        archived: {
          for (final row in categories.rows)
            if (row.archived) row.id,
        },
      );
      more |= await _advance(
        'categories',
        asked['categories'],
        categories.cursor.orElse(null),
        categories.hasMore,
      );
    }

    final entries = page.timeEntries.orElse(null);
    if (entries != null) {
      await store.applyEntries(
        entries.rows.map(entryFromApi).toList(growable: false),
        entries.deleted.toList(growable: false),
      );
      more |= await _advance(
        'timeEntries',
        asked['timeEntries'],
        entries.cursor.orElse(null),
        entries.hasMore,
      );
    }

    final sleep = page.sleepEntries.orElse(null);
    if (sleep != null) {
      await store.applySleep(
        sleep.rows.map(sleepFromApi).toList(growable: false),
        sleep.deleted.toList(growable: false),
      );
      more |= await _advance(
        'sleepEntries',
        asked['sleepEntries'],
        sleep.cursor.orElse(null),
        sleep.hasMore,
      );
    }

    return more;
  }

  Future<bool> _advance(
    String name,
    String? asked,
    String? cursor,
    bool hasMore,
  ) async {
    // Rewound while this page was on its way. Moving on from it would skip
    // exactly what the rewind was for.
    if (await store.cursor(name) != asked) return true;
    if (cursor != null) await store.setCursor(name, cursor);
    return hasMore;
  }
}
