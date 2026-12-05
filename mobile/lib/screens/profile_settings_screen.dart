import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

class ProfileSettingsScreen extends StatefulWidget {
  const ProfileSettingsScreen({super.key});

  @override
  State<ProfileSettingsScreen> createState() => _ProfileSettingsScreenState();
}

class _ProfileSettingsScreenState extends State<ProfileSettingsScreen> {
  final _displayName = TextEditingController();
  final _phone = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _legalName = '';
  String _dateOfBirth = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await ApiClient.instance.get('/me') as Map<String, dynamic>;
      final profile = data['profile'] as Map<String, dynamic>? ?? {};
      _displayName.text = profile['display_name'] as String? ?? '';
      _phone.text = profile['phone_e164'] as String? ?? '';
      _legalName = [
        profile['legal_first_name'],
        profile['legal_last_name'],
      ].whereType<String>().where((value) => value.trim().isNotEmpty).join(' ');
      _dateOfBirth = profile['date_of_birth']?.toString() ?? '';
    } catch (e) {
      _error = friendly(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final displayName = _displayName.text.trim();
    final phone = _phone.text.trim();
    if (displayName.isEmpty) {
      setState(() => _error = 'Add a display name to continue.');
      return;
    }
    if (phone.isNotEmpty && !RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(phone)) {
      setState(() => _error = 'Enter the phone number with its country code, such as +265…');
      return;
    }

    setState(() { _saving = true; _error = null; });
    try {
      await ApiClient.instance.patch('/me/profile', {
        'display_name': displayName,
        'phone_e164': phone.isEmpty ? null : phone,
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = friendly(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _displayName.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: ZolaPalette.canvas,
        appBar: AppBar(title: const Text('Edit profile')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 30),
                children: [
                  const ZolaPageIntro(
                    eyebrow: 'Your account',
                    title: 'Profile details',
                    subtitle: 'Choose the name people see and keep your contact number up to date.',
                  ),
                  ZolaPanel(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      TextField(
                        controller: _displayName,
                        textCapitalization: TextCapitalization.words,
                        maxLength: 60,
                        decoration: const InputDecoration(
                          labelText: 'Display name',
                          helperText: 'This is shown around Zola. It can differ from your legal name.',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _phone,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(
                          labelText: 'Mobile number',
                          hintText: 'Include country code, for example +265…',
                        ),
                      ),
                    ]),
                  ),
                  const ZolaSectionHeading('Legal identity'),
                  ZolaPanel(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(_legalName.isEmpty ? 'No legal name on file' : _legalName,
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        _dateOfBirth.isEmpty ? 'Date of birth not set' : 'Date of birth · $_dateOfBirth',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'For your protection, changes to legal names and date of birth go through an account correction review.',
                        style: TextStyle(color: ZolaPalette.muted, fontSize: 12, height: 1.45),
                      ),
                    ]),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    ZolaPanel(
                      color: const Color(0xFFFFF0EC),
                      child: Text(_error!, style: const TextStyle(color: ZolaPalette.danger)),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Save changes'),
                  ),
                ],
              ),
      );
}