import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/api_client.dart';
import '../core/app_preferences.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';
import 'activity_screen.dart';
import 'settings_screen.dart';
import 'profile_settings_screen.dart';
import 'identity_verification_screen.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  late Future<_AccountData> _future = _load();
  bool _startingIdentity = false;
  bool _resendingEmail = false;

  Future<_AccountData> _load() async {
    final values = await Future.wait([
      ApiClient.instance.get('/me'),
      ApiClient.instance.get('/me/eligibility'),
    ]);
    return _AccountData(values[0] as Map<String, dynamic>, values[1] as Map<String, dynamic>);
  }

  Future<void> _refresh() async {
    final next = _load();
    setState(() { _future = next; });
    try {
      await next;
    } catch (_) {
      // The page renders the error state; refresh should still complete.
    }
  }

  Future<void> _resendConfirmation() async {
    final email = Supabase.instance.client.auth.currentUser?.email;
    if (email == null || email.isEmpty) return;
    setState(() => _resendingEmail = true);
    try {
      await Supabase.instance.client.auth.resend(type: OtpType.signup, email: email);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('A new confirmation link has been sent. Check your inbox.')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendly(e))));
    } finally {
      if (mounted) setState(() => _resendingEmail = false);
    }
  }

  Future<void> _editProfile() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const ProfileSettingsScreen()),
    );
    if (changed == true) await _refresh();
  }

  Future<void> _startIdentityCheck(Map<String, dynamic> profile) async {
    setState(() => _startingIdentity = true);
    try {
      final submitted = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => IdentityVerificationScreen(profile: profile)),
      );
      if (submitted == true) await _refresh();
    } finally {
      if (mounted) setState(() => _startingIdentity = false);
    }
  }

  Future<void> _requestData(String type) async {
    if (type == 'deletion') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Request account deletion?'),
          content: const Text(
            'This sends a request to our support team. It does not immediately delete your account. Some financial and compliance records may need to be retained by law.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continue')),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    try {
      final result = await ApiClient.instance.post('/me/data-requests', {'type': type}) as Map<String, dynamic>;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.check_circle_outline_rounded, color: ZolaPalette.success, size: 30),
          title: const Text('Request received'),
          content: Text(result['note'] as String? ?? 'Our team has received your request.'),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendly(e))));
    }
  }

  Future<void> _signOut() async {
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendly(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_AccountData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done && !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError || !snapshot.hasData) {
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 28),
            children: [
              const ZolaPageIntro(
                eyebrow: 'Your details',
                title: 'Account',
                subtitle: 'Manage your profile, identity status and privacy requests.',
              ),
              ZolaEmptyState(
                icon: Icons.cloud_off_outlined,
                title: 'Account details are unavailable',
                detail: friendly(snapshot.error ?? Exception('Please try again.')),
                action: OutlinedButton.icon(
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Try again'),
                ),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _signOut,
                icon: const Icon(Icons.logout_rounded),
                label: const Text('Sign out and sign in again'),
              ),
            ],
          );
        }

        final data = snapshot.data!;
        final copy = AppPreferences.instance;
        final profile = data.me['profile'] as Map<String, dynamic>? ?? {};
        final kyc = data.eligibility['kyc'] as Map<String, dynamic>? ?? {};
        final actions = data.eligibility['actions'] as Map<String, dynamic>? ?? {};
        final taskGate = actions['tasks'] as Map<String, dynamic>? ?? {};
        final status = kyc['status'] as String? ?? 'not_started';
        final currentUser = Supabase.instance.client.auth.currentUser;
        final email = currentUser?.email ?? (data.me['email'] as String? ?? '');
        final displayName = (profile['display_name'] as String?)?.trim();
        final name = displayName == null || displayName.isEmpty ? 'Zola participant' : displayName;
        final country = profile['country_code'] as String? ?? '';
        final emailVerified = Supabase.instance.client.auth.currentUser?.emailConfirmedAt != null ||
            taskGate['code'] != 'EMAIL_UNVERIFIED';
        final accountState = profile['account_state'] as String? ?? 'active';

        return RefreshIndicator(
          color: ZolaPalette.forest,
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 30),
            children: [
              const ZolaPageIntro(
                eyebrow: 'Your details',
                title: 'Account',
                subtitle: 'Your identity, security and privacy settings in one place.',
              ),
              _ProfileCard(name: name, email: email, country: country),
              _AccountAction(icon: Icons.edit_outlined, title: 'Edit profile', detail: 'Update your display name and mobile number.', onTap: () => _editProfile()),
              const ZolaSectionHeading('Account status'),
              ZolaPanel(
                padding: EdgeInsets.zero,
                child: Column(children: [
                  _StatusRow(
                    icon: Icons.mark_email_read_outlined,
                    title: 'Email address',
                    detail: email.isEmpty ? 'No email address found' : (emailVerified ? email : 'Confirm ' + email),
                    status: emailVerified ? 'Verified' : 'Action needed',
                    positive: emailVerified,
                    onAction: emailVerified || email.isEmpty ? null : _resendingEmail ? null : _resendConfirmation,
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  _StatusRow(
                    icon: Icons.public_rounded,
                    title: 'Country',
                    detail: country.isEmpty ? 'Not set' : 'Registered market · $country',
                    status: country.isEmpty ? 'Incomplete' : 'On file',
                    positive: country.isNotEmpty,
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  _StatusRow(
                    icon: Icons.lock_outline_rounded,
                    title: 'Account standing',
                    detail: accountState == 'active' ? 'Your account is active.' : 'Some account features may be limited.',
                    status: _pretty(accountState),
                    positive: accountState == 'active',
                  ),
                ]),
              ),
              const ZolaSectionHeading('Identity verification'),
              _IdentityCard(
                status: status,
                reason: kyc['reason'] as String?,
                verificationAvailable: kyc['verification_available'] == true,
                busy: _startingIdentity,
                onStart: () => _startIdentityCheck(profile),
              ),
              ZolaSectionHeading(copy.text('Activity & preferences', 'Zochitika ndi zokonda')),
              ZolaPanel(
                padding: EdgeInsets.zero,
                child: Column(children: [
                  _AccountAction(
                    icon: Icons.timeline_rounded,
                    title: copy.text('Activity timeline', 'Mbiri ya zochitika'),
                    detail: copy.text('Review task, reward, payout and membership updates.', 'Onani zosintha za ntchito, mphotho, ndalama zotuluka ndi umembala.'),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ActivityScreen())),
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  _AccountAction(
                    icon: Icons.tune_rounded,
                    title: copy.text('Language & accessibility', 'Chiyankhulo ndi kupezeka'),
                    detail: copy.text('Choose language, text size and contrast.', 'Sankhani chiyankhulo, kukula kwa mawu ndi kusiyanitsa mitundu.'),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
                  ),
                ]),
              ),
              const ZolaSectionHeading('Privacy and data'),
              ZolaPanel(
                padding: EdgeInsets.zero,
                child: Column(children: [
                  _AccountAction(
                    icon: Icons.download_outlined,
                    title: 'Request a data export',
                    detail: 'Ask us for a copy of your account information.',
                    onTap: () => _requestData('export'),
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  _AccountAction(
                    icon: Icons.edit_note_rounded,
                    title: 'Request a data correction',
                    detail: 'Ask our team to review an incorrect detail.',
                    onTap: () => _requestData('correction'),
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  _AccountAction(
                    icon: Icons.delete_outline_rounded,
                    title: 'Request account deletion',
                    detail: 'Some records may need to be retained by law.',
                    onTap: () => _requestData('deletion'),
                  ),
                ]),
              ),
              const SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: _signOut,
                icon: const Icon(Icons.logout_rounded),
                label: const Text('Sign out'),
              ),
              const SizedBox(height: 14),
              const Center(
                child: Text('Zola · Secure account access', style: TextStyle(color: ZolaPalette.muted, fontSize: 11)),
              ),
            ],
          ),
        );
      },
    );
  }

  String _pretty(String value) => value.replaceAll('_', ' ').replaceFirstMapped(
        RegExp(r'^[a-z]'),
        (match) => match.group(0)!.toUpperCase(),
      );
}

