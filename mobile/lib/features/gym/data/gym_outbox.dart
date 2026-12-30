import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/gym/data/gym_json.dart';
import 'package:luqa/features/gym/data/gym_repository.dart';
import 'package:luqa/features/gym/domain/gym_math.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';

/// The writes the gym log can make while offline.
///
/// Sessions are saved wholesale rather than by field, which makes this queue
/// much simpler than the timeline's: the newest save of a workout supersedes
/// every earlier one, so a set of thirty reps entered one keystroke at a time
/// still leaves exactly one request to send.
sealed class GymMutation implements PendingMutation {
  const GymMutation({required this.queuedAt});

  @override
  final DateTime queuedAt;

  /// Named the way the user would name it, because this is only ever read
  /// when they are being told the change did not survive.
  @override
  String describe() => switch (this) {
    CreateSession(:final session) => "${session.dateKey}'s workout",
    SaveSession(:final write) =>
      write.exercises.isEmpty
          ? "your ${write.dateKey} workout"
          : 'your ${write.dateKey} workout '
                '(${write.exercises.length} '
                '${write.exercises.length == 1 ? 'exercise' : 'exercises'})',
    EndSession(:final dateKey, :final endedAt) =>
      endedAt == null
          ? "reopening your $dateKey workout"
          : "finishing your $dateKey workout",
    DeleteSession(:final dateKey) => "deleting your $dateKey workout",
    CreateLocation(:final location) => 'the gym ${location.name}',
    UpdateLocation(:final name) => 'your edit to ${name ?? 'a gym'}',
    UpdateExercise(:final name) => 'your edit to ${name ?? 'an exercise'}',
    DeleteExercise(:final name) => 'removing $name from your exercises',
  };

  static GymMutation? fromJson(Map<String, Object?> json) {
    final queuedAt = DateTime.tryParse(json['queuedAt'] as String? ?? '');
    if (queuedAt == null) return null;
    return switch (json['op']) {
      'createSession' => CreateSession(
        session: gymSessionFromJson(json['session']! as Map<String, Object?>),
        queuedAt: queuedAt,
      ),
      'saveSession' => SaveSession(
        sessionId: json['sessionId']! as String,
        write: gymWriteFromJson(json['write']! as Map<String, Object?>),
        queuedAt: queuedAt,
      ),
      'endSession' => EndSession(
        sessionId: json['sessionId']! as String,
        endedAt: switch (json['endedAt']) {
          final String at => DateTime.parse(at).toLocal(),
          _ => null,
        },
        dateKey: json['dateKey']! as String,
        queuedAt: queuedAt,
      ),
      'deleteSession' => DeleteSession(
        sessionId: json['sessionId']! as String,
        dateKey: json['dateKey']! as String,
        queuedAt: queuedAt,
      ),
      'updateExercise' => UpdateExercise(
        exerciseId: json['exerciseId']! as String,
        name: json['name'] as String?,
        notes: json['notes'] as String?,
        archived: json['archived'] as bool?,
        queuedAt: queuedAt,
      ),
      'deleteExercise' => DeleteExercise(
        exerciseId: json['exerciseId']! as String,
        name: json['name']! as String,
        queuedAt: queuedAt,
      ),
      'createLocation' => CreateLocation(
        location: gymLocationFromJson(
          json['location']! as Map<String, Object?>,
        ),
        queuedAt: queuedAt,
      ),
      'updateLocation' => UpdateLocation(
        locationId: json['locationId']! as String,
        name: json['name'] as String?,
        code: json['code'] as String?,
        colorValue: json['colorValue'] as int?,
        archived: json['archived'] as bool?,
        queuedAt: queuedAt,
      ),
      // An op written by a newer build is not something this one can replay.
      _ => null,
    };
  }
}

final class CreateSession extends GymMutation {
  const CreateSession({required this.session, required super.queuedAt});

  final GymSession session;

  @override
  String get subjectId => session.id;

  @override
  Map<String, Object?> toJson() => {
    'op': 'createSession',
    'queuedAt': queuedAt.toUtc().toIso8601String(),
    'session': gymSessionToJson(session),
  };
}

final class SaveSession extends GymMutation {
  const SaveSession({
    required this.sessionId,
    required this.write,
    required super.queuedAt,
  });

  final String sessionId;
  final GymSessionWrite write;

