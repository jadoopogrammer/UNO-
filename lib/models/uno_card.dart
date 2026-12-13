import 'card_color.dart';
import 'card_type.dart';

class UnoCard {
  final String id;
  final CardColor color;
  final CardType type;
  final int? numberValue; // 0-9 for number cards, null for others

  const UnoCard({
    required this.id,
    required this.color,
    required this.type,
    this.numberValue,
  });

  int get scoreValue {
    if (type == CardType.number) {
      return numberValue ?? 0;
    }
    return type.defaultScoreValue;
  }

  String get label {
    switch (type) {
      case CardType.number:
        return '${numberValue ?? 0}';
      case CardType.skip:
        return '⊘';
      case CardType.reverse:
        return '⇄';
      case CardType.drawTwo:
        return '+2';
      case CardType.wild:
        return 'WILD';
      case CardType.wildDrawFour:
        return '+4';
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'color': color.name,
        'type': type.name,
        'numberValue': numberValue,
      };

  factory UnoCard.fromJson(Map<String, dynamic> json) => UnoCard(
        id: json['id'] as String,
        color: CardColor.values.byName(json['color'] as String),
        type: CardType.values.byName(json['type'] as String),
        numberValue: json['numberValue'] as int?,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UnoCard &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          color == other.color &&
          type == other.type &&
          numberValue == other.numberValue;

  @override
  int get hashCode => Object.hash(id, color, type, numberValue);

  @override
  String toString() => 'UnoCard($id: ${color.name} ${type.name} $numberValue)';
}
