import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../models/card_color.dart';
import '../../models/uno_card.dart';
import '../cards/uno_card_widget.dart';
import '../theme/game_colors.dart';

class FannedHandWidget extends StatefulWidget {
  final List<UnoCard> cards;
  final bool isMyTurn;
  final CardColor activeColor;
  final UnoCard? topDiscardCard;
  final int pendingPenalty;
  final Function(UnoCard card) onPlayCard;
  final int? visibleCount;
  final bool isFaceDown;

  /// When non-null, the local player drew this card and may play ONLY
  /// it (or PASS): it is highlighted, every other card is non-playable.
  final String? drawnCardId;

  /// Force-play-drawn: the drawn card MUST be played (no PASS).
  final bool drawnCardMustPlay;

  /// Cards glowing for an out-of-turn affordance: an identical
  /// Jump-In card, or eligible Skip/Reverse reaction cards. A single
  /// tap on one fires [onHighlightedCardTap] immediately.
  final Set<String> highlightedCardIds;
  final ValueChanged<UnoCard>? onHighlightedCardTap;

  /// Selection lifted to the parent (Double Play PLAY PAIR button).
  final ValueChanged<String?>? onSelectionChanged;

  /// Snackbar text when a non-playable card is tapped in a special
  /// state (reaction pending, waiting, ...). Null = default text.
  final String? blockedTapMessage;

  const FannedHandWidget({
    super.key,
    required this.cards,
    required this.isMyTurn,
    required this.activeColor,
    required this.topDiscardCard,
    this.pendingPenalty = 0,
    required this.onPlayCard,
    this.visibleCount,
    this.isFaceDown = false,
    this.drawnCardId,
    this.drawnCardMustPlay = false,
    this.highlightedCardIds = const {},
    this.onHighlightedCardTap,
    this.onSelectionChanged,
    this.blockedTapMessage,
  });

  @override
  State<FannedHandWidget> createState() => _FannedHandWidgetState();
}

class _FannedHandWidgetState extends State<FannedHandWidget> {
  String? _selectedCardId;

  /// Selection that is still valid: a card selected before drawing must
  /// not stay selected (or show FLICK TO PLAY) once only the drawn card
  /// may be played.
  @override
  void didUpdateWidget(FannedHandWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Selected card left the hand (pair play, hand swap, ...): drop
    // the stale selection so FLICK TO PLAY cannot target a ghost.
    if (_selectedCardId != null &&
        !widget.cards.any((c) => c.id == _selectedCardId)) {
      _selectedCardId = null;
    }
  }

  String? get _effectiveSelectedCardId {
    if (widget.drawnCardId != null && _selectedCardId != widget.drawnCardId) {
      return null;
    }
    return _selectedCardId;
  }

  bool _isCardPlayable(UnoCard card) {
    if (widget.isFaceDown) return false;
    // Glowing Jump-In / reaction cards are tappable out of turn.
    if (widget.highlightedCardIds.contains(card.id)) return true;
    if (!widget.isMyTurn) return false;

    // Drawn-card pending: only the drawn card is playable.
    if (widget.drawnCardId != null) return card.id == widget.drawnCardId;

    // Stacking penalty active
    if (widget.pendingPenalty > 0) {
      if (card.color == CardColor.wild) return true; // Wild 4 can stack
      if (widget.topDiscardCard != null &&
          card.type == widget.topDiscardCard!.type) {
        return true;
      }
      return false;
    }

    // Normal turn: Wild cards always playable
    if (card.color == CardColor.wild) return true;

    // Color match
    if (card.color == widget.activeColor) return true;

    // Type or number match
    if (widget.topDiscardCard != null) {
      if (card.type == widget.topDiscardCard!.type &&
          card.numberValue == widget.topDiscardCard!.numberValue) {
        return true;
      }
      if (card.numberValue != null &&
          card.numberValue == widget.topDiscardCard!.numberValue) {
        return true;
      }
    }

    return false;
  }

  void _setSelected(String? cardId) {
    setState(() => _selectedCardId = cardId);
    widget.onSelectionChanged?.call(cardId);
  }

