import 'dart:async';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// The one place anything device-local is kept.
///
/// Everything the phone remembers between launches — the read caches, the
/// queues of unsent writes, the record of writes that were abandoned — lives
/// in a single SQLite file. That is the point: a queue and the cache it is
/// laid over can then be changed together or not at all, which a pile of
/// separate preference keys can never promise.
///
/// Two shapes cover every caller:
///
/// * a **document** is one addressable blob — the money overview, the cached
///   timeline window, one workout. Written by key, read by key.
/// * a **record** is a row in an ordered list — one queued mutation, one
///   abandoned write. Read back in the order it was written.
///
/// Values are JSON text throughout, so every existing `toJson`/`fromJson`
/// keeps working unchanged; this layer only decides where bytes live, not
/// what they mean.
class LuqaStore {
  LuqaStore({DatabaseFactory? factory, String? path})
    // ignore: prefer_initializing_formals
    : _injectedFactory = factory,
      // ignore: prefer_initializing_formals
      _path = path;

  /// The database every store in the running app shares. Built once, opened
  /// lazily: constructing a store must not require a platform channel, since
  /// providers build them eagerly and signed-out ones never read anything.
  static final LuqaStore shared = LuqaStore();

  static const _version = 12;

  final DatabaseFactory? _injectedFactory;
  final String? _path;

  Future<Database>? _database;

  // Resolved on use, never in the constructor: building a store is not the
  // same as needing the platform channel, and a provider for a signed-out
  // user builds one it will never read from.
  DatabaseFactory get _factory => _injectedFactory ?? databaseFactory;

  Future<Database> get _db => _database ??= _openOrForget();

  /// A failure is handed to whoever asked, but not kept: remembering it would
  /// turn one bad moment into an app that cannot read anything until it is
  /// restarted.
  Future<Database> _openOrForget() async {
    try {
      return await _open();
    } on Object {
      _database = null;
      rethrow;
    }
  }

  Future<Database> _open() async {
    final factory = _factory;
    final path = _path ?? p.join(await factory.getDatabasesPath(), 'luqa.db');
    try {
      return await _openAt(path);
    } on Object {
      // Once more before anything is thrown away: a file that was merely busy
      // opens the second time.
    }
    try {
      return await _openAt(path);
    } on Object {
      // A database that will not open is not something the user can act on,
      // and refusing to start would be worse than starting empty: the app
      // still works against the network, and the caches refill themselves.
      //
      // The records are the exception. They are writes the server has never
      // seen, so nothing can refill those, and they are carried across.
      final unsent = await _salvageRecords(path);
      await factory.deleteDatabase(path);
      final db = await _openAt(path);
      final batch = db.batch();
      for (final row in unsent) {
        batch.insert('records', row);
      }
      await batch.commit(noResult: true);
      return db;
    }
  }

