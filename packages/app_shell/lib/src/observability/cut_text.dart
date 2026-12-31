/// The first [maxLength] code units of [text], or one fewer where that would
/// split a surrogate pair.
String cutText(String text, int maxLength) {
  assert(maxLength > 0, 'maxLength must be positive');
  if (text.length <= maxLength) return text;
  final splitsPair =
      _isHighSurrogate(text.codeUnitAt(maxLength - 1)) &&
      _isLowSurrogate(text.codeUnitAt(maxLength));
  return text.substring(0, splitsPair ? maxLength - 1 : maxLength);
}

bool _isHighSurrogate(int codeUnit) => (codeUnit & 0xFC00) == 0xD800;

bool _isLowSurrogate(int codeUnit) => (codeUnit & 0xFC00) == 0xDC00;
