import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';

void main() {
  test(
    'a screen opened later is not handed the time the app started',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final started = container.read(currentTimeProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(container.read(currentTimeProvider).isAfter(started), isTrue);
    },
  );
}