  /// Whatever can still be read of the queues in a database that will not
  /// open. Read without a version, so that no migration runs: a migration
  /// failing is the likeliest reason to be here at all.
  Future<List<Map<String, Object?>>> _salvageRecords(String path) async {
    try {
      final db = await _factory.openDatabase(
        path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      try {
        return await db.query(
          'records',
          columns: ['namespace', 'collection', 'value'],
          orderBy: 'seq ASC',
        );
      } finally {
        await db.close();
      }
    } on Object {
      return const [];
    }
  }

  Future<Database> _openAt(String path) => _factory.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: _version,
      onCreate: (db, version) async {
        final batch = db.batch();
        batch.execute('''
          CREATE TABLE records (
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            namespace TEXT NOT NULL,
            collection TEXT NOT NULL,
            value TEXT NOT NULL
          )
        ''');
        // Every record read is "this user's queue, oldest first".
        batch.execute('''
          CREATE INDEX records_by_queue
            ON records (namespace, collection, seq)
        ''');
        _createCaches(batch);
        await batch.commit();
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        final batch = db.batch();
        if (oldVersion < 2) {
          _createPeopleTables(batch);
          _createMoneyTables(batch);
        }
        if (oldVersion < 3) _createGymTables(batch);
        if (oldVersion < 4) _createTimelineTables(batch);
        if (oldVersion < 5) _promotePersonTable(batch, oldVersion);
        if (oldVersion < 6) _addEntryPeople(batch, oldVersion);
        if (oldVersion < 5) _createRemapTable(batch);
        if (oldVersion < 7) _createHabitTables(batch);
        if (oldVersion < 8) _addRollingInterval(batch, oldVersion);
        if (oldVersion < 9) _addSessionEnd(batch, oldVersion);
        if (oldVersion < 10) _addPlaceCity(batch, oldVersion);
        if (oldVersion < 11) _addPeopleConnections(batch, oldVersion);
        if (oldVersion < 12) _refetchWidenedRows(batch);
        await batch.commit();
      },
      // Going backwards means an older build opened a newer file. The caches
      // are dropped and refill themselves; the records stay, because a write
      // still waiting to be sent exists nowhere else.
      onDowngrade: (db, oldVersion, newVersion) async {
        final tables = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%' "
          "AND name NOT IN ('records', 'android_metadata')",
        );
        final batch = db.batch();
        for (final table in tables) {
          batch.execute('DROP TABLE "${table['name']}"');
        }
        _createCaches(batch);
        await batch.commit();
      },
    ),
  );

  /// Everything the server could send again, which is every table but
  /// `records`.
  static void _createCaches(Batch batch) {
    batch.execute('''
      CREATE TABLE documents (
        namespace TEXT NOT NULL,
        collection TEXT NOT NULL,
        key TEXT NOT NULL,
        value TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (namespace, collection, key)
      )
    ''');
    _createPeopleTables(batch);
    _createMoneyTables(batch);
    _createGymTables(batch);
    _createTimelineTables(batch);
    _createHabitTables(batch);
    _createRemapTable(batch);
  }

  /// The money feature's own rows, rather than a cached copy of the server's
  /// answers about them.
  ///
  /// Holding the raw data is what lets a balance be a sum over what is here —
  /// true before a write has synced and after it, with nothing to replay and
  /// nothing to reverse.
  ///
  /// Two columns carry the sync state every row needs:
  ///
  /// * `pending` — this device has changed the row and the server has not
  ///   confirmed it. A delta must not overwrite it; the local copy is newer.
  /// * `removed` — deleted here, not yet tombstoned there. Filtered out of
  ///   every read, and dropped for real when the delta confirms it.

  /// The person, and the record hanging off them.
  ///
  /// Not `person` any more: the same friend appears on a bill, in the
  /// People tab, and on a map, and one row has to serve all three. Money still
  /// reads the identity columns for its balances; the profile columns and the
  /// four child tables belong to People.
  ///
  /// The children are written whole rather than merged. The server sends a
  /// person as one row with its notes, gifts, places and channels inside it —
  /// one row is one profile — so applying a delta replaces a person's children
  /// outright, and a partial write is not a state that can occur.
  static void _createPeopleTables(Batch batch) {
    batch.execute('''
      CREATE TABLE person (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        name TEXT NOT NULL,
        color INTEGER NOT NULL,
        emoji TEXT,
        default_percent INTEGER,
        ord INTEGER NOT NULL DEFAULT 0,
        archived INTEGER NOT NULL DEFAULT 0,
        nickname TEXT,
        photo_url TEXT,
        birthday_year INTEGER,
        birthday_month INTEGER,
        birthday_day INTEGER,
        cadence_days INTEGER,
        closeness INTEGER,
        connections TEXT NOT NULL DEFAULT '[]',
        last_seen_at INTEGER,
        google_resource_name TEXT,
        pending INTEGER NOT NULL DEFAULT 0,
        removed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    _createPersonChildTables(batch);
  }

  static void _createPersonChildTables(Batch batch) {
    batch.execute('''
      CREATE TABLE person_place (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        person_id TEXT NOT NULL,
        label TEXT NOT NULL,
        city TEXT NOT NULL,
        region TEXT,
        country TEXT,
        address TEXT,
        city_id INTEGER,
        timezone TEXT,
        latitude REAL,
        longitude REAL,
        is_primary INTEGER NOT NULL DEFAULT 0,
        source TEXT NOT NULL DEFAULT 'MANUAL',
        ord INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    batch.execute('''
      CREATE TABLE person_channel (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        person_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        label TEXT,
        value TEXT NOT NULL,
        source TEXT NOT NULL DEFAULT 'MANUAL',
        ord INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    batch.execute('''
      CREATE TABLE person_note (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        person_id TEXT NOT NULL,
        body TEXT NOT NULL,
        pinned INTEGER NOT NULL DEFAULT 0,
        happened_on TEXT,
        created_at INTEGER NOT NULL,
        ord INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    batch.execute('''
      CREATE TABLE person_gift (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        person_id TEXT NOT NULL,
        idea TEXT NOT NULL,
        url TEXT,
        given_at INTEGER,
        ord INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    for (final table in const [
      'person_place',
      'person_channel',
      'person_note',
      'person_gift',
    ]) {
      // Every child read is "this person's rows, in order".
      batch.execute('''
        CREATE INDEX ${table}_by_person
          ON $table (namespace, person_id, ord)
      ''');
    }
  }

  /// Promotes `person` to `person`.
  ///
  /// A rename rather than a new table and a copy: the row already holds the
  /// identity, and every pending write and remap recorded against it has to
  /// survive the upgrade. Dropping and refetching would be simpler and would
  /// silently discard writes a phone had not managed to send yet.
  static void _promotePersonTable(Batch batch, int oldVersion) {
    // A database this new was created by `_createPeopleTables` above, which
    // already made `person` and its children. There is nothing to promote.
    if (oldVersion < 2) return;

    batch.execute('ALTER TABLE money_person RENAME TO person');
    for (final column in const [
      'nickname TEXT',
      'photo_url TEXT',
      'birthday_year INTEGER',
      'birthday_month INTEGER',
      'birthday_day INTEGER',
      'cadence_days INTEGER',
      'last_seen_at INTEGER',
      'google_resource_name TEXT',
    ]) {
      batch.execute('ALTER TABLE person ADD COLUMN $column');
    }
    _createPersonChildTables(batch);
  }

  /// Adds who-was-there to blocks of time already on the device.
  ///
  /// Defaulted rather than backfilled: an entry logged before tagging existed
  /// genuinely has nobody recorded on it, and inventing tags would be worse
  /// than the empty truth.
  static void _addEntryPeople(Batch batch, int oldVersion) {
    // A database this new was created with the column already present.
    if (oldVersion < 4) return;
    batch.execute(
      "ALTER TABLE timeline_entry ADD COLUMN person_ids TEXT NOT NULL DEFAULT '[]'",
    );
  }

  static void _addPeopleConnections(Batch batch, int oldVersion) {
    // New databases already received both columns in `_createPeopleTables`.
    if (oldVersion < 2) return;
    batch.execute('ALTER TABLE person ADD COLUMN closeness INTEGER');
    batch.execute(
      "ALTER TABLE person ADD COLUMN connections TEXT NOT NULL DEFAULT '[]'",
    );
  }

  static void _createMoneyTables(Batch batch) {
    batch.execute('''
      CREATE TABLE money_group (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        name TEXT NOT NULL,
        color INTEGER NOT NULL,
        emoji TEXT,
        ord INTEGER NOT NULL DEFAULT 0,
        archived INTEGER NOT NULL DEFAULT 0,
        pending INTEGER NOT NULL DEFAULT 0,
        removed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    batch.execute('''
      CREATE TABLE money_group_member (
        namespace TEXT NOT NULL,
        group_id TEXT NOT NULL,
        person_id TEXT NOT NULL,
        PRIMARY KEY (namespace, group_id, person_id)
      )
    ''');
    batch.execute('''
      CREATE TABLE money_expense (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        amount_cents INTEGER NOT NULL DEFAULT 0,
        date_key TEXT NOT NULL,
        paid_by TEXT,
        group_id TEXT,
        split_mode TEXT NOT NULL DEFAULT 'EQUAL',
        my_share_cents INTEGER NOT NULL DEFAULT 0,
        notes TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        pending INTEGER NOT NULL DEFAULT 0,
        removed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    // Ordered the way the feed reads: newest bill first.
    batch.execute('''
      CREATE INDEX money_expense_by_date
        ON money_expense (namespace, date_key DESC, created_at DESC, id DESC)
    ''');
    batch.execute('''
      CREATE TABLE money_expense_share (
        namespace TEXT NOT NULL,
        expense_id TEXT NOT NULL,
        person_id TEXT NOT NULL,
        amount_cents INTEGER NOT NULL DEFAULT 0,
        percent_bp INTEGER,
        gifted INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, expense_id, person_id)
      )
    ''');
    batch.execute('''
      CREATE INDEX money_share_by_person
        ON money_expense_share (namespace, person_id)
    ''');
    batch.execute('''
      CREATE TABLE money_settlement (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        person_id TEXT NOT NULL,
        amount_cents INTEGER NOT NULL DEFAULT 0,
        direction TEXT NOT NULL DEFAULT 'TO_ME',
        date_key TEXT NOT NULL,
        notes TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        pending INTEGER NOT NULL DEFAULT 0,
        removed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    batch.execute('''
      CREATE INDEX money_settlement_by_person
        ON money_settlement (namespace, person_id)
    ''');
    // Where each collection got to, so a sync resumes rather than restarts.
    batch.execute('''
      CREATE TABLE sync_cursor (
        namespace TEXT NOT NULL,
        collection TEXT NOT NULL,
        cursor TEXT NOT NULL,
        PRIMARY KEY (namespace, collection)
      )
    ''');
  }

  /// The gym log's own rows. Same two sync flags as the money tables.
  ///
  /// A workout's exercises and sets are children of the session and are
  /// replaced with it — there is no such thing as a set that outlives the
  /// workout it was done in, so they carry no flags of their own.
  static void _createGymTables(Batch batch) {
    batch.execute('''
      CREATE TABLE gym_location (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        color INTEGER NOT NULL,
        ord INTEGER NOT NULL DEFAULT 0,
        archived INTEGER NOT NULL DEFAULT 0,
        pending INTEGER NOT NULL DEFAULT 0,
        removed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    batch.execute('''
      CREATE TABLE gym_exercise (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        name TEXT NOT NULL,
        notes TEXT NOT NULL DEFAULT '',
        archived INTEGER NOT NULL DEFAULT 0,
        pending INTEGER NOT NULL DEFAULT 0,
        removed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    batch.execute('''
      CREATE TABLE gym_session (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        date_key TEXT NOT NULL,
        location_id TEXT,
        notes TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        ended_at TEXT,
        pending INTEGER NOT NULL DEFAULT 0,
        removed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    // Newest workout first, which is how every screen reads them.
    batch.execute('''
      CREATE INDEX gym_session_by_date
        ON gym_session (namespace, date_key DESC, created_at DESC, id DESC)
    ''');
    batch.execute('''
      CREATE TABLE gym_session_exercise (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        session_id TEXT NOT NULL,
        exercise_id TEXT NOT NULL,
        name TEXT NOT NULL,
        ord INTEGER NOT NULL DEFAULT 0,
        raw TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        PRIMARY KEY (namespace, id)
      )
    ''');
    batch.execute('''
      CREATE INDEX gym_session_exercise_by_session
        ON gym_session_exercise (namespace, session_id, ord)
    ''');
    // The history sheet asks "every time I did this", across all workouts.
    batch.execute('''
      CREATE INDEX gym_session_exercise_by_exercise
        ON gym_session_exercise (namespace, exercise_id)
    ''');
    batch.execute('''
      CREATE TABLE gym_set (
        namespace TEXT NOT NULL,
        session_exercise_id TEXT NOT NULL,
        ord INTEGER NOT NULL,
        weight REAL,
        reps INTEGER,
        note TEXT,
        PRIMARY KEY (namespace, session_exercise_id, ord)
      )
    ''');
  }

  /// The timeline's own rows.
  ///
  /// Sleep is kept as the JSON it arrived as, with only the columns a range
  /// query needs pulled out alongside. It has twenty-odd fields, is never
  /// edited on the phone, and is only ever asked for one way — "what happened
  /// between these two days" — so columns for the rest would buy nothing.
  static void _createTimelineTables(Batch batch) {
    batch.execute('''
      CREATE TABLE timeline_category (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        name TEXT NOT NULL,
        color INTEGER NOT NULL,
        archived INTEGER NOT NULL DEFAULT 0,
        pending INTEGER NOT NULL DEFAULT 0,
        removed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    batch.execute('''
      CREATE TABLE timeline_entry (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        category_id TEXT,
        start_ms INTEGER NOT NULL,
        -- Null is a running timer, not a missing value.
        end_ms INTEGER,
        -- Who was there, as a json array of person ids. A column rather than a
        -- join table: it is read only ever with its entry, it is a handful of
        -- ids, and the server sends it inside the row anyway.
        person_ids TEXT NOT NULL DEFAULT '[]',
        pending INTEGER NOT NULL DEFAULT 0,
        removed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    // Every read is "the blocks overlapping this stretch of days".
    batch.execute('''
      CREATE INDEX timeline_entry_by_start
        ON timeline_entry (namespace, start_ms)
    ''');
    batch.execute('''
      CREATE TABLE timeline_sleep (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        start_ms INTEGER NOT NULL,
        end_ms INTEGER NOT NULL,
        value TEXT NOT NULL,
        removed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    batch.execute('''
      CREATE INDEX timeline_sleep_by_start
        ON timeline_sleep (namespace, start_ms)
    ''');
  }

  /// The habits, and one row per habit per day of progress against them.
  ///
  /// The schedule columns are stored as the habit sends them rather than
  /// flattened into "due on these dates": a habit is a rule, and expanding it
  /// into rows would have to be redone every time the rule changed, or the
  /// year turned over. Which days a habit is actually due is worked out in
  /// Dart, from these columns, whenever a day is drawn.
  ///
  /// A log carries no `removed` flag. There is no way to delete a day's
  /// progress — only to set it back to nothing — so the state the flag would
  /// describe cannot occur.
  static void _createHabitTables(Batch batch) {
    batch.execute('''
      CREATE TABLE habit (
        namespace TEXT NOT NULL,
        id TEXT NOT NULL,
        name TEXT NOT NULL,
        icon TEXT,
        color INTEGER NOT NULL,
        ord INTEGER NOT NULL DEFAULT 0,
        goal_type TEXT NOT NULL,
        goal_period TEXT NOT NULL,
        target_count INTEGER NOT NULL DEFAULT 1,
        target_seconds INTEGER NOT NULL DEFAULT 0,
        category_id TEXT,
        schedule_type TEXT NOT NULL,
        -- The list-shaped parts of a schedule, as json arrays. They are read
        -- only ever with their habit and never queried across, so columns for
        -- them would buy nothing a decode does not already give.
        weekdays TEXT NOT NULL DEFAULT '[]',
        week_interval INTEGER NOT NULL DEFAULT 1,
        interval_days INTEGER NOT NULL DEFAULT 2,
        interval_from_last_done INTEGER NOT NULL DEFAULT 0,
        times_per_period INTEGER NOT NULL DEFAULT 3,
        anchor_date TEXT,
        dates TEXT NOT NULL DEFAULT '[]',
        excluded_dates TEXT NOT NULL DEFAULT '[]',
        archived INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        pending INTEGER NOT NULL DEFAULT 0,
        removed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, id)
      )
    ''');
    batch.execute('''
      CREATE TABLE habit_log (
        namespace TEXT NOT NULL,
        habit_id TEXT NOT NULL,
        date_key TEXT NOT NULL,
        count INTEGER NOT NULL DEFAULT 0,
        seconds INTEGER NOT NULL DEFAULT 0,
        running_since INTEGER,
        completed_at INTEGER,
        pending INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (namespace, habit_id, date_key)
      )
    ''');
    // Every read is "the logs across this stretch of days", for a strip, a
    // week, or a month of insights.
    batch.execute('''
      CREATE INDEX habit_log_by_date
        ON habit_log (namespace, date_key)
    ''');
  }

  /// An interval habit can now count from the last time it was done.
  ///
  /// Only for a database that already had the habit tables; one created at
  /// version 8 or later has the column from the start.
  static void _addRollingInterval(Batch batch, int oldVersion) {
    if (oldVersion < 7) return;
    batch.execute(
      'ALTER TABLE habit ADD COLUMN interval_from_last_done '
      'INTEGER NOT NULL DEFAULT 0',
    );
  }

  /// A workout can now say when it ended, instead of the app inferring it from
  /// the calendar.
  ///
  /// Both columns are backfilled from `created_at`: every cached session
  /// predates them, and the day it was made is the only timestamp this device
  /// has for it. `ended_at` stays null so nothing is claimed about workouts
  /// that were never explicitly finished — the next pull brings the server's
  /// answer, and until then the idle window closes them.
  ///
  /// Only for a database that already had the gym tables; one created at
  /// version 9 or later has both columns from the start.
  static void _addSessionEnd(Batch batch, int oldVersion) {
    if (oldVersion < 3) return;
    batch.execute(
      "ALTER TABLE gym_session ADD COLUMN updated_at TEXT NOT NULL DEFAULT ''",
    );
    batch.execute('ALTER TABLE gym_session ADD COLUMN ended_at TEXT');
    batch.execute(
      "UPDATE gym_session SET updated_at = created_at WHERE updated_at = ''",
    );
  }

  /// A place now remembers which city was chosen, not just what was typed.
  ///
  /// Both columns stay null on every cached row, which is the honest answer:
  /// nothing already on this device was picked from a list. The next pull
  /// brings the server's copy, and a place typed before this existed keeps
  /// grouping by name until somebody picks a city for it.
  ///
  /// Only for a database that already had `person_place`. Below version 5 it
  /// is `_createPersonChildTables` that makes that table — on the way up from
  /// either 1 or 4 — and it makes it with these columns already on it.
  static void _addPlaceCity(Batch batch, int oldVersion) {
    if (oldVersion < 5) return;
    batch.execute('ALTER TABLE person_place ADD COLUMN city_id INTEGER');
    batch.execute('ALTER TABLE person_place ADD COLUMN timezone TEXT');
  }

  /// Asks again for every row that has gained a column since it was fetched.
  ///
  /// The delta feed only sends what changed after the cursor, and a row does
  /// not change because this app learned to read more of it. An older build
  /// that was sent a workout's end, or who was at a dinner, dropped the part it
  /// had no column for and moved its cursor past the row — so without this the
  /// new columns keep their defaults for good.
  ///
  /// Any later migration that adds a column the server already sends has to
  /// forget that collection's cursor too. Rows with an unsent change are safe:
  /// a delta never overwrites those.
  static void _refetchWidenedRows(Batch batch) {
    batch.execute('''
      CREATE TABLE IF NOT EXISTS sync_cursor (
        namespace TEXT NOT NULL,
        collection TEXT NOT NULL,
        cursor TEXT NOT NULL,
        PRIMARY KEY (namespace, collection)
      )
    ''');
    batch.execute(
      'DELETE FROM sync_cursor WHERE collection IN '
      "('people', 'timeEntries', 'gymSessions', 'habits')",
    );
  }

  /// Ids this device invented that the server replaced with its own.
  ///
  /// The server identifies some rows by name rather than by id — a person, a
  /// category, a gym — so creating one it already has answers with the row it
  /// already has, under a different id. Everything queued and everything
  /// stored is repointed when that happens, but a screen may still be holding
  /// the id it was handed a moment earlier. This is how that id is still
  /// understood afterwards.
  static void _createRemapTable(Batch batch) {
    batch.execute('''
      CREATE TABLE id_remap (
        namespace TEXT NOT NULL,
        kind TEXT NOT NULL,
        from_id TEXT NOT NULL,
        to_id TEXT NOT NULL,
        PRIMARY KEY (namespace, kind, from_id)
      )
    ''');
  }

  Future<void> recordRemap({
    required String namespace,
    required String kind,
    required String from,
    required String to,
    DatabaseExecutor? txn,
  }) async {
    final db = txn ?? await _db;
    // Anything that already pointed at the old id now points at the new one,
    // so a chain never grows longer than one link.
    await db.update(
      'id_remap',
      {'to_id': to},
      where: 'namespace = ? AND kind = ? AND to_id = ?',
      whereArgs: [namespace, kind, from],
    );
    await db.insert('id_remap', {
      'namespace': namespace,
      'kind': kind,
      'from_id': from,
      'to_id': to,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// What [id] became, or [id] itself when nothing renamed it.
  Future<String> resolveId({
    required String namespace,
    required String kind,
    required String id,
  }) async {
    final db = await _db;
    final rows = await db.query(
      'id_remap',
      columns: ['to_id'],
      where: 'namespace = ? AND kind = ? AND from_id = ?',
      whereArgs: [namespace, kind, id],
      limit: 1,
    );
    return rows.isEmpty ? id : rows.first['to_id']! as String;
  }

  /// Runs [work] against the database in one transaction.
  ///
  /// The reason the whole store is one file: a write applies to the money
  /// tables and lands in the outbox together, or neither happens.
  Future<T> transaction<T>(Future<T> Function(Transaction txn) work) async =>
      (await _db).transaction(work);

  Future<Database> get database => _db;

  Future<String?> readDocument({
    required String namespace,
    required String collection,
    required String key,
  }) async {
    final db = await _db;
    final rows = await db.query(
      'documents',
      columns: ['value'],
      where: 'namespace = ? AND collection = ? AND key = ?',
      whereArgs: [namespace, collection, key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> writeDocument({
    required String namespace,
    required String collection,
    required String key,
    required String value,
  }) async {
    final db = await _db;
    await db.insert('documents', {
      'namespace': namespace,
      'collection': collection,
      'key': key,
      'value': value,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> removeDocument({
    required String namespace,
    required String collection,
    required String key,
  }) async {
    final db = await _db;
    await db.delete(
      'documents',
      where: 'namespace = ? AND collection = ? AND key = ?',
      whereArgs: [namespace, collection, key],
    );
  }

  /// Drops all but the [keep] most recently written documents in a collection.
  ///
  /// This is what stops a cache of individually addressed things — workouts
  /// opened one after another — from growing for ever.
  Future<void> trimDocuments({
    required String namespace,
    required String collection,
    required int keep,
  }) async {
    final db = await _db;
    await db.rawDelete(
      '''
      DELETE FROM documents
       WHERE namespace = ? AND collection = ?
         AND key NOT IN (
           SELECT key FROM documents
            WHERE namespace = ? AND collection = ?
            ORDER BY updated_at DESC, rowid DESC
            LIMIT ?
         )
      ''',
      [namespace, collection, namespace, collection, keep],
    );
  }

  /// The collection's rows, oldest first.
  Future<List<String>> readRecords({
    required String namespace,
    required String collection,
  }) async {
    final db = await _db;
    final rows = await db.query(
      'records',
      columns: ['value'],
      where: 'namespace = ? AND collection = ?',
      whereArgs: [namespace, collection],
      orderBy: 'seq ASC',
    );
    return [for (final row in rows) row['value'] as String];
  }

  /// Replaces a collection wholesale, in one transaction.
  ///
  /// Whole-list rather than append-only because folding a queue rewrites what
  /// is already in it: an edit to an unsent row changes that row rather than
  /// adding to it. Doing it in a transaction is what makes that safe — the
  /// queue on disk is either the old one or the new one, never a torn mixture
  /// of the two, which is precisely what a single rewritten JSON blob could
  /// not guarantee.
  Future<void> replaceRecords({
    required String namespace,
    required String collection,
    required List<String> values,
  }) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.delete(
        'records',
        where: 'namespace = ? AND collection = ?',
        whereArgs: [namespace, collection],
      );
      final batch = txn.batch();
      for (final value in values) {
        batch.insert('records', {
          'namespace': namespace,
          'collection': collection,
          'value': value,
        });
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> close() async {
    final opened = _database;
    _database = null;
    if (opened != null) await (await opened).close();
  }
}