  void _handleCardTap(UnoCard card) {
    // Jump-In / reaction: one tap on the glowing card acts at once.
    if (widget.highlightedCardIds.contains(card.id) &&
        widget.onHighlightedCardTap != null) {
      widget.onHighlightedCardTap!(card);
      _setSelected(null);
      return;
    }
    if (!_isCardPlayable(card)) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: GameColors.redDark,
          content: Text(
            widget.blockedTapMessage ??
                (widget.drawnCardId != null
                    ? (widget.drawnCardMustPlay
                          ? 'Must play the drawn card!'
                          : 'Play the drawn card or tap PASS.')
                    : 'Cannot play this card! Match color, number, or play Wild.'),
          ),
          duration: const Duration(milliseconds: 900),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (_effectiveSelectedCardId == card.id) {
      // Double tap -> Play immediately
      widget.onPlayCard(card);
      _setSelected(null);
    } else {
      // First tap -> Select & elevate
      _setSelected(card.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final displayCards =
        widget.visibleCount != null &&
            widget.visibleCount! < widget.cards.length
        ? widget.cards.take(widget.visibleCount!).toList()
        : widget.cards;
    final count = displayCards.length;
    if (count == 0) {
      return const SizedBox(
        height: 140,
        child: Center(
          child: Text(
            '🎴 Dealing cards...',
            style: TextStyle(
              color: GameColors.cream,
              fontSize: 12,
              letterSpacing: 1.2,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      );
    }

    // Responsive card dimensions
    final screenWidth = MediaQuery.of(context).size.width;
    const cardWidth = 72.0;
    const cardHeight = 108.0;

    // Calculate uniform horizontal step between cards
    final availableWidth = screenWidth - 36.0;
    double step = cardWidth + 6.0;
    if (count > 1) {
      final naturalWidth = (count - 1) * step + cardWidth;
      if (naturalWidth > availableWidth) {
        final computedStep = (availableWidth - cardWidth) / (count - 1);
        const minStep = 34.0;
        step = computedStep < minStep ? minStep : computedStep;
      }
    }
    final totalWidth = count > 1 ? (count - 1) * step + cardWidth : cardWidth;

    // Build card items with selected/drawn card painted last so it
    // stays on top of the fan.
    final cardWidgets = <Widget>[];

    final liftedIds = <String>{
      ?_effectiveSelectedCardId,
      ?widget.drawnCardId,
      ...widget.highlightedCardIds,
    };
    for (int i = 0; i < count; i++) {
      if (liftedIds.contains(displayCards[i].id)) {
        continue;
      }
      cardWidgets.add(
        _buildCardItem(
          card: displayCards[i],
          index: i,
          count: count,
          step: step,
          cardWidth: cardWidth,
          cardHeight: cardHeight,
          isSelected: false,
        ),
      );
    }

    for (int i = 0; i < count; i++) {
      if (!liftedIds.contains(displayCards[i].id)) continue;
      cardWidgets.add(
        _buildCardItem(
          card: displayCards[i],
          index: i,
          count: count,
          step: step,
          cardWidth: cardWidth,
          cardHeight: cardHeight,
          isSelected: true,
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Hand Info Header (Moved slightly up with generous bottom spacing)
        Padding(
          padding: const EdgeInsets.only(
            left: 24,
            right: 24,
            top: 2,
            bottom: 10,
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: GameColors.surfaceDark.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: widget.isMyTurn
                        ? GameColors.accentGold
                        : GameColors.surfaceBorder,
                    width: 1.4,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.style_rounded,
                      color: GameColors.accentGold,
                      size: 15,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'YOUR HAND ($count)',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Dot in the currently active color
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: GameColors.getColor(widget.activeColor),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.isMyTurn || widget.highlightedCardIds.isNotEmpty)
                Expanded(
                  child: Text(
                    widget.highlightedCardIds.isNotEmpty && !widget.isMyTurn
                        ? '⚡ TAP THE GLOWING CARD'
                        : widget.drawnCardId != null
                        ? (widget.drawnCardMustPlay
                              ? 'MUST PLAY DRAWN!'
                              : 'PLAY DRAWN OR PASS')
                        : 'YOUR TURN',
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: GameColors.accentGold,
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.4,
                    ),
                  ),
                ),
            ],
          ),
        ),

        // Fanned Card Container with Uniform Arc and Spacing
        SizedBox(
          height: 155,
          child: Center(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: SizedBox(
                width: totalWidth,
                height: 155,
                child: Stack(clipBehavior: Clip.none, children: cardWidgets),
              ),
            ),
          ),
        ),

        // FLICK TO PLAY button placed directly BELOW the hand cards
        AnimatedCrossFade(
          duration: const Duration(milliseconds: 200),
          crossFadeState: _effectiveSelectedCardId != null
              ? CrossFadeState.showFirst
              : CrossFadeState.showSecond,
          firstChild: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: GestureDetector(
              onTap: () {
                if (_effectiveSelectedCardId != null) {
                  final card = displayCards.firstWhere(
                    (c) => c.id == _effectiveSelectedCardId,
                  );
                  widget.onPlayCard(card);
                  _setSelected(null);
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 26,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      GameColors.redLight,
                      GameColors.red,
                      GameColors.redDark,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: GameColors.cream, width: 1.6),
                  boxShadow: [
                    BoxShadow(
                      color: GameColors.red.withValues(alpha: 0.55),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.arrow_upward_rounded,
                      size: 17,
                      color: Colors.white,
                    ),
                    SizedBox(width: 6),
                    Text(
                      'FLICK TO PLAY',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          secondChild: const SizedBox(height: 4),
        ),
      ],
    );
  }

  Widget _buildCardItem({
    required UnoCard card,
    required int index,
    required int count,
    required double step,
    required double cardWidth,
    required double cardHeight,
    required bool isSelected,
  }) {
    final isPlayable = _isCardPlayable(card);
    final leftPos = index * step;

    // Gentle parabolic curve
    final normalizedIndex = count > 1
        ? (index - (count - 1) / 2) / ((count - 1) / 2)
        : 0.0;
    final angle = normalizedIndex * (math.pi / 38);
    final verticalOffset = math.pow(normalizedIndex, 2) * 5.0;

    return Positioned(
      left: leftPos,
      top: 0,
      child: Transform(
        alignment: Alignment.bottomCenter,
        transform: Matrix4.identity()
          ..translateByDouble(0.0, verticalOffset, 0, 1)
          ..rotateZ(angle),
        child: TweenAnimationBuilder<double>(
          key: ValueKey(card.id),
          tween: Tween<double>(begin: 0.1, end: 1.0),
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutBack,
          builder: (context, scale, child) {
            return Transform.scale(scale: scale, child: child);
          },
          child: UnoCardWidget(
            card: card,
            isFaceDown: widget.isFaceDown,
            isPlayable: isPlayable,
            isSelected: isSelected,
            width: cardWidth,
            height: cardHeight,
            onTap: widget.isFaceDown ? null : () => _handleCardTap(card),
          ),
        ),
      ),
    );
  }
}
