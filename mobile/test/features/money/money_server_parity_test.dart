import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/money/domain/money_models.dart';
import 'package:luqa/features/money/domain/money_split.dart';
import 'package:luqa/features/money/presentation/money_formatters.dart';

/// The preview against the server's own answers.
///
/// `support/split_vectors.json` was written by running the server's
/// `computeSplit`, `defaultSplitFor` and `parseAmountToCents` over random bills
/// of zero to nine people. What is compared is therefore not two readings of
/// the rules but the two implementations, down to who absorbs the odd cent.
void main() {
  final vectors =
      jsonDecode(
            File(
              Platform.environment['SPLIT_VECTORS'] ??
                  'test/features/money/support/split_vectors.json',
            ).readAsStringSync(),
          )
          as Map<String, Object?>;

  test('every split comes out as the server divides it', () {
    for (final raw in vectors['splits']! as List<Object?>) {
      final [
        mode as String,
        amountCents as int,
        includeMe as int,
        people as List<Object?>,
        myShareCents as int,
        shares as List<Object?>,
        overAssigned as int,
      ] = raw! as List<Object?>;

      final result = computeSplit(
        amountCents: amountCents,
        mode: SplitMode.fromWire(mode),
        includeMe: includeMe == 1,
        participants: [
          for (final (index, person) in people.indexed)
            SplitParticipant(
              personId: 'p$index',
              percentBp: (person! as List<Object?>)[0] as int?,
              amountCents: (person as List<Object?>)[1] as int?,
            ),
        ],
      );

      expect(result.myShareCents, myShareCents, reason: '$raw');
      expect(
        [
          for (final share in result.shares)
            [share.amountCents, share.percentBp],
        ],
        shares,
        reason: '$raw',
      );
      expect(result.overAssigned, overAssigned == 1, reason: '$raw');
      if (!result.overAssigned) {
        expect(
          result.shares.fold(
            result.myShareCents,
            (sum, s) => sum + s.amountCents,
          ),
          amountCents,
          reason: 'the shares are not the bill: $raw',
        );
      }
    }
  });

  test('the usual cuts open the split the browser opens', () {
    for (final raw in vectors['defaults']! as List<Object?>) {
      final [cuts as List<Object?>, mode as String, percents as List<Object?>] =
          raw! as List<Object?>;
      final result = defaultSplitFor([
        for (final (index, cut) in cuts.indexed)
          Person(
            id: 'p$index',
            name: 'p$index',
            colorValue: 0,
            emoji: null,
            defaultPercent: cut as int?,
            order: index,
            archived: false,
          ),
      ]);
      expect(result.mode.wireName, mode, reason: '$raw');
      expect(
        [for (final p in result.participants) p.percentBp],
        percents,
        reason: '$raw',
      );
    }
  });

  test('the same keystrokes are the same amount', () {
    for (final raw in vectors['amounts']! as List<Object?>) {
      final [text as String, cents as int?] = raw! as List<Object?>;
      // A lone separator is nothing yet here and zero there; neither saves.
      expect(parseAmountToCents(text) ?? 0, cents ?? 0, reason: '"$text"');
    }
  });
}
