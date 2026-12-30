import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/today/data/outbox.dart';
import 'package:luqa/features/today/data/remote_today_repository.dart';
import 'package:luqa/features/today/data/timeline_local_store.dart';
import 'package:luqa/features/today/domain/category.dart';
import 'package:luqa_api/api.dart' as api;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../../helpers/test_store.dart';
import 'sync_engine_harness.dart';

class _CategoryApi extends FakeApi {
  @override
  Future<List<api.Category>> listCategories() async => [
    api.Category(id: 'old', name: 'Legacy', color: '#6543e8', archived: true),
    api.Category(id: 'new', name: 'Current', color: '#6543e8', archived: false),
  ];
}

void main() {
  sqfliteFfiInit();
  test(
    'archived categories retain history labels across remote, local and queue reads',
    () async {
      final store = openTestStore();
      addTearDown(store.close);
      final local = TimelineLocalStore(namespace: 'archive-test', store: store);
      final categories = await RemoteTodayRepository(
        client: _CategoryApi(),
      ).loadCategories();
      expect(categories.map((c) => c.id), contains('old'));
      await local.applyCategories(categories, const []);
      final saved = await local.categories();
      expect(saved.map((c) => c.id), contains('old'));
      final mutation = CreateCategory(
        category: saved.firstWhere((c) => c.id == 'old'),
        queuedAt: DateTime(2026),
      );
      final restored = TimelineMutation.fromJson(mutation.toJson())!;
      expect((restored.toJson()['category'] as Map)['archived'], isTrue);
      await local.putCategory(
        const Category(
          id: 'explicit',
          name: 'Explicit',
          colorValue: 0xff6543e8,
        ),
        archived: true,
      );
      expect((await local.categories()).map((c) => c.id), contains('explicit'));
    },
  );
}
