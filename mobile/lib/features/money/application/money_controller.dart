import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/core/network/network_failure.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/money/application/money_sync_engine.dart';
import 'package:luqa/features/money/data/money_providers.dart';
import 'package:luqa/features/money/data/money_repository.dart';
import 'package:luqa/features/money/domain/money_models.dart';

/// "Now" as the money tab sees it, so tests can pin the day a bill defaults to.
///
/// Read again whenever the app comes back to the foreground, and by each sheet
/// that dates something as it opens. The process can outlive the day by a week,
/// and a clock read once would file every bill of that week under its Monday.
final moneyNowProvider = Provider<DateTime>((ref) {
  final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(lifecycle.dispose);
  return DateTime.now();
});

final moneyControllerProvider = NotifierProvider<MoneyController, MoneyState>(
  MoneyController.new,
);

class MoneyState {
  const MoneyState({
    this.overview,
    this.expenses = const [],
    this.nextCursor,
    this.isLoading = true,
    this.isRefreshing = false,
    this.isLoadingMore = false,
    this.pendingWrites = 0,
    this.discarded = const [],
    this.error,
    this.feedError,
  });

  final MoneyOverview? overview;

  /// The bill feed, newest first, as far as it has been loaded.
  final List<Expense> expenses;

  /// Null once the whole history is on screen.
  final String? nextCursor;

  final bool isLoading;
  final bool isRefreshing;
  final bool isLoadingMore;

  /// Bills, people and paybacks recorded here that the server has not
  /// acknowledged yet. Nothing waits on them; the count exists so the screen
  /// can say so quietly.
  final int pendingWrites;

  /// Changes the server refused outright, which this device has given up on.
  /// The user has to be told; there is nothing to retry.
  final List<DiscardedWrite> discarded;

  /// Set only when there is nothing to show at all.
  final String? error;

  /// The feed failed but the balances did not — worth a retry line under the
  /// list rather than an error page over the whole tab.
  final String? feedError;

  bool get hasMore => nextCursor != null;

  MoneyState copyWith({
    MoneyOverview? overview,
    List<Expense>? expenses,
    String? nextCursor,
    bool clearCursor = false,
    bool? isLoading,
    bool? isRefreshing,
    bool? isLoadingMore,
    int? pendingWrites,
    List<DiscardedWrite>? discarded,
    String? error,
    bool clearError = false,
    String? feedError,
    bool clearFeedError = false,
  }) => MoneyState(
    overview: overview ?? this.overview,
    expenses: expenses ?? this.expenses,
    nextCursor: clearCursor ? null : nextCursor ?? this.nextCursor,
    isLoading: isLoading ?? this.isLoading,
    isRefreshing: isRefreshing ?? this.isRefreshing,
    isLoadingMore: isLoadingMore ?? this.isLoadingMore,
    pendingWrites: pendingWrites ?? this.pendingWrites,
    discarded: discarded ?? this.discarded,
    error: clearError ? null : error ?? this.error,
    feedError: clearFeedError ? null : feedError ?? this.feedError,
  );
}

class MoneyController extends Notifier<MoneyState> {
  late MoneyRepository _repository;
  int _generation = 0;

  @override
  MoneyState build() {
    _repository = ref.watch(moneyRepositoryProvider);

    // Local work is already on screen; this is about what came back. Once a
    // round of the queue reaches the server, its rows are canonical there, so
    // pull them down and drop the local overlay.
    ref.listen(moneySyncEngineProvider, (previous, next) {
      if (!ref.mounted) return;
      if (next.pending != state.pendingWrites ||
          next.discarded != state.discarded) {
        state = state.copyWith(
          pendingWrites: next.pending,
          discarded: next.discarded,
        );
      }
      if (previous == null) return;
      if (next.rounds > previous.rounds) {
        unawaited(load(refresh: true));
      } else if (previous.isSyncing && !next.isSyncing) {
        // An attempt that got nowhere still follows a write, and it need not
        // have been one of ours: the People tab shares the queue and the
        // tables. Somebody added there offline has to be here to split with.
        unawaited(_resync());
      }
    });

    Future<void>.microtask(() => load(allowCache: true));
    // The queue is up long before anybody opens this tab, and what it has
    // already found out — a write that was lost, above all — is not something
    // it will say again.
    final sync = ref.read(moneySyncEngineProvider);
    return MoneyState(pendingWrites: sync.pending, discarded: sync.discarded);
  }

