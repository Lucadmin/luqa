import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/features/money/application/money_controller.dart';
import 'package:luqa/features/money/data/money_providers.dart';
import 'package:luqa/features/money/domain/money_models.dart';

/// One person's whole history with the user.
///
/// A read, not a controller: everything that writes to it goes through the
/// money controller, and this simply reloads. Watching the overview is what
/// makes it do so: the controller re-reads that after every write, sent or
/// not. Following the sync engine instead left the old balance standing for as
/// long as the phone was offline, beside a button offering to settle it again.
final personLedgerProvider = FutureProvider.autoDispose
    .family<PersonLedger, String>((ref, personId) async {
      ref.watch(moneyControllerProvider.select((state) => state.overview));
      final repository = ref.watch(moneyRepositoryProvider);
      return repository.loadLedger(personId);
    });
