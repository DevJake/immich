final _whitespace = RegExp(r'\s+');
final _wordChar = RegExp(r'\w');

String? getCameraName(String? make, String? model) {
  final trimmedMake = make?.trim() ?? '';
  final trimmedModel = model?.trim() ?? '';

  if (trimmedMake.isEmpty && trimmedModel.isEmpty) {
    return null;
  }

  if (trimmedMake.isEmpty) {
    return trimmedModel;
  }

  if (trimmedModel.isEmpty) {
    return trimmedMake;
  }

  final lowerModel = trimmedModel.toLowerCase();
  final modelIncludesMake = trimmedMake.toLowerCase().split(_whitespace).any((word) {
    final charAfterWord = lowerModel.length > word.length ? lowerModel[word.length] : '';
    return lowerModel.startsWith(word) && !_wordChar.hasMatch(charAfterWord);
  });

  return modelIncludesMake ? trimmedModel : '$trimmedMake $trimmedModel';
}
