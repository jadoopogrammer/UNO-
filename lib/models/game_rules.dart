class GameRules {
  // 14 Popular Family House Rules
  final bool allowStacking; // 1. Card Stacking (+2 on +2, +4 on +4)
  final bool drawUntilMatch; // 2. Draw Until Match (timer pauses while drawing)
  final bool allow7_0; // 3. 7-0 Hand Swap (7 swaps, 0 shifts all hands)
  final bool allowJumpIn; // 4. Jump-In Rule (play identical card out of turn)
  final bool skipBounce; // 5. Skip Bounce (playing Skip passes skip forward)
  final bool pureWildFour; // 6. Pure Wild +4 (play anytime without challenge)
  final bool mercyRule; // 7. The Mercy Rule (hand >= 15 cards eliminated)
  final bool doublePlay; // 8. Double Play (matching number pairs played together)
  final bool superStack; // 9. Super Stack (+2 can stack on +4)
  final bool quickBlitz; // 10. Quick Blitz (fast 15s turn timer)
  final bool safeUno; // 11. Safe UNO Protection (friendly family grace period)
  final bool reverseDeflection; // 12. Reverse Deflection (bounces penalties back)
  final bool forcePlayDrawn; // 13. Blind Mystery Draw (auto-play drawn card if matching)
  final bool monopolyColor; // 14. Monopoly Color Lock (locks color for 2 turns)

  final bool officialChallengeRule; // Challenge +4 legality
  final int turnTimeoutSeconds; // Seconds per turn before auto-draw
  final int targetScore; // Standard 500 or 0 for single-round empty hand

  const GameRules({
    this.allowStacking = false, // Default official rules
    this.drawUntilMatch = false,
    this.allow7_0 = false,
    this.allowJumpIn = false,
    this.skipBounce = false,
    this.pureWildFour = false,
    this.mercyRule = false,
    this.doublePlay = false,
    this.superStack = false,
    this.quickBlitz = false,
    this.safeUno = false,
    this.reverseDeflection = false,
    this.forcePlayDrawn = false,
    this.monopolyColor = false,
    this.officialChallengeRule = true,
    this.turnTimeoutSeconds = 30,
    this.targetScore = 0,
  });

  bool get isOfficialDefault =>
      !allowStacking &&
      !drawUntilMatch &&
      !allow7_0 &&
      !allowJumpIn &&
      !skipBounce &&
      !pureWildFour &&
      !mercyRule &&
      !doublePlay &&
      !superStack &&
      !quickBlitz &&
      !safeUno &&
      !reverseDeflection &&
      !forcePlayDrawn &&
      !monopolyColor &&
      turnTimeoutSeconds == 30;

  int get effectiveTurnTimeout =>
      quickBlitz ? 15 : (turnTimeoutSeconds > 0 ? turnTimeoutSeconds : 30);

  GameRules copyWith({
    bool? allowStacking,
    bool? drawUntilMatch,
    bool? allow7_0,
    bool? allowJumpIn,
    bool? skipBounce,
    bool? pureWildFour,
    bool? mercyRule,
    bool? doublePlay,
    bool? superStack,
    bool? quickBlitz,
    bool? safeUno,
    bool? reverseDeflection,
    bool? forcePlayDrawn,
    bool? monopolyColor,
    bool? officialChallengeRule,
    int? turnTimeoutSeconds,
    int? targetScore,
  }) {
    return GameRules(
      allowStacking: allowStacking ?? this.allowStacking,
      drawUntilMatch: drawUntilMatch ?? this.drawUntilMatch,
      allow7_0: allow7_0 ?? this.allow7_0,
      allowJumpIn: allowJumpIn ?? this.allowJumpIn,
      skipBounce: skipBounce ?? this.skipBounce,
      pureWildFour: pureWildFour ?? this.pureWildFour,
      mercyRule: mercyRule ?? this.mercyRule,
      doublePlay: doublePlay ?? this.doublePlay,
      superStack: superStack ?? this.superStack,
      quickBlitz: quickBlitz ?? this.quickBlitz,
      safeUno: safeUno ?? this.safeUno,
      reverseDeflection: reverseDeflection ?? this.reverseDeflection,
      forcePlayDrawn: forcePlayDrawn ?? this.forcePlayDrawn,
      monopolyColor: monopolyColor ?? this.monopolyColor,
      officialChallengeRule:
          officialChallengeRule ?? this.officialChallengeRule,
      turnTimeoutSeconds: turnTimeoutSeconds ?? this.turnTimeoutSeconds,
      targetScore: targetScore ?? this.targetScore,
    );
  }

  Map<String, dynamic> toJson() => {
        'allowStacking': allowStacking,
        'drawUntilMatch': drawUntilMatch,
        'allow7_0': allow7_0,
        'allowJumpIn': allowJumpIn,
        'skipBounce': skipBounce,
        'pureWildFour': pureWildFour,
        'mercyRule': mercyRule,
        'doublePlay': doublePlay,
        'superStack': superStack,
        'quickBlitz': quickBlitz,
        'safeUno': safeUno,
        'reverseDeflection': reverseDeflection,
        'forcePlayDrawn': forcePlayDrawn,
        'monopolyColor': monopolyColor,
        'officialChallengeRule': officialChallengeRule,
        'turnTimeoutSeconds': turnTimeoutSeconds,
        'targetScore': targetScore,
      };

  factory GameRules.fromJson(Map<String, dynamic> json) => GameRules(
        allowStacking: (json['allowStacking'] as bool?) ?? false,
        drawUntilMatch: (json['drawUntilMatch'] as bool?) ?? false,
        allow7_0: (json['allow7_0'] as bool?) ?? false,
        allowJumpIn: (json['allowJumpIn'] as bool?) ?? false,
        skipBounce: (json['skipBounce'] as bool?) ?? false,
        pureWildFour: (json['pureWildFour'] as bool?) ?? false,
        mercyRule: (json['mercyRule'] as bool?) ?? false,
        doublePlay: (json['doublePlay'] as bool?) ?? false,
        superStack: (json['superStack'] as bool?) ?? false,
        quickBlitz: (json['quickBlitz'] as bool?) ?? false,
        safeUno: (json['safeUno'] as bool?) ?? false,
        reverseDeflection: (json['reverseDeflection'] as bool?) ?? false,
        forcePlayDrawn: (json['forcePlayDrawn'] as bool?) ?? false,
        monopolyColor: (json['monopolyColor'] as bool?) ?? false,
        officialChallengeRule:
            (json['officialChallengeRule'] as bool?) ?? true,
        turnTimeoutSeconds: (json['turnTimeoutSeconds'] as int?) ?? 30,
        targetScore: (json['targetScore'] as int?) ?? 0,
      );
}