  Future<void> load({bool refresh = false, bool allowCache = false}) async {
    final generation = ++_generation;
    state = state.copyWith(
      isLoading: state.overview == null,
      isRefreshing: refresh && state.overview != null,
      clearError: true,
    );

    // The device's own rows. Not a placeholder for the real answer — this is
    // the answer, including anything entered here that has not synced yet.
    try {
      await _readLocal(generation);
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(isLoading: false, clearError: true);
    } on Object catch (error) {
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        error: describeNetworkFailure(error, whileDoing: 'loading your money'),
      );
      return;
    }

    // Catching up with the server happens behind the screen, because the
    // screen is already right. Failing to reach it is not an error the user
    // needs to see — it only means nothing new arrived.
    final local = ref.read(localFirstMoneyRepositoryProvider);
    if (local == null) {
      if (ref.mounted && generation == _generation) {
        state = state.copyWith(isRefreshing: false);
      }
      return;
    }
    try {
      await local.pull();
      if (!ref.mounted || generation != _generation) return;
      await _readLocal(generation);
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        isRefreshing: false,
        clearError: true,
        clearFeedError: true,
      );
    } on Object catch (error) {
      final unsynced = await local.isUnsynced;
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        isRefreshing: false,
        // Unless nothing ever has. An empty ledger reads as "all settled up",
        // which is not what a phone that has yet to hear from the server knows.
        error: unsynced
            ? describeNetworkFailure(error, whileDoing: 'loading your money')
            : null,
      );
    }
  }

  static const _pageSize = 20;

  /// Reads the balances and the feed from this device — as much of the feed as
  /// is already on screen, so that a write landing in the background does not
  /// fold it back up under somebody who has scrolled into last year.
  Future<void> _readLocal(int generation) async {
    final overview = await _repository.loadOverview();
    if (!ref.mounted || generation != _generation) return;
    state = state.copyWith(overview: overview);

    final page = await _repository.loadExpenses(
      limit: max(_pageSize, state.expenses.length),
    );
    if (!ref.mounted || generation != _generation) return;
    state = state.copyWith(
      expenses: page.expenses,
      nextCursor: page.nextCursor,
      clearCursor: page.nextCursor == null,
    );
  }

  /// The user has read the notice about a change that could not be saved.
  Future<void> acknowledgeDiscarded() =>
      ref.read(moneySyncEngineProvider.notifier).acknowledgeDiscarded();

  /// One gesture, one meaning: catch up with the server. Sending first means
  /// the reload that follows cannot overwrite local work with an older copy.
  Future<void> refresh() async {
    await ref.read(moneySyncEngineProvider.notifier).sync();
    if (!ref.mounted) return;
    await load(refresh: true);
  }

  Future<void> loadMore() async {
    final cursor = state.nextCursor;
    if (cursor == null || state.isLoadingMore) return;
    state = state.copyWith(isLoadingMore: true, clearFeedError: true);
    try {
      final page = await _repository.loadExpenses(cursor: cursor);
      if (!ref.mounted) return;
      if (state.nextCursor != cursor) {
        // The feed was re-read underneath this request and now ends somewhere
        // else. Adding this page to it could leave out a bill in between.
        state = state.copyWith(isLoadingMore: false);
        return;
      }
      // Ids rather than a blind append: a refresh may have landed underneath
      // this request and already carry some of what came back.
      final seen = {for (final expense in state.expenses) expense.id};
      state = state.copyWith(
        expenses: [
          ...state.expenses,
          for (final expense in page.expenses)
            if (!seen.contains(expense.id)) expense,
        ],
        nextCursor: page.nextCursor,
        clearCursor: page.nextCursor == null,
        isLoadingMore: false,
      );
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isLoadingMore: false,
        feedError: describeNetworkFailure(error, whileDoing: 'loading bills'),
      );
    }
  }

  /// Records a bill and puts it on screen immediately. Returns false only when
  /// the phone itself could not record it.
  Future<bool> saveExpense({String? id, required ExpenseWrite write}) =>
      _write('saving the expense', () async {
        id == null
            ? await _repository.createExpense(write: write)
            : await _repository.updateExpense(id, write);
      });

  Future<bool> deleteExpense(String id) =>
      _write('deleting the expense', () => _repository.deleteExpense(id));

  Future<bool> settleUp(SettlementWrite write) =>
      _write('recording the payback', () async {
        await _repository.createSettlement(write: write);
      });

  Future<bool> deleteSettlement(String id) =>
      _write('deleting the payback', () => _repository.deleteSettlement(id));

  Future<Person?> addPerson(PersonWrite write) async {
    Person? person;
    final ok = await _write('adding the person', () async {
      person = await _repository.createPerson(write: write);
    });
    return ok ? person : null;
  }

  Future<bool> updatePerson({
    required String id,
    String? name,
    int? colorValue,
    String? emoji,
    bool clearEmoji = false,
    int? defaultPercent,
    bool clearDefaultPercent = false,
    bool? archived,
  }) => _write('saving the person', () async {
    await _repository.updatePerson(
      id: id,
      name: name,
      colorValue: colorValue,
      emoji: emoji,
      clearEmoji: clearEmoji,
      defaultPercent: defaultPercent,
      clearDefaultPercent: clearDefaultPercent,
      archived: archived,
    );
  });

  Future<bool> deletePerson(String id) =>
      _write('removing the person', () => _repository.deletePerson(id));

  Future<PersonGroup?> addGroup(GroupWrite write) async {
    PersonGroup? group;
    final ok = await _write('adding the group', () async {
      group = await _repository.createGroup(write: write);
    });
    return ok ? group : null;
  }

  Future<bool> updateGroup({
    required String id,
    String? name,
    int? colorValue,
    String? emoji,
    bool clearEmoji = false,
    List<String>? memberIds,
    bool? archived,
  }) => _write('saving the group', () async {
    await _repository.updateGroup(
      id: id,
      name: name,
      colorValue: colorValue,
      emoji: emoji,
      clearEmoji: clearEmoji,
      memberIds: memberIds,
      archived: archived,
    );
  });

  Future<bool> deleteGroup(String id) =>
      _write('removing the group', () => _repository.deleteGroup(id));

  /// Every write follows the same shape: do it locally, re-read what the
  /// device now believes, and name the failure if the phone itself refused.
  Future<bool> _write(String doing, Future<void> Function() action) async {
    try {
      await action();
    } on Object catch (error) {
      if (ref.mounted) {
        state = state.copyWith(
          error: describeNetworkFailure(error, whileDoing: doing),
        );
      }
      return false;
    }
    // Recorded, whatever happens to the read that follows. Reporting a failure
    // from here on would leave the sheet open, asking for it a second time.
    if (ref.mounted) {
      state = state.copyWith(clearError: true);
      await _resync();
    }
    return true;
  }

  /// Re-reads the device so the balances and the feed on screen include the
  /// write that just landed. No network is involved: the write is already in
  /// the tables they are read from, and in its place among the other bills.
  Future<void> _resync() async {
    try {
      await _readLocal(_generation);
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        error: describeNetworkFailure(error, whileDoing: 'loading your money'),
      );
    }
  }
}
