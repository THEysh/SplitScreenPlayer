import 'package:material_ui/material_ui.dart';

import 'features/workspace/workspace_page.dart';

class SplitScreenPlayerApp extends StatelessWidget {
  const SplitScreenPlayerApp({super.key});

  @override
  Widget build(BuildContext context) {
    const surfaceBase = Color(0xFF0B0E14);
    const surfaceElevated = Color(0xFF121722);
    const accentBlue = Color(0xFF3B82F6);

    final colorScheme = const ColorScheme.dark(
      primary: accentBlue,
      onPrimary: Colors.white,
      primaryContainer: Color(0xFF1D3557),
      onPrimaryContainer: Color(0xFFDBEAFE),
      secondary: Color(0xFF60A5FA),
      onSecondary: Color(0xFF0B0E14),
      secondaryContainer: Color(0xFF1E293B),
      onSecondaryContainer: Color(0xFFE2E8F0),
      surface: surfaceElevated,
      onSurface: Color(0xFFE5E7EB),
      outline: Color(0xFF283142),
    );

    return MaterialApp(
      title: 'SplitScreenPlayer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: colorScheme,
        scaffoldBackgroundColor: surfaceBase,
        dividerColor: const Color(0xFF222A38),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: accentBlue,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFFD1D5DB),
            side: const BorderSide(color: Color(0xFF334155)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ),
      home: const WorkspacePage(),
    );
  }
}
