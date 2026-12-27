import 'package:material_ui/material_ui.dart';

import 'features/workspace/workspace_page.dart';

class SplitScreenPlayerApp extends StatelessWidget {
  const SplitScreenPlayerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SplitScreenPlayer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF3B82F6),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0E1117),
      ),
      home: const WorkspacePage(),
    );
  }
}