class _AccountData {
  final Map<String, dynamic> me;
  final Map<String, dynamic> eligibility;
  const _AccountData(this.me, this.eligibility);
}

class _ProfileCard extends StatelessWidget {
  final String name;
  final String email;
  final String country;

  const _ProfileCard({required this.name, required this.email, required this.country});

  @override
  Widget build(BuildContext context) {
    final initial = name.isEmpty ? 'Z' : name.substring(0, 1).toUpperCase();
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [ZolaPalette.forest, ZolaPalette.forestSoft],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(23),
        boxShadow: const [BoxShadow(color: Color(0x24173B32), blurRadius: 24, offset: Offset(0, 10))],
      ),
      child: Row(children: [
        Container(
          width: 58,
          height: 58,
          decoration: BoxDecoration(
            color: ZolaPalette.brass,
            borderRadius: BorderRadius.circular(19),
            border: Border.all(color: Colors.white.withOpacity(.34), width: 1.5),
          ),
          child: Center(
            child: Text(initial, style: const TextStyle(color: ZolaPalette.forest, fontSize: 24, fontWeight: FontWeight.w800)),
          ),
        ),
        const SizedBox(width: 15),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(email, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xD9FFFFFF), fontSize: 12)),
        ])),
        if (country.isNotEmpty) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(color: Colors.white.withOpacity(.12), borderRadius: BorderRadius.circular(30)),
            child: Text(country, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
          ),
        ],
      ]),
    );
  }
}

