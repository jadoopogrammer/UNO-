import 'dart:async';
import 'dart:developer' as developer;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'audio/audio_manager.dart';
import 'ui/screens/loading_screen.dart';
import 'ui/theme/game_colors.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Translucent system overlay over the burgundy velvet
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: GameColors.burgundyEdge,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  // Show the Grand Plaque loading screen immediately; orientation lock and
  // audio initialization (player setup, SFX/BGM synthesis, settings load)
  // must not block the first frame.
  runApp(const UnoGameApp());

  // Strictly enforce Portrait Mode for ergonomic one-handed mobile play
  unawaited(
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp])
        .catchError((Object e, StackTrace stack) {
          developer.log(
            'Failed to lock portrait orientation',
            name: 'main',
            level: 900,
            error: e,
            stackTrace: stack,
          );
        }),
  );

  // Initialize audio & start soft ambient background music in the
  // background. AudioManager.init() logs and swallows its own failures
  // (a later init() call retries); this catch is a safety net so nothing
  // here can surface as an unhandled async error.
  unawaited(
    () async {
      await AudioManager().init();
      await AudioManager().startBgm();
    }().catchError((Object e, StackTrace stack) {
      developer.log(
        'Audio initialization failed',
        name: 'main',
        level: 1000,
        error: e,
        stackTrace: stack,
      );
    }),
  );
}

class UnoGameApp extends StatelessWidget {
  const UnoGameApp({super.key});

  @override
  Widget build(BuildContext context) {
    final rounded = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );

    return MaterialApp(
      title: 'UNO Master',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        scaffoldBackgroundColor: GameColors.background,
        colorScheme: const ColorScheme.dark(
          primary: GameColors.gold,
          onPrimary: GameColors.ink,
          secondary: GameColors.burgundy,
          onSecondary: GameColors.cream,
          tertiary: GameColors.accentGold,
          onTertiary: GameColors.ink,
          surface: GameColors.surfaceDark,
          onSurface: GameColors.cream,
          error: GameColors.red,
          onError: Colors.white,
        ),
        // Royal Casino Luxe type: serif display headings in cream/gold,
        // clean sans body. No font asset is bundled, so 'serif' resolves
        // to the platform serif.
        textTheme: const TextTheme(
          displaySmall: TextStyle(
            fontFamily: GameColors.serif,
            color: GameColors.goldLight,
            fontSize: 34,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.2,
          ),
          headlineSmall: TextStyle(
            fontFamily: GameColors.serif,
            color: GameColors.goldLight,
            fontSize: 22,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.6,
          ),
          titleLarge: TextStyle(
            color: GameColors.cream,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
          titleMedium: TextStyle(
            color: GameColors.cream,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
          bodyLarge: TextStyle(color: GameColors.cream, fontSize: 15),
          bodyMedium: TextStyle(color: Color(0xFFE5CFA0), fontSize: 13.5),
          bodySmall: TextStyle(color: Color(0xFFC9B083), fontSize: 12),
          labelLarge: TextStyle(
            color: GameColors.cream,
            fontSize: 14,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
          ),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: true,
          titleTextStyle: TextStyle(
            fontFamily: GameColors.serif,
            color: GameColors.goldLight,
            fontSize: 16,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.1,
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: GameColors.green,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 52),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            shape: rounded,
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.6,
            ),
            elevation: 4,
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: GameColors.red,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 52),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            shape: rounded,
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.6,
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: GameColors.cream,
            minimumSize: const Size(0, 50),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
            side: const BorderSide(color: GameColors.gold, width: 1.3),
            shape: rounded,
            textStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: GameColors.accentGold,
            textStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: GameColors.surfaceElevated,
          hintStyle: const TextStyle(color: Color(0xFFC9B083)),
          labelStyle: const TextStyle(color: Colors.white70),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: GameColors.surfaceBorder),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(
              color: GameColors.accentGold,
              width: 1.8,
            ),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: GameColors.red),
          ),
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: GameColors.surfaceDark,
          surfaceTintColor: Colors.transparent,
          elevation: 12,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: GameColors.gold, width: 1.4),
          ),
          titleTextStyle: const TextStyle(
            color: GameColors.cream,
            fontSize: 18,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.8,
          ),
          contentTextStyle: const TextStyle(
            color: Color(0xFFE5CFA0),
            fontSize: 14,
            height: 1.4,
          ),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: GameColors.surfaceDark,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
        ),
        cardTheme: CardThemeData(
          color: GameColors.surfaceDark,
          surfaceTintColor: Colors.transparent,
          elevation: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: GameColors.surfaceBorder),
          ),
        ),
        chipTheme: ChipThemeData(
          backgroundColor: GameColors.surfaceElevated,
          selectedColor: GameColors.burgundy,
          labelStyle: const TextStyle(
            color: GameColors.cream,
            fontWeight: FontWeight.w700,
          ),
          side: const BorderSide(color: GameColors.surfaceBorder),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        sliderTheme: const SliderThemeData(
          activeTrackColor: GameColors.accentGold,
          inactiveTrackColor: GameColors.surfaceElevated,
          thumbColor: GameColors.cream,
          overlayColor: Color(0x33D9A92F),
          valueIndicatorColor: GameColors.accentGold,
          valueIndicatorTextStyle: TextStyle(
            color: GameColors.ink,
            fontWeight: FontWeight.w800,
          ),
        ),
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? Colors.white
                : Colors.white70,
          ),
          trackColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? GameColors.gold
                : GameColors.surfaceElevated,
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: GameColors.surfaceElevated,
          contentTextStyle: const TextStyle(
            color: GameColors.cream,
            fontWeight: FontWeight.w600,
          ),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        progressIndicatorTheme: const ProgressIndicatorThemeData(
          color: GameColors.accentGold,
          linearTrackColor: GameColors.surfaceElevated,
        ),
        dividerTheme: const DividerThemeData(
          color: GameColors.surfaceBorder,
          thickness: 1,
          space: 1,
        ),
        listTileTheme: const ListTileThemeData(
          iconColor: GameColors.accentGold,
          textColor: Colors.white,
        ),
      ),
      // Grand Plaque loading screen first, then it fades into the lobby.
      home: const LoadingScreen(),
    );
  }
}
