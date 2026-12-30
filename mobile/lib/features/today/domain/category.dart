class Category {
  const Category({
    required this.id,
    required this.name,
    required this.colorValue,
    this.archived = false,
  });

  final String id;
  final String name;
  final int colorValue;
  final bool archived;
}
