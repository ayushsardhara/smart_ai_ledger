import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_core/firebase_core.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/auth_provider.dart';
import 'features/auth/login_screen.dart';
import 'features/dashboard/dashboard_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  // Gracefully initialize Firebase to prevent crashing if config is missing
  try {
    await Firebase.initializeApp();
    debugPrint("Firebase initialized successfully.");
  } catch (e) {
    debugPrint("Firebase initialization failed/skipped: $e. Running in local sandbox mode.");
  }

  runApp(
    const ProviderScope(
      child: MyApp(),
    ),
  );
}

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authNotifierProvider);

    return MaterialApp(
      title: 'Vyapaar AI Ledger',
      theme: AppTheme.darkTheme,
      debugShowCheckedModeBanner: false,
      home: authState.isInitializing
          ? const Scaffold(
              body: Center(
                child: CircularProgressIndicator(
                  color: AppTheme.accentCyan,
                ),
              ),
            )
          : (authState.isAuthenticated 
              ? const DashboardScreen() 
              : const LoginScreen()),
    );
  }
}
