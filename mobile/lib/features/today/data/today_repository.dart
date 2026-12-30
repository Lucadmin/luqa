import 'package:luqa/features/today/domain/category.dart';
import 'package:luqa/features/today/domain/sleep_entry.dart';
import 'package:luqa/features/today/domain/time_entry.dart';

/// Everything the timeline needs for one contiguous stretch of days. The
/// window is deliberately wider than the screen so ordinary scrolling never
/// waits on the network.
class TimelineWindow {
  const TimelineWindow({
    required this.from,
    required this.to,
    required this.entries,
    required this.sleep,
  });

  /// Local midnight, inclusive.
  final DateTime from;

  /// Local midnight, exclusive.
  final DateTime to;

  final List<TimeEntry> entries;
  final List<SleepEntry> sleep;

  bool covers(DateTime day) => !day.isBefore(from) && day.isBefore(to);
}

/// A partial edit. Every field is left untouched unless it is supplied;
/// `clearCategory` is how a category is removed, since null already means
/// "unchanged".
class EntryPatch {
  const EntryPatch({
    this.description,
    this.categoryId,
    this.clearCategory = false,
    this.start,
    this.end,
    this.personIds,
  });

  /// What turns [original] into the block described by the rest.
  ///
  /// A form holds every field, but only the ones it changed are its to write.
  /// Sending the others back as they were when it opened would undo whatever
  /// another device did to them since — people tagged in the browser, most of
  /// all, because nobody would see them go.
  factory EntryPatch.changing(
    TimeEntry original, {
    required String description,
    required String? categoryId,
    required DateTime start,
    required DateTime end,
    required List<String> personIds,
  }) {
    final before = original.personIds.toSet();
    final retagged =
        before.length != personIds.toSet().length ||
        !before.containsAll(personIds);
    final recategorised = categoryId != original.categoryId;
    final moved = !start.isAtSameMomentAs(original.start);
    final resized =
        original.end == null || !end.isAtSameMomentAs(original.end!);
    // Tags live beside the block on the server, so a patch of nothing else may
    // leave its change date alone and never reach another device. The
    // description goes along to make it a change to the block itself.
    final onlyRetagged = retagged && !recategorised && !moved && !resized;
    return EntryPatch(
      description: description != original.description || onlyRetagged
          ? description
          : null,
      categoryId: recategorised ? categoryId : null,
      clearCategory: recategorised && categoryId == null,
      start: moved ? start : null,
      end: resized ? end : null,
      personIds: retagged ? personIds : null,
    );
  }

  final String? description;
  final String? categoryId;
  final bool clearCategory;
  final DateTime? start;
  final DateTime? end;

  /// Who was there, complete. Null leaves the tags alone; an empty list clears
  /// them — the picker always hands back the whole set, so there is nothing to
  /// merge and no separate "remove" to get wrong.
  final List<String>? personIds;

  bool get isEmpty =>
      description == null &&
      categoryId == null &&
      !clearCategory &&
      start == null &&
      end == null &&
      personIds == null;
}

abstract interface class TodayRepository {
  /// Locally cached copies, so a cold start paints before the network answers.
  Future<List<Category>?> loadCachedCategories();

  Future<TimelineWindow?> loadCachedWindow(DateTime from, DateTime to);

  Future<List<Category>> loadCategories();

  Future<TimelineWindow> loadWindow(DateTime from, DateTime to);

  /// A null `end` starts a running timer and stops whichever one was running.
  Future<TimeEntry> addEntry(NewTimeEntry draft);

  /// Takes the whole entry rather than its id so a local-first implementation
  /// can answer with the patched row without going looking for it.
  Future<TimeEntry> updateEntry(TimeEntry entry, EntryPatch patch);

  Future<void> deleteEntry(String id);

  Future<Category> addCategory(String name);
}
