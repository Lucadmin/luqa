import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/storage/luqa_store.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Every database an earlier build can have left behind, opened by this one.
///
/// Each is made by taking a current database back a version at a time, undoing
/// what that version's migration added.
///
/// What has to be watched for is quiet failure: a migration that throws does
/// not surface, because the store then starts the database over. So each case
/// checks that rows the server cannot resend, and rows that it could, are
/// still there afterwards.
const _undo = <int, List<String>>{
  // Version 12 changed rows, not the schema.
  11: [],
  10: [
    'ALTER TABLE person DROP COLUMN closeness',
    'ALTER TABLE person DROP COLUMN connections',
  ],
  9: [
    'ALTER TABLE person_place DROP COLUMN city_id',
    'ALTER TABLE person_place DROP COLUMN timezone',
  ],
  8: [
    'ALTER TABLE gym_session DROP COLUMN updated_at',
    'ALTER TABLE gym_session DROP COLUMN ended_at',
  ],
  7: ['ALTER TABLE habit DROP COLUMN interval_from_last_done'],
  6: ['DROP TABLE habit', 'DROP TABLE habit_log'],
  5: ['ALTER TABLE timeline_entry DROP COLUMN person_ids'],
  4: [
    'DROP TABLE id_remap',
    'DROP TABLE person_place',
    'DROP TABLE person_channel',
    'DROP TABLE person_note',
    'DROP TABLE person_gift',
    'ALTER TABLE person DROP COLUMN nickname',
    'ALTER TABLE person DROP COLUMN photo_url',
    'ALTER TABLE person DROP COLUMN birthday_year',
    'ALTER TABLE person DROP COLUMN birthday_month',
    'ALTER TABLE person DROP COLUMN birthday_day',
    'ALTER TABLE person DROP COLUMN cadence_days',
    'ALTER TABLE person DROP COLUMN last_seen_at',
    'ALTER TABLE person DROP COLUMN google_resource_name',
    'ALTER TABLE person RENAME TO money_person',
  ],
  3: [
    'DROP TABLE timeline_category',
    'DROP TABLE timeline_entry',
    'DROP TABLE timeline_sleep',
  ],
  2: [
    'DROP TABLE gym_location',
    'DROP TABLE gym_exercise',
    'DROP TABLE gym_session',
    'DROP TABLE gym_session_exercise',
    'DROP TABLE gym_set',
  ],
  1: [
    'DROP TABLE money_person',
    'DROP TABLE money_group',
    'DROP TABLE money_group_member',
    'DROP TABLE money_expense',
    'DROP TABLE money_expense_share',
    'DROP TABLE money_settlement',
    'DROP TABLE sync_cursor',
  ],
};

void main() {
  sqfliteFfiInit();

  late String path;

  setUp(() {
    final directory = Directory.systemTemp.createTempSync('luqa-upgrade-');
    addTearDown(() => directory.deleteSync(recursive: true));
    path = p.join(directory.path, 'luqa.db');
  });

  Future<T> withStore<T>(Future<T> Function(Database db) work) async {
    final store = LuqaStore(factory: databaseFactoryFfi, path: path);
    try {
      return await work(await store.database);
    } finally {
      await store.close();
    }
  }

  Future<void> rewind(int version) async {
    final db = await databaseFactoryFfi.openDatabase(path);
    for (var from = 11; from >= version; from--) {
      for (final statement in _undo[from]!) {
        await db.execute(statement);
      }
    }
    await db.execute('PRAGMA user_version = $version');
    await db.close();
  }

  for (var version = 1; version <= 11; version++) {
    test('a version $version database upgrades without loss', () async {
      final current = await withStore(_schema);
      await withStore((db) async {});
      await rewind(version);

      final old = await databaseFactoryFfi.openDatabase(path);
      await old.insert('records', _record);
      await old.insert('documents', _document);
      final people = version >= 5 ? 'person' : 'money_person';
      if (version >= 2) {
        await old.insert(people, _person);
        await old.insert('sync_cursor', _cursor('people'));
        await old.insert('sync_cursor', _cursor('expenses'));
      }
      await old.close();

      await withStore((db) async {
        expect(await _schema(db), current);
        expect(await db.query('records'), hasLength(1));
        expect(await db.query('documents'), hasLength(1));
        if (version < 2) return;
        expect((await db.query('person')).single['name'], 'Ada');
        // Only what has gained columns is asked for again.
        expect(
          (await db.query('sync_cursor')).single['collection'],
          'expenses',
        );
      });
    });
  }

  test('a newer file loses its caches and keeps the queue', () async {
    final current = await withStore(_schema);
    await withStore((db) async {
      await db.insert('records', _record);
      await db.insert('documents', _document);
      await db.execute('CREATE TABLE from_the_future (id TEXT)');
      await db.execute('PRAGMA user_version = 99');
    });

    await withStore((db) async {
      expect(await _schema(db), current);
      expect(await db.query('records'), hasLength(1));
      expect(await db.query('documents'), isEmpty);
    });
  });
}

const _record = {
  'namespace': 'user-a',
  'collection': 'outbox.gym',
  'value': '{}',
};

const _document = {
  'namespace': 'user-a',
  'collection': 'money',
  'key': 'overview',
  'value': '{}',
  'updated_at': 0,
};

const _person = {'namespace': 'user-a', 'id': 'ada', 'name': 'Ada', 'color': 0};

Map<String, Object?> _cursor(String collection) => {
  'namespace': 'user-a',
  'collection': collection,
  'cursor': 'c',
};

/// Tables with their columns, and the indexes. Column order is left out, as a
/// column added later sits at the end.
Future<Set<String>> _schema(Database db) async {
  final objects = await db.rawQuery(
    "SELECT type, name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'",
  );
  return {
    for (final object in objects)
      if (object['type'] != 'table')
        'index ${object['name']}'
      else
        for (final column in await db.rawQuery(
          'PRAGMA table_info("${object['name']}")',
        ))
          '${object['name']}.${column['name']} ${column['type']} '
              '${column['notnull']} ${column['pk']}',
  };
}
