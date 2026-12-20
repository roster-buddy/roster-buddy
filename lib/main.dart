import 'core/formatters/roster_date_format.dart';
import 'core/widgets/roster_navigation.dart';
import 'core/services/roster_theme_preference.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'features/authentication/password_reset_screen.dart';
import 'features/authentication/session_startup.dart';
import 'supabase_config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final recoveryLink = takePasswordRecoveryLink();

  await Supabase.initialize(
    url: SupabaseConfig.url,
    publishableKey: SupabaseConfig.publishableKey,
    authOptions: FlutterAuthClientOptions(
      detectSessionInUri: recoveryLink == null,
    ),
  );

  await RosterThemePreference.load();
  runApp(RosterBuddyApp(recoveryLink: recoveryLink));
}

class RosterBuddyApp extends StatefulWidget {
  const RosterBuddyApp({super.key, this.recoveryLink});

  final Uri? recoveryLink;

  @override
  State<RosterBuddyApp> createState() => _RosterBuddyAppState();
}

class _RosterBuddyAppState extends State<RosterBuddyApp> {
  final _navigation = RosterNavigationController();

  @override
  void dispose() {
    _navigation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: RosterThemePreference.mode,
      builder: (context, selectedMode, _) => MaterialApp(
        title: 'Roster Buddy',
        navigatorObservers: [_navigation.observer],
        builder: (context, child) => RosterNavigationHost(
          controller: _navigation, child: child!,
        ),
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [RosterDateLocalizationsDelegate()],
        themeMode: selectedMode,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1769AA)),
          scaffoldBackgroundColor: const Color(0xFFF4F7FA),
        ),
        darkTheme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF62B7F6),
            brightness: Brightness.dark,
            surface: const Color(0xFF121D2B),
          ),
          scaffoldBackgroundColor: const Color(0xFF09131F),
          cardTheme: const CardThemeData(
            color: Color(0xFF182637),
          ),
          textTheme: const TextTheme(
            bodyLarge: TextStyle(color: Color(0xFFE7EDF5)),
            bodyMedium: TextStyle(color: Color(0xFFD5DFEA)),
            bodySmall: TextStyle(color: Color(0xFFB8C8D8)),
            titleLarge: TextStyle(color: Color(0xFFF4F7FC)),
            titleMedium: TextStyle(color: Color(0xFFF4F7FC)),
            titleSmall: TextStyle(color: Color(0xFFE7EDF5)),
          ),
          inputDecorationTheme: const InputDecorationTheme(
            filled: true,
            fillColor: Color(0xFF182637),
            labelStyle: TextStyle(color: Color(0xFFD5DFEA)),
            hintStyle: TextStyle(color: Color(0xFFB8C8D8)),
          ),
          dividerColor: const Color(0xFF405165),
          listTileTheme: const ListTileThemeData(
            textColor: Color(0xFFE7EDF5),
            iconColor: Color(0xFF9DCEFA),
          ),
          iconTheme: const IconThemeData(color: Color(0xFFD5DFEA)),
          dialogTheme: const DialogThemeData(
            backgroundColor: Color(0xFF182637),
            titleTextStyle: TextStyle(
              color: Color(0xFFF4F7FC),
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
            contentTextStyle: TextStyle(color: Color(0xFFD5DFEA)),
          ),
          bottomSheetTheme: const BottomSheetThemeData(
            backgroundColor: Color(0xFF171D23),
            modalBackgroundColor: Color(0xFF171D23),
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: const Color(0xFF286DB3),
            ),
          ),
          elevatedButtonTheme: ElevatedButtonThemeData(
            style: ElevatedButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: const Color(0xFF286DB3),
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF9DCEFA),
            ),
          ),
          appBarTheme: const AppBarTheme(
            backgroundColor: Color(0xFF101C2B),
            foregroundColor: Colors.white,
          ),
          bottomNavigationBarTheme: const BottomNavigationBarThemeData(
            backgroundColor: Color(0xFF101C2B),
            selectedItemColor: Color(0xFF67BFFF),
            unselectedItemColor: Color(0xFFB5C2D1),
          ),
        ),
        home: widget.recoveryLink == null
            ? const SessionStartup()
            : PasswordResetScreen(recoveryLink: widget.recoveryLink),
      ),
    );
  }
}
