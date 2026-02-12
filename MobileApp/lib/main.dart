import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'screens/splash_screen.dart';

void main() {
  runApp(const MugsHotApp());
}

class MugsHotApp extends StatelessWidget {
  const MugsHotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MugsHot',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        primaryColor: const Color(0xFF66BB6A),
        scaffoldBackgroundColor: const Color(0xFFF1F8F4),
        colorScheme: ColorScheme.light(
          primary: const Color(0xFF66BB6A),
          secondary: const Color(0xFF81C784),
          surface: Colors.white,
          error: const Color(0xFFEF5350),
        ),
        textTheme: GoogleFonts.poppinsTextTheme(),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF66BB6A),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            elevation: 2,
          ),
        ),
        cardTheme: CardThemeData(
          elevation: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          color: Colors.white,
        ),
      ),
      home: const SplashScreen(),
    );
  }
}
