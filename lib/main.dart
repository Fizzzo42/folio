import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
    return ProviderScope(
      child: MaterialApp(
        title: 'Folio',
        debugShowCheckedModeBanner: false,
        theme: folioTheme(brightness: Brightness.light),
        darkTheme: folioTheme(brightness: Brightness.dark),
        home: const FolioShell(),
      ),
    );
  }
}
