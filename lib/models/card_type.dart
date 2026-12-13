enum CardType {
  number,
  skip,
  reverse,
  drawTwo,
  wild,
  wildDrawFour;

  bool get isActionCard =>
      this == CardType.skip ||
      this == CardType.reverse ||
      this == CardType.drawTwo;

  bool get isWildCard =>
      this == CardType.wild || this == CardType.wildDrawFour;

  int get defaultScoreValue {
    switch (this) {
      case CardType.number:
        return 0; // Uses number face value
      case CardType.skip:
      case CardType.reverse:
      case CardType.drawTwo:
        return 20;
      case CardType.wild:
      case CardType.wildDrawFour:
        return 50;
    }
  }
}
