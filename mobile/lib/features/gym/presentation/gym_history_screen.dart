import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/gym/application/gym_overview_controller.dart';
import 'package:luqa/features/gym/data/gym_providers.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';
import 'package:luqa/features/gym/presentation/widgets/gym_session_row.dart';

class GymHistoryScreen extends ConsumerStatefulWidget {
  const GymHistoryScreen({super.key});

  @override
  ConsumerState<GymHistoryScreen> createState() => _GymHistoryScreenState();
}

class _GymHistoryScreenState extends ConsumerState<GymHistoryScreen> {
  List<GymSession> _sessions = const [];
  String? _nextCursor;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  /// Bumped by every read of the list from the top, so a page asked for before
  /// one is not added to what came after it.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_loadFirst);
  }

  Future<void> _loadFirst() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ref.read(gymRepositoryProvider).loadSessions();
      if (!mounted || generation != _generation) return;
      setState(() {
        _sessions = page.sessions;
        _nextCursor = page.nextCursor;
        _loading = false;
        _loadingMore = false;
      });
    } on Object {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = 'Could not load workout history.';
      });
    }
  }

  /// Reads the same stretch again without taking it off the screen.
  ///
  /// This screen stays underneath the workouts opened from it, so one that was
  /// edited or deleted there would still be listed as it was.
  Future<void> _reload() async {
    if (_loading || _error != null) return;
    final generation = ++_generation;
    try {
      final page = await ref
          .read(gymRepositoryProvider)
          .loadSessions(limit: _sessions.length < 20 ? 20 : _sessions.length);
      if (!mounted || generation != _generation) return;
      setState(() {
        _sessions = page.sessions;
        _nextCursor = page.nextCursor;
        _loadingMore = false;
      });
    } on Object {
      // What is on screen is still the last thing that was read.
      if (mounted && generation == _generation) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<void> _loadMore() async {
    final cursor = _nextCursor;
    if (cursor == null || _loadingMore) return;
    final generation = _generation;
    setState(() => _loadingMore = true);
    try {
      final page = await ref
          .read(gymRepositoryProvider)
          .loadSessions(cursor: cursor);
      if (!mounted || generation != _generation) return;
      setState(() {
        _sessions = [..._sessions, ...page.sessions];
        _nextCursor = page.nextCursor;
        _loadingMore = false;
      });
    } on Object {
      if (mounted && generation == _generation) {
        setState(() => _loadingMore = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final overview = ref.watch(gymOverviewControllerProvider).overview;
    final now = ref.read(gymClockProvider)();
    ref.listen(
      gymOverviewControllerProvider.select((state) => state.overview),
      (_, _) => _reload(),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Workout history')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: FilledButton(
                onPressed: _loadFirst,
                child: const Text('Try again'),
              ),
            )
          : RefreshIndicator(
              onRefresh: _loadFirst,
              child: _sessions.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(LuqaSpacing.xl),
                      children: const [Text('No workouts yet.')],
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(
                        LuqaSpacing.lg,
                        LuqaSpacing.sm,
                        LuqaSpacing.lg,
                        LuqaSpacing.section,
                      ),
                      itemCount: _sessions.length + 1,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, index) {
                        if (index == _sessions.length) {
                          if (_nextCursor == null) {
                            return const SizedBox(height: LuqaSpacing.xl);
                          }
                          return SizedBox(
                            height: 64,
                            child: Center(
                              child: TextButton(
                                onPressed: _loadingMore ? null : _loadMore,
                                child: Text(
                                  _loadingMore ? 'Loading…' : 'Load more',
                                ),
                              ),
                            ),
                          );
                        }
                        final session = _sessions[index];
                        return GymSessionRow(
                          session: session,
                          location: overview?.locationById(session.locationId),
                          now: now,
                          onTap: () =>
                              context.push('/gym/workouts/${session.id}'),
                        );
                      },
                    ),
            ),
    );
  }
}
