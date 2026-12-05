import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/api_client.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';
import '../core/referral_link.dart';
import 'country_picker.dart';

/// Country selection, legal details and consent for a new participant.
class ProfileScreen extends StatefulWidget {
  final VoidCallback onDone;
  final String? initialReferralCode;
  const ProfileScreen({super.key, required this.onDone, this.initialReferralCode});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Map<String, dynamic>? _country;
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _displayName = TextEditingController();
  final _phone = TextEditingController();
  final _referralCode = TextEditingController();
  DateTime? _dob;
  bool _terms = false;
  bool _privacy = false;
  bool _busy = false;
  bool _resendingEmail = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _referralCode.text = normalizeReferralCode(widget.initialReferralCode) ?? '';
    final metadata = Supabase.instance.client.auth.currentUser?.userMetadata ?? const <String, dynamic>{};
    final fullName = _metadataText(metadata, ['full_name', 'name', 'display_name']) ?? '';
    final nameParts = fullName.trim().split(RegExp(r'\s+')).where((part) => part.isNotEmpty).toList();
    _first.text = _metadataText(metadata, ['given_name', 'first_name']) ??
        (nameParts.isEmpty ? '' : nameParts.first);
    _last.text = _metadataText(metadata, ['family_name', 'last_name']) ??
        (nameParts.length < 2 ? '' : nameParts.skip(1).join(' '));
    _displayName.text = _metadataText(metadata, ['preferred_username', 'display_name', 'full_name', 'name']) ?? '';
  }

  String? _metadataText(Map<String, dynamic> metadata, List<String> keys) {
    for (final key in keys) {
      final value = metadata[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  Future<void> _pickCountry() async {
    final country = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(builder: (_) => const CountryPicker()),
    );
    if (country != null && mounted) setState(() => _country = country);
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

  Future<void> _save() async {
    if (_country == null || _dob == null || !_terms || !_privacy ||
        _first.text.trim().isEmpty || _last.text.trim().isEmpty) {
      setState(() => _error = 'Complete the required details and accept both notices to continue.');
      return;
    }

    final capabilities = _country!['capabilities'] as Map<String, dynamic>? ?? {};
    if (capabilities['registration'] != true) {
      setState(() => _error = 'Registration is not open in this country yet. Choose an available country to continue.');
      return;
    }

    final cutoff = _adultCutoff();
    if (_dob!.isAfter(cutoff)) {
      setState(() => _error = 'You must be at least 18 years old to create an account.');
      return;
    }

    final phone = _phone.text.trim();
    if (phone.isNotEmpty && !RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(phone)) {
      setState(() => _error = 'Enter a valid phone number with its country code, such as +265…');
      return;
    }

    setState(() { _busy = true; _error = null; });
    try {
      await ApiClient.instance.post('/onboarding/profile', {
        'country_code': _country!['country_code'],
        'legal_first_name': _first.text.trim(),
        'legal_last_name': _last.text.trim(),
        'display_name': _displayName.text.trim().isEmpty ? _first.text.trim() : _displayName.text.trim(),
        'date_of_birth': _dob!.toIso8601String().substring(0, 10),
        if (phone.isNotEmpty) 'phone_e164': phone,
        if (_referralCode.text.trim().isNotEmpty) 'referral_code': _referralCode.text.trim().toUpperCase(),
        'consents': [
          {'document_type': 'terms', 'version': '1'},
          {'document_type': 'privacy', 'version': '1'},
        ],
      });
      widget.onDone();
    } catch (e) {
      _error = friendly(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  DateTime _adultCutoff() {
    final today = DateTime.now();
    return DateTime(today.year - 18, today.month, today.day);
  }

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _displayName.dispose();
    _phone.dispose();
    _referralCode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentUser = Supabase.instance.client.auth.currentUser;
    final email = currentUser?.email ?? '';
    final emailVerified = currentUser?.emailConfirmedAt != null;
    final registrationEnabled = _country == null ||
        ((_country!['capabilities'] as Map<String, dynamic>?)?['registration'] == true);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Account setup'),
        actions: [
          TextButton(onPressed: () => Supabase.instance.client.auth.signOut(), child: const Text('Sign out')),
          const SizedBox(width: 8),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 30),
            children: [
              const _OnboardingProgress(),
              const ZolaPageIntro(
                eyebrow: 'Welcome to Zola',
                title: 'Set up your account',
                subtitle: 'Add your legal details and choose how your name appears in Zola.',
              ),
              if (email.isNotEmpty) ...[
                ZolaPanel(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Row(children: [
                    const Icon(Icons.mark_email_read_outlined, color: ZolaPalette.forest, size: 20),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Your sign-in email', style: TextStyle(color: ZolaPalette.muted, fontSize: 11)),
                      const SizedBox(height: 3),
                      Text(email, style: Theme.of(context).textTheme.titleMedium),
                      if (!emailVerified)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: _resendingEmail ? null : _resendConfirmation,
                            style: TextButton.styleFrom(padding: const EdgeInsets.only(left: 0, top: 4, bottom: 0), minimumSize: const Size(0, 30)),
                            child: Text(_resendingEmail ? 'Sending…' : 'Didn’t get the email? Resend'),
                          ),
                        ),
                    ])),
                    ZolaStatusPill(label: emailVerified ? 'Verified' : 'Check email', positive: emailVerified),
                  ]),
                ),
                const SizedBox(height: 12),
              ],
              ZolaPanel(
                padding: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
                  leading: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(color: ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(14)),
                    child: const Icon(Icons.public_rounded, color: ZolaPalette.forest),
                  ),
                  title: Text(_country == null ? 'Choose your country' : _country!['name'] as String,
                      style: Theme.of(context).textTheme.titleMedium),
                  subtitle: Text(_country == null
                      ? 'Choose where you currently live.'
                      : 'Registration is open · ' + (_country!['country_code'] as String)),
                  trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 15, color: ZolaPalette.muted),
                  onTap: _pickCountry,
                ),
              ),
              const ZolaSectionHeading('Personal details', detail: 'Use your legal details'),
              ZolaPanel(
                child: Column(children: [
                  TextField(
                    controller: _first,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(labelText: 'Legal first name'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _last,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(labelText: 'Legal last name'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _displayName,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Display name',
                      helperText: 'This is the name other members see. You can change it later.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    textInputAction: TextInputAction.done,
                    decoration: const InputDecoration(
                      labelText: 'Mobile number (optional)',
                      hintText: 'Include country code, for example +265…',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _referralCode,
                    textCapitalization: TextCapitalization.characters,
                    maxLength: 16,
                    decoration: const InputDecoration(
                      labelText: 'Referral code (optional)',
                      helperText: 'Enter the code shared by the person who invited you.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () async {
                      final date = await showDatePicker(
                        context: context,
                        initialDate: _dob ?? DateTime(1998),
                        firstDate: DateTime(1920),
                        lastDate: _adultCutoff(),
                        helpText: 'Choose your date of birth',
                      );
                      if (date != null) setState(() { _dob = date; _error = null; });
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
                      decoration: BoxDecoration(
                        color: ZolaPalette.surface,
                        border: Border.all(color: ZolaPalette.line),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(children: [
                        const Icon(Icons.calendar_month_outlined, color: ZolaPalette.forest, size: 20),
                        const SizedBox(width: 11),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('Date of birth', style: TextStyle(color: ZolaPalette.muted, fontSize: 11)),
                          const SizedBox(height: 3),
                          Text(
                            _dob == null ? 'Select date' : _dob!.toIso8601String().substring(0, 10),
                            style: const TextStyle(color: ZolaPalette.ink, fontSize: 14, fontWeight: FontWeight.w600),
                          ),
                        ])),
                        const Icon(Icons.chevron_right_rounded, color: ZolaPalette.muted),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('You must be at least 18 years old.', style: TextStyle(color: ZolaPalette.muted, fontSize: 11)),
                  ),
                ]),
              ),
              const ZolaSectionHeading('Your agreements'),
              ZolaPanel(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                child: Column(children: [
                  CheckboxListTile(
                    value: _terms,
                    onChanged: (value) => setState(() => _terms = value ?? false),
                    title: const Text('I accept the Terms of Use'),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                  ),
                  const Divider(height: 1),
                  CheckboxListTile(
                    value: _privacy,
                    onChanged: (value) => setState(() => _privacy = value ?? false),
                    title: const Text('I have read the Privacy Notice'),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                  ),
                ]),
              ),
              ZolaPanel(
                color: const Color(0xFFF0F3EF),
                child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.lock_outline_rounded, color: ZolaPalette.forest, size: 18),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Your details are used for eligibility, identity checks and payout compliance. Zola never asks for an account deposit to unlock rewards.',
                      style: TextStyle(color: ZolaPalette.ink, fontSize: 12, height: 1.45),
                    ),
                  ),
                ]),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                ZolaPanel(
                  color: const Color(0xFFFFF0EC),
                  child: Row(children: [
                    const Icon(Icons.error_outline_rounded, color: ZolaPalette.danger),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_error!, style: const TextStyle(color: ZolaPalette.danger, fontSize: 12))),
                  ]),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton(
                onPressed: _busy || !registrationEnabled ? null : _save,
                child: _busy
                    ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2, color: ZolaPalette.surface))
                    : const Text('Save and continue'),
              ),
              const SizedBox(height: 10),
              const Center(
                child: Text('Identity verification is the next step.', style: TextStyle(color: ZolaPalette.muted, fontSize: 11)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OnboardingProgress extends StatelessWidget {
  const _OnboardingProgress();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: ZolaPalette.forest,
          borderRadius: BorderRadius.circular(19),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            Icon(Icons.circle, color: ZolaPalette.brass, size: 8),
            SizedBox(width: 8),
            Text('STEP 1 OF 3', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.3)),
            Spacer(),
            Text('Account  ·  Identity  ·  Explore', style: TextStyle(color: Color(0xCCFFFFFF), fontSize: 10)),
          ]),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: const LinearProgressIndicator(
              value: .34,
              minHeight: 4,
              backgroundColor: Color(0x4DFFFFFF),
              valueColor: AlwaysStoppedAnimation<Color>(ZolaPalette.brass),
            ),
          ),
        ]),
      );
}