  @override
  String get subjectId => sessionId;

  @override
  Map<String, Object?> toJson() => {
    'op': 'saveSession',
    'queuedAt': queuedAt.toUtc().toIso8601String(),
    'sessionId': sessionId,
    'write': gymWriteToJson(write),
  };
}

/// Finishing a workout, or reopening one when [endedAt] is null.
///
/// Deliberately not folded into [SaveSession]: a save replaces the workout's
/// contents and says nothing about whether it is over, so the two have to be
/// able to travel independently and in the order they were made.
final class EndSession extends GymMutation {
  const EndSession({
    required this.sessionId,
    required this.endedAt,
    required this.dateKey,
    required super.queuedAt,
  });

  final String sessionId;
  final DateTime? endedAt;

  /// Carried for the same reason [DeleteSession] carries it: so a discarded
  /// write can be described to the user.
  final String dateKey;

  @override
  String get subjectId => sessionId;

  @override
  Map<String, Object?> toJson() => {
    'op': 'endSession',
    'queuedAt': queuedAt.toUtc().toIso8601String(),
    'sessionId': sessionId,
    'endedAt': endedAt?.toUtc().toIso8601String(),
    'dateKey': dateKey,
  };
}

/// [dateKey] is carried only so the user can be told which workout was lost
/// if this is ever discarded; the server needs nothing but the id.
final class DeleteSession extends GymMutation {
  const DeleteSession({
    required this.sessionId,
    required this.dateKey,
    required super.queuedAt,
  });

  final String sessionId;
  final String dateKey;

  @override
  String get subjectId => sessionId;

  @override
  Map<String, Object?> toJson() => {
    'op': 'deleteSession',
    'queuedAt': queuedAt.toUtc().toIso8601String(),
    'sessionId': sessionId,
    'dateKey': dateKey,
  };
}

final class UpdateExercise extends GymMutation {
  const UpdateExercise({
    required this.exerciseId,
    required this.name,
    required this.notes,
    required this.archived,
    required super.queuedAt,
  });

  final String exerciseId;
  final String? name;
  final String? notes;
  final bool? archived;

  @override
  String get subjectId => exerciseId;

  UpdateExercise mergedOver(UpdateExercise earlier) => UpdateExercise(
    exerciseId: exerciseId,
    name: name ?? earlier.name,
    notes: notes ?? earlier.notes,
    archived: archived ?? earlier.archived,
    queuedAt: earlier.queuedAt,
  );

  GymExercise applyTo(GymExercise exercise) => GymExercise(
    id: exercise.id,
    name: name ?? exercise.name,
    notes: notes ?? exercise.notes,
    archived: archived ?? exercise.archived,
    sessionCount: exercise.sessionCount,
    lastPerformed: exercise.lastPerformed,
    locationIds: exercise.locationIds,
  );

  @override
  Map<String, Object?> toJson() => {
    'op': 'updateExercise',
    'queuedAt': queuedAt.toUtc().toIso8601String(),
    'exerciseId': exerciseId,
    'name': name,
    'notes': notes,
    'archived': archived,
  };
}

/// [name] is only for the discard notice: the row is already gone from this
/// device by the time this is sent, so there is nothing left to read it from.
final class DeleteExercise extends GymMutation {
  const DeleteExercise({
    required this.exerciseId,
    required this.name,
    required super.queuedAt,
  });

  final String exerciseId;
  final String name;

  @override
  String get subjectId => exerciseId;

  @override
  Map<String, Object?> toJson() => {
    'op': 'deleteExercise',
    'queuedAt': queuedAt.toUtc().toIso8601String(),
    'exerciseId': exerciseId,
    'name': name,
  };
}

final class CreateLocation extends GymMutation {
  const CreateLocation({required this.location, required super.queuedAt});

  final GymLocation location;

  @override
  String get subjectId => location.id;

  @override
  Map<String, Object?> toJson() => {
    'op': 'createLocation',
    'queuedAt': queuedAt.toUtc().toIso8601String(),
    'location': gymLocationToJson(location),
  };
}

final class UpdateLocation extends GymMutation {
  const UpdateLocation({
    required this.locationId,
    required this.name,
    required this.code,
    required this.colorValue,
    required this.archived,
    required super.queuedAt,
  });

