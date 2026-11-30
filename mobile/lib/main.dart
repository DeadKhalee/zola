import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'core/api_client.dart';
import 'core/referral_link.dart';
import 'core/zola_theme.dart';
import 'screens/admin_preview_screen.dart';
import 'screens/auth_screen.dart';
import 'screens/home_shell.dart';
import 'screens/profile_screen.dart';
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (const bool.fromEnvironment('ADMIN_PREVIEW')) {
    runApp(const AdminPreviewApp());
    return;
  }
  await Supabase.initialize(url: AppConfig.supabaseUrl, anonKey: AppConfig.supabaseAnonKey);
  runApp(const ZolaApp());
}

class ZolaApp extends StatelessWidget {
  const ZolaApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Zola',
        debugShowCheckedModeBanner: false,
        theme: buildZolaTheme(),
        themeMode: ThemeMode.light,
        home: const AuthGate(),
      );
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) => StreamBuilder<AuthState>(
        stream: Supabase.instance.client.auth.onAuthStateChange,
        builder: (context, _) {
          final referralCode = referralCodeFromUri();
          return Supabase.instance.client.auth.currentSession == null
              ? AuthScreen(referralCode: referralCode)
              : ProfileGate(referralCode: referralCode);
        },
      );
}

class ProfileGate extends StatefulWidget {
  final String? referralCode;
  const ProfileGate({super.key, this.referralCode});
  @override
  State<ProfileGate> createState() => _ProfileGateState();
}

class _ProfileGateState extends State<ProfileGate> {
  late Future<dynamic> _me = ApiClient.instance.get('/me');
  void _reload() => setState(() { _me = ApiClient.instance.get('/me'); });

  @override
  Widget build(BuildContext context) => FutureBuilder<dynamic>(
        future: _me,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const Scaffold(body: Center(child: CircularProgressIndicator()));
          if (snap.hasError) {
            return Scaffold(
              body: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(friendly(snap.error!)),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _reload, child: const Text('Retry')),
                ]),
              ),
            );
          }
          final profile = (snap.data as Map)['profile'];
          final metadataCode = normalizeReferralCode(
            Supabase.instance.client.auth.currentUser?.userMetadata?['referral_code'],
          );
          return profile == null
              ? ProfileScreen(onDone: _reload, initialReferralCode: widget.referralCode ?? metadataCode)
              : const HomeShell();
        },
      );
}
