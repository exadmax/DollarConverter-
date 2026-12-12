/// A provider quote. The timestamp is the market observation, not the app refresh time.
class QuoteSnapshot {
  const QuoteSnapshot({
    required this.value,
    required this.source,
    this.observedAt,
    this.changePercent,
    this.saved = false,
  });

  final double value;
  final String source;
  final DateTime? observedAt;
  final double? changePercent;
  final bool saved;

  static double? finiteNumber(Object? value) {
    final result = double.tryParse(value?.toString() ?? '');
    return result != null && result.isFinite ? result : null;
  }

  static DateTime? epochSeconds(Object? value) {
    final seconds = int.tryParse(value?.toString() ?? '');
    if (seconds == null || seconds <= 0 || seconds >= 4102444800) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }

  String get description {
    final date = observedAt?.toLocal();
    String pad(int n) => n.toString().padLeft(2, '0');
    final when = date == null
        ? 'horário não informado'
        : '${pad(date.day)}/${pad(date.month)} às ${pad(date.hour)}:${pad(date.minute)}';
    return saved ? 'Última cotação salva · $source · $when' : '$source · $when';
  }

  Map<String, Object?> toJson() => {
    'value': value,
    'source': source,
    'observedAt': observedAt?.toIso8601String(),
    'changePercent': changePercent,
  };

  static QuoteSnapshot? fromCache(Map<String, dynamic> json) {
    final value = finiteNumber(json['value']);
    final source = json['source'];
    final at = DateTime.tryParse(json['observedAt']?.toString() ?? '');
    if (value == null || value <= 0 || source is! String || at == null) {
      return null;
    }
    return QuoteSnapshot(
      value: value,
      source: source,
      observedAt: at,
      changePercent: finiteNumber(json['changePercent']),
      saved: true,
    );
  }
}