  final String locationId;
  final String? name;
  final String? code;
  final int? colorValue;
  final bool? archived;

  @override
  String get subjectId => locationId;

  UpdateLocation mergedOver(UpdateLocation earlier) => UpdateLocation(
    locationId: locationId,
    name: name ?? earlier.name,
    code: code ?? earlier.code,
    colorValue: colorValue ?? earlier.colorValue,
    archived: archived ?? earlier.archived,
    queuedAt: earlier.queuedAt,
  );

  GymLocation applyTo(GymLocation location) => GymLocation(
    id: location.id,
    code: code ?? location.code,
    name: name ?? location.name,
    colorValue: colorValue ?? location.colorValue,
    order: location.order,
    archived: archived ?? location.archived,
  );

  @override
  Map<String, Object?> toJson() => {
    'op': 'updateLocation',
    'queuedAt': queuedAt.toUtc().toIso8601String(),
    'locationId': locationId,
    'name': name,
    'code': code,
    'colorValue': colorValue,
    'archived': archived,
  };
}

/// Appends [next], folding it into what is already queued for the same row.
List<GymMutation> foldGym(List<GymMutation> queue, GymMutation next) {
  switch (next) {
    case SaveSession(:final sessionId, :final write):
      // A workout queued for deletion is not worth filling in first. The
      // editor can still flush one last autosave as the screen closes behind
      // a delete, and sending it would resurrect what was just thrown away.
      if (queue.any(
        (pending) => pending is DeleteSession && pending.sessionId == sessionId,
      )) {
        return queue;
      }
      // Deliberately not folded into a pending create: a create only carries
      // the workout's date and gym, so absorbing a save into it would throw
      // away every set that had been entered. A workout logged offline
      // therefore leaves exactly two requests — make it, then fill it in.
      final folded = <GymMutation>[];
      var absorbed = false;
      for (final pending in queue) {
        // Saves replace the whole workout, so only the newest one matters.
        // This is what keeps a set entered one keystroke at a time from
        // becoming a queue of thirty requests.
        if (pending is SaveSession && pending.sessionId == sessionId) {
          folded.add(
            SaveSession(
              sessionId: sessionId,
              write: write,
              queuedAt: pending.queuedAt,
            ),
          );
          absorbed = true;
        } else {
          folded.add(pending);
        }
      }
      return absorbed ? folded : [...folded, next];

    case EndSession(:final sessionId):
      // Same reasoning as a save: a workout on its way to being deleted is not
      // worth finishing first.
      if (queue.any(
        (pending) => pending is DeleteSession && pending.sessionId == sessionId,
      )) {
        return queue;
      }
      // Finishing and reopening are a single piece of state, so only the last
      // word on it needs sending. It stays where the earlier one sat, which
      // keeps it behind the save it was made after.
      final folded = <GymMutation>[];
      var absorbed = false;
      for (final pending in queue) {
        if (pending is EndSession && pending.sessionId == sessionId) {
          folded.add(
            EndSession(
              sessionId: sessionId,
              endedAt: next.endedAt,
              dateKey: next.dateKey,
              queuedAt: pending.queuedAt,
            ),
          );
          absorbed = true;
        } else {
          folded.add(pending);
        }
      }
      return absorbed ? folded : [...folded, next];

    case DeleteSession(:final sessionId):
      // A workout the server has never heard of does not need deleting there.
      // A create still sitting in the queue proves exactly that, so the pair
      // cancels out and the empty workout never leaves the phone at all.
      final unsent = queue.any(
        (pending) =>
            pending is CreateSession && pending.session.id == sessionId,
      );
      final folded = <GymMutation>[
        for (final pending in queue)
          if (!(pending is CreateSession && pending.session.id == sessionId) &&
              !(pending is SaveSession && pending.sessionId == sessionId) &&
              !(pending is EndSession && pending.sessionId == sessionId))
            pending,
      ];
      return unsent ? folded : [...folded, next];

    case DeleteExercise(:final exerciseId):
      // Renaming something and then removing it leaves only the removal.
      return [
        for (final pending in queue)
          if (!(pending is UpdateExercise && pending.exerciseId == exerciseId))
            pending,
        next,
      ];

    case UpdateExercise(:final exerciseId):
      // An exercise already queued for removal is not coming back; an edit
      // arriving after it would only fail against a row the server has gone.
      if (queue.any(
        (pending) =>
            pending is DeleteExercise && pending.exerciseId == exerciseId,
      )) {
        return queue;
      }
      final folded = <GymMutation>[];
      var absorbed = false;
      for (final pending in queue) {
        if (pending is UpdateExercise && pending.exerciseId == exerciseId) {
          folded.add(next.mergedOver(pending));
          absorbed = true;
        } else {
          folded.add(pending);
        }
      }
      return absorbed ? folded : [...folded, next];

    case UpdateLocation(:final locationId):
      final folded = <GymMutation>[];
      var absorbed = false;
      for (final pending in queue) {
        switch (pending) {
          case CreateLocation(:final location) when location.id == locationId:
            folded.add(
              CreateLocation(
                location: next.applyTo(location),
                queuedAt: pending.queuedAt,
              ),
            );
            absorbed = true;
          case UpdateLocation(locationId: final id) when id == locationId:
            folded.add(next.mergedOver(pending));
            absorbed = true;
          case _:
            folded.add(pending);
        }
      }
      return absorbed ? folded : [...folded, next];

    case CreateSession() || CreateLocation():
      return [...queue, next];
  }
}

