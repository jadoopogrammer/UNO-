import 'package:material_ui/material_ui.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/main.dart';
import 'package:uno_game/ui/screens/loading_screen.dart';
import 'package:uno_game/ui/screens/lobby_screen.dart';
import 'package:uno_game/ui/theme/royal_widgets.dart';

void main() {
  testWidgets('shows Grand Plaque loading screen, then fades into the lobby', (
    WidgetTester tester,
  ) async {
    // The game is portrait-only; test at a realistic phone size so
    // layout overflows would surface here.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // Pump the app widget directly rather than calling main(), which
    // also locks orientation and initializes/starts audio — neither
    // belongs in a widget test.
    await tester.pumpWidget(const UnoGameApp());

    // --- Grand Plaque loading screen is shown first. ---
    expect(find.byType(LoadingScreen), findsOneWidget);
    expect(find.text('ENTERING THE ROYAL TABLE...'), findsOneWidget);
    expect(
      find.text('Tip: Call UNO when you have one card left!'),
      findsOneWidget,
    );
    // The plaque title is composed, not a single 'UNO MASTER' string:
    // RoyalUnoTitle renders 'UNO' twice (shadow copy + gold-foil copy)
    // above a separate 'MASTER' line. Scope the finder to the title
    // widget because the crest logo's mini cards also contain 'UNO'.
    expect(
      find.descendant(
        of: find.byType(RoyalUnoTitle),
        matching: find.text('UNO'),
      ),
      findsNWidgets(2),
    );
    expect(find.text('MASTER'), findsOneWidget);

    // The lobby is not reachable yet.
    expect(find.byType(LobbyScreen), findsNothing);
    expect(find.text('START SOLO MATCH'), findsNothing);
    expect(find.text('HOST LOCAL GAME'), findsNothing);
    expect(find.text('JOIN LOCAL GAME'), findsNothing);

    // --- Let loading finish and hand over to the lobby. ---
    // Do NOT use pumpAndSettle() here: the loading screen runs a
    // repeating marquee-bulb animation and a periodic tip timer, so
    // frames never settle while it is on screen. Advance fake time
    // in bounded steps instead. (Tap-to-skip is not used because it
    // is guarded by a real Stopwatch, which fake test time does not
    // advance; the ~2.8s progress animation is fake-clock driven.)
    await tester.pump(const Duration(milliseconds: 2900));

    // The fade into the lobby takes 650ms; pump in bounded steps
    // until the lobby is built, with a hard cap so a broken handover
    // fails fast instead of hanging.
    var lobbyBuilt = false;
    for (var i = 0; i < 20 && !lobbyBuilt; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      lobbyBuilt = find.text('START SOLO MATCH').evaluate().isNotEmpty;
    }
    expect(
      lobbyBuilt,
      isTrue,
      reason: 'Lobby did not appear after the loading screen finished',
    );

    // Finish the fade so the loading route is disposed, cancelling
    // its periodic tip timer and repeating bulb animation.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // --- Lobby (home screen) is now showing. ---
    expect(find.byType(LoadingScreen), findsNothing);
    expect(find.text('ENTERING THE ROYAL TABLE...'), findsNothing);
    expect(find.byType(LobbyScreen), findsOneWidget);

    // Composed UNO / MASTER title, same structure as the plaque.
    expect(
      find.descendant(
        of: find.byType(RoyalUnoTitle),
        matching: find.text('UNO'),
      ),
      findsNWidgets(2),
    );
    expect(find.text('MASTER'), findsOneWidget);

    // The three ways to play, plus the rules entries.
    expect(find.text('START SOLO MATCH'), findsOneWidget);
    expect(find.text('HOST LOCAL GAME'), findsOneWidget);
    expect(find.text('JOIN LOCAL GAME'), findsOneWidget);
    expect(find.text('HOW TO PLAY'), findsOneWidget);
    expect(find.text('HOUSE RULES'), findsOneWidget);
  });
}
