import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/core/sync/sync_engine.dart';
import 'package:luqa/features/gym/application/gym_sync_engine.dart';
import 'package:luqa/features/habits/application/habits_sync_engine.dart';
import 'package:luqa/features/money/application/money_sync_engine.dart';
import 'package:luqa/features/today/application/sync_engine.dart';

/// Every queue at once, for the one place that asks about the whole phone.
final syncOverviewProvider = Provider<SyncState>((ref) {
  final queues = [
    ref.watch(syncEngineProvider),
    ref.watch(gymSyncEngineProvider),
    ref.watch(moneySyncEngineProvider),
    ref.watch(habitsSyncEngineProvider),
  ];
  return SyncState(
    pending: queues.fold(0, (sum, queue) => sum + queue.pending),
    isSyncing: queues.any((queue) => queue.isSyncing),
    error: queues.map((queue) => queue.error).nonNulls.firstOrNull,
    discarded: [for (final queue in queues) ...queue.discarded],
  );
});

/// Gives every queue a turn.
Future<void> syncEverything(WidgetRef ref) => Future.wait([
  ref.read(syncEngineProvider.notifier).sync(),
  ref.read(gymSyncEngineProvider.notifier).sync(),
  ref.read(moneySyncEngineProvider.notifier).sync(),
  ref.read(habitsSyncEngineProvider.notifier).sync(),
]);
