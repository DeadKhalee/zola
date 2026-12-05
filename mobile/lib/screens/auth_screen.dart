import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

class AuthScreen extends StatefulWidget {
  final String? referralCode;
  const AuthScreen({super.key, this.referralCode});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _signUp = false, _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _signUp = widget.referralCode != null;
  }

  Future<void> _submit() async {
    setState(() { _busy = true; _message = null; });
    try {
      final auth = Supabase.instance.client.auth;
      if (_signUp) {
        await auth.signUp(
          email: _email.text.trim(),
          password: _password.text,
          data: widget.referralCode == null ? null : {'referral_code': widget.referralCode},
        );
        _message = widget.referralCode == null
            ? 'Check your email to verify your address, then sign in.'
            : 'Check your email to verify your address. Your invite will be attached during account setup.';
        _signUp = false;
      } else {
        await auth.signInWithPassword(email: _email.text.trim(), password: _password.text);
      }
    } on AuthException catch (e) {
      _message = e.message;
    } catch (_) {
      _message = 'Something went wrong. Please try again.';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _continueWithOAuth(OAuthProvider provider, String providerName) async {
    setState(() { _busy = true; _message = null; });
    try {
      var callback = Uri.base;
      if (widget.referralCode != null && widget.referralCode!.isNotEmpty) {
        callback = callback.replace(queryParameters: {
          ...callback.queryParameters,
          'ref': widget.referralCode!,
        });
      }
      final started = await Supabase.instance.client.auth.signInWithOAuth(
        provider,
        redirectTo: kIsWeb ? callback.toString() : null,
        authScreenLaunchMode: LaunchMode.platformDefault,
      );
      if (!started) _message = 'Could not open $providerName sign-in. Please try again or use email.';
    } on AuthException catch (e) {
      _message = e.message;
    } catch (_) {
      _message = 'Could not connect to $providerName. Please try again.';
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _socialButton(String name, String mark, Color markColor, OAuthProvider provider) =>
      SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          onPressed: _busy ? null : () => _continueWithOAuth(provider, name),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 15),
            side: const BorderSide(color: ZolaPalette.line),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          child: Row(children: [
            SizedBox(
              width: 30,
              child: Text(mark, textAlign: TextAlign.center,
                  style: TextStyle(color: markColor, fontSize: 19, fontWeight: FontWeight.w800)),
            ),
            Expanded(
              child: Text('Continue with $name',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: ZolaPalette.ink, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 30),
          ]),
        ),
      );

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(24, 30, 24, 28),
                children: [
                  Center(
                    child: Column(children: [
                      Container(
                        width: 62,
                        height: 62,
                        decoration: BoxDecoration(color: ZolaPalette.forest, borderRadius: BorderRadius.circular(21)),
                        child: const Icon(Icons.spa_rounded, color: ZolaPalette.brass, size: 31),
                      ),
                      const SizedBox(height: 14),
                      const Text('Zola', style: TextStyle(color: ZolaPalette.forest, fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -1)),
                      const SizedBox(height: 5),
                      const Text('REAL TASKS. VERIFIED REWARDS.', style: TextStyle(color: ZolaPalette.brass, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.5)),
                    ]),
                  ),
                  const SizedBox(height: 24),
                  ZolaPanel(
                    padding: const EdgeInsets.all(22),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(_signUp ? 'Create your account' : 'Welcome back', style: Theme.of(context).textTheme.headlineMedium),
                      const SizedBox(height: 6),
                      Text(
                        _signUp ? 'Join campaigns and earn when your work is verified.' : 'Sign in to continue to your Zola workspace.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 22),
                      _socialButton('Google', 'G', const Color(0xFF4285F4), OAuthProvider.google),
                      const SizedBox(height: 8),
                      _socialButton('Facebook', 'f', const Color(0xFF1877F2), OAuthProvider.facebook),
                      const SizedBox(height: 8),
                      _socialButton('Apple', 'A', Colors.black, OAuthProvider.apple),
                      const SizedBox(height: 16),
                      Row(children: [
                        const Expanded(child: Divider(color: ZolaPalette.line)),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text('OR CONTINUE WITH EMAIL',
                              style: Theme.of(context).textTheme.labelSmall?.copyWith(letterSpacing: 1.0)),
                        ),
                        const Expanded(child: Divider(color: ZolaPalette.line)),
                      ]),
                      const SizedBox(height: 16),
                      if (widget.referralCode != null && _signUp) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(13)),
                          child: const Text('You opened an invitation. The referral code will be attached during account setup.',
                              style: TextStyle(color: ZolaPalette.forest, fontSize: 12, height: 1.4)),
                        ),
                        const SizedBox(height: 14),
                      ],
                      TextField(
                        controller: _email,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        decoration: const InputDecoration(labelText: 'Email address', prefixIcon: Icon(Icons.mail_outline_rounded)),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _password,
                        obscureText: true,
                        autofillHints: const [AutofillHints.password],
                        decoration: const InputDecoration(labelText: 'Password', prefixIcon: Icon(Icons.lock_outline_rounded)),
                      ),
                      if (_message != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(13)),
                          child: Text(_message!, style: const TextStyle(color: ZolaPalette.forest, fontSize: 12, height: 1.4)),
                        ),
                      ],
                      const SizedBox(height: 18),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: _busy
                            ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2, color: ZolaPalette.surface))
                            : Text(_signUp ? 'Create account' : 'Sign in'),
                      ),
                      const SizedBox(height: 6),
                      Center(
                        child: TextButton(
                          onPressed: _busy ? null : () => setState(() { _signUp = !_signUp; _message = null; }),
                          child: Text(_signUp ? 'I already have an account' : 'Create an account'),
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 16),
                  const ZolaPanel(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Row(children: [
                      Icon(Icons.verified_user_outlined, color: ZolaPalette.forest, size: 19),
                      SizedBox(width: 10),
                      Expanded(child: Text('Rewards are based on verified tasks and campaign budgets.', style: TextStyle(color: ZolaPalette.muted, fontSize: 11, height: 1.4))),
                    ]),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
