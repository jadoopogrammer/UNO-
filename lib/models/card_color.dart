enum CardColor {
  red,
  blue,
  green,
  yellow,
  wild;

  String get displayName {
    switch (this) {
      case CardColor.red:
        return 'Red';
      case CardColor.blue:
        return 'Blue';
      case CardColor.green:
        return 'Green';
      case CardColor.yellow:
        return 'Yellow';
      case CardColor.wild:
        return 'Wild';
    }
  }

  bool get isPlayableColor => this != CardColor.wild;
}
