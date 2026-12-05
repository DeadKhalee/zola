import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'core/api_client.dart';
import 'core/app_preferences.dart';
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
  await AppPreferences.instance.load();
  await Supabase.initialize(url: AppConfig.supabaseUrl, anonKey: AppConfig.supabaseAnonKey);
  runApp(const ZolaApp());
}

class ZolaApp extends StatelessWidget {
  const ZolaApp({super.key});
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: AppPreferences.instance,
        builder: (context, _) {
          final preferences = AppPreferences.instance;
          return MaterialApp(
            title: 'Zola',
            debugShowCheckedModeBanner: false,
            theme: buildZolaTheme(highContrast: preferences.highContrast),
            themeMode: ThemeMode.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(preferences.textScale)),
              child: child ?? const SizedBox.shrink(),
            ),
            home: const AuthGate(),
          );
        },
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

  Future<void> _signInAgain() async {
    await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<dynamic>(
        future: _me,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const Scaffold(body: Center(child: CircularProgressIndicator()));
          if (snap.hasError) {
            final sessionRejected = snap.error is ApiException &&
                (snap.error as ApiException).status == 401;
            return Scaffold(
              body: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(
                        sessionRejected
                            ? 'Your saved sign-in has expired. Sign in again to continue.'
                            : friendly(snap.error!),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      if (sessionRejected) ...[
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: _signInAgain,
                            child: const Text('Sign in again'),
                          ),
                        ),
                        TextButton(onPressed: _reload, child: const Text('Retry')),
                      ] else
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(onPressed: _reload, child: const Text('Retry')),
                        ),
                    ]),
                  ),
                ),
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
