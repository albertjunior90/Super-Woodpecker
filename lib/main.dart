import 'package:flutter/material.dart';

import 'routing/app_routes.dart';
import 'state/app_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController();
  if (controller.hasCompileTimeCloudConfig) {
    await controller.initCloud();
  }
  runApp(SuperWoodpeckerApp(controller: controller));
}

class SuperWoodpeckerApp extends StatefulWidget {
  const SuperWoodpeckerApp({super.key, this.controller, this.initialRoute});

  final AppController? controller;
  final String? initialRoute;

  @override
  State<SuperWoodpeckerApp> createState() => _SuperWoodpeckerAppState();
}

class _SuperWoodpeckerAppState extends State<SuperWoodpeckerApp> {
  late final AppController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? AppController();
    if (!_controller.isInitialized) {
      _controller.init();
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Super Woodpecker',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF161512),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1B78D0),
          brightness: Brightness.dark,
          surface: const Color(0xFF262421),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF201E1A),
          elevation: 0,
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF262421),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      initialRoute: widget.initialRoute ?? AppRoutes.home,
      onGenerateRoute: (settings) => buildAppRoute(settings, _controller),
    );
  }
}