class _StatusRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;
  final String status;
  final bool positive;
  final VoidCallback? onAction;

  const _StatusRow({
    required this.icon,
    required this.title,
    required this.detail,
    required this.status,
    required this.positive,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 15),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(13)),
            child: Icon(icon, color: ZolaPalette.forest, size: 19),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 3),
            Text(detail, style: Theme.of(context).textTheme.bodyMedium),
          ])),
          const SizedBox(width: 8),
          if (onAction != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
              child: const Text('Resend'),
            )
          else
            ZolaStatusPill(label: status, positive: positive),
        ]),
      );
}
class _IdentityCard extends StatelessWidget {
  final String status;
  final String? reason;
  final bool verificationAvailable;
  final bool busy;
  final VoidCallback onStart;

  const _IdentityCard({
    required this.status,
    required this.reason,
    required this.verificationAvailable,
    required this.busy,
    required this.onStart,
  });

  bool get _canStart => verificationAvailable && const {'not_started', 'more_information', 'rejected', 'expired'}.contains(status);

  String get _message {
    if (!verificationAvailable && status != 'approved') {
      return 'The identity details form is not available right now. Please try again later.';
    }
    switch (status) {
      case 'approved':
        return 'Your submitted details have been approved by a reviewer. Features still depend on what is available in your country.';
      case 'pending':
        return 'Your details are in the review queue. The target is about 2–3 minutes while a reviewer is available.';
      case 'more_information':
        return 'A reviewer needs an update. Open the form to correct and resubmit your details.';
      case 'rejected':
        return (reason == null || reason!.isEmpty)
            ? 'Your details were not approved. Review the note below, update the form and submit again.'
            : reason!;
      case 'expired':
        return 'Your previous identity review has expired. Submit updated details to continue.';
      case 'restricted':
      case 'escalated':
        return 'Your case needs a specialist review. Contact support if you need an update.';
      default:
        return 'Submit your contact and identity details for an authorised reviewer. You do not need to upload an ID image.';
    }
  }

  String get _buttonLabel {
    if (status == 'more_information') return 'Update identity details';
    if (status == 'rejected' || status == 'expired') return 'Submit updated details';
    return 'Submit identity details';
  }

  @override
  Widget build(BuildContext context) {
    final approved = status == 'approved';
    final attention = status == 'rejected' || status == 'more_information' || status == 'expired';
    return ZolaPanel(
      padding: const EdgeInsets.all(19),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: approved ? const Color(0xFFE5F0E9) : ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(15)),
            child: Icon(approved ? Icons.verified_user_rounded : Icons.shield_outlined,
                color: approved ? ZolaPalette.success : ZolaPalette.forest),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text('Identity check', style: Theme.of(context).textTheme.titleLarge)),
          ZolaStatusPill(label: _pretty(status), positive: approved),
        ]),
        const SizedBox(height: 12),
        Text(_message, style: Theme.of(context).textTheme.bodyMedium),
        if (status != 'approved' && verificationAvailable) ...[
          const SizedBox(height: 13),
          const Text(
            'You will enter your National ID or passport number in the secure form. No identity image is uploaded.',
            style: TextStyle(color: ZolaPalette.muted, fontSize: 12, height: 1.4),
          ),
        ],
        if (_canStart) ...[
          const SizedBox(height: 17),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: busy ? null : onStart,
              icon: busy
                  ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2, color: ZolaPalette.surface))
                  : const Icon(Icons.arrow_forward_rounded, size: 18),
              label: Text(busy ? 'Opening identity form…' : _buttonLabel),
            ),
          ),
        ] else if (attention) ...[
          const SizedBox(height: 14),
          const Text('Please review the status above.', style: TextStyle(color: ZolaPalette.muted, fontSize: 12)),
        ],
        if (status != 'approved') ...[
          const SizedBox(height: 13),
          const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.lock_outline_rounded, size: 15, color: ZolaPalette.muted),
            SizedBox(width: 7),
            Expanded(
              child: Text(
                'Never send identity numbers or documents through chat or email.',
                style: TextStyle(color: ZolaPalette.muted, fontSize: 11, height: 1.35),
              ),
            ),
          ]),
        ],
      ]),
    );
  }
}

String _pretty(String value) => value.replaceAll('_', ' ').replaceFirstMapped(
      RegExp(r'^[a-z]'),
      (match) => match.group(0)!.toUpperCase(),
    );

class _AccountAction extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onTap;

  const _AccountAction({
    required this.icon,
    required this.title,
    required this.detail,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: Icon(icon, color: ZolaPalette.forest),
        title: Text(title, style: Theme.of(context).textTheme.titleMedium),
        subtitle: Padding(padding: const EdgeInsets.only(top: 3), child: Text(detail)),
        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: ZolaPalette.muted),
        onTap: onTap,
      );
}
