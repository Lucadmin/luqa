import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/people/presentation/people_screen.dart';

/// A segment of the lens switcher, found by the word a thumb would aim at.
Finder lens(String name) => find.descendant(
  of: find.byKey(const ValueKey('people-lenses')),
  matching: find.text(PeopleLens.values.byName(name).label),
);