/// The session as it would look once [write] has been applied — which is what
/// the user is already looking at.
///
/// Exercise ids are the interesting part: an exercise typed by name has none
/// until the server resolves it, so the local copy keeps a placeholder id and
/// adopts the real one after the save lands.
///
/// Rows nothing was entered in are left out, as the server leaves them out, so
/// the workout reads the same on both sides of a sync.
///
/// [at] is when the save happened, which is what makes the workout count as
/// still going. Whether it is finished is not a save's business — only
/// [EndSession] moves that.
GymSession applyWrite(
  GymSession session,
  GymSessionWrite write, {
  required DateTime at,
}) => GymSession(
  id: session.id,
  dateKey: write.dateKey,
  locationId: write.locationId,
  notes: write.notes,
  createdAt: session.createdAt,
  updatedAt: at,
  endedAt: session.endedAt,
  exercises: [
    for (final (index, exercise) in write.exercises.indexed)
      GymSessionExercise(
        id: '${session.id}#$index',
        exerciseId: exercise.exerciseId ?? '',
        name: exercise.name,
        order: index,
        raw: formatSetLine(_filledSets(exercise)),
        notes: exercise.notes,
        sets: _filledSets(exercise),
      ),
  ],
);

List<GymSet> _filledSets(GymExerciseWrite exercise) => [
  for (final set in exercise.sets)
    if (set.weight != null ||
        set.reps != null ||
        (set.note?.trim().isNotEmpty ?? false))
      GymSet(weight: set.weight, reps: set.reps, note: set.note),
];

/// Lays the queue over a server snapshot, so what the user sees is what they
/// did, whether or not it has been sent yet.

List<GymMutation> remapLocationId(
  List<GymMutation> queue,
  String from,
  String to,
) {
  if (from == to) return queue;
  return [
    for (final pending in queue)
      switch (pending) {
        CreateSession(:final session) when session.locationId == from =>
          CreateSession(
            session: GymSession(
              id: session.id,
              dateKey: session.dateKey,
              locationId: to,
              notes: session.notes,
              exercises: session.exercises,
              createdAt: session.createdAt,
              updatedAt: session.updatedAt,
              endedAt: session.endedAt,
            ),
            queuedAt: pending.queuedAt,
          ),
        SaveSession(:final sessionId, :final write)
            when write.locationId == from =>
          SaveSession(
            sessionId: sessionId,
            write: GymSessionWrite(
              dateKey: write.dateKey,
              locationId: to,
              notes: write.notes,
              exercises: write.exercises,
            ),
            queuedAt: pending.queuedAt,
          ),
        UpdateLocation(:final locationId) when locationId == from =>
          UpdateLocation(
            locationId: to,
            name: pending.name,
            code: pending.code,
            colorValue: pending.colorValue,
            archived: pending.archived,
            queuedAt: pending.queuedAt,
          ),
        _ => pending,
      },
  ];
}

/// The gym log's durable queue.
class SqliteGymOutbox extends SqliteOutbox<GymMutation> {
  SqliteGymOutbox({required super.namespace, super.store})
    : super(key: 'gym', decode: GymMutation.fromJson);
}
