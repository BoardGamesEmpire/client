/// How much harm a permission can do in the wrong hands: an API key's if the
/// key leaks (#1028), or a plugin's (#236).
enum RiskLevel {
  low,
  medium,
  high,
  critical,

  /// A level this client does not know, or none at all.
  unknown;

  /// Resolves the server's `riskLevel`, which is capitalised on the wire,
  /// degrading to [unknown].
  static RiskLevel fromWire(String? value) => switch (value) {
    'Low' => RiskLevel.low,
    'Medium' => RiskLevel.medium,
    'High' => RiskLevel.high,
    'Critical' => RiskLevel.critical,
    _ => RiskLevel.unknown,
  };

  /// The level as the server spells it.
  ///
  /// Throws a [StateError] for [unknown]: the server has no such level, and
  /// one it sent and this client doesn't know can't be sent back as it was.
  String get wireName => switch (this) {
    RiskLevel.low => 'Low',
    RiskLevel.medium => 'Medium',
    RiskLevel.high => 'High',
    RiskLevel.critical => 'Critical',
    RiskLevel.unknown => throw StateError('An unknown risk has no wire name'),
  };
}
