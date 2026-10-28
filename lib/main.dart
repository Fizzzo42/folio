import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'src/appearance.dart';
import 'src/shell.dart';
import 'src/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FolioApp());
}

class FolioApp extends StatelessWidget {
  const FolioApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const ProviderScope(child: FolioRoot());
  }
}

class FolioRoot extends ConsumerWidget {
  const FolioRoot({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    return MaterialApp(
      title: 'Folio',
      debugShowCheckedModeBanner: false,
      theme: folioTheme(brightness: Brightness.light),
      darkTheme: folioTheme(brightness: Brightness.dark),
      themeMode: mode,
      home: const FolioShell(),
    );
  }
}
