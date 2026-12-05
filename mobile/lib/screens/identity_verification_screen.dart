import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

class IdentityVerificationScreen extends StatefulWidget {
  final Map<String, dynamic> profile;

  const IdentityVerificationScreen({super.key, required this.profile});

  @override
  State<IdentityVerificationScreen> createState() => _IdentityVerificationScreenState();
}

class _IdentityVerificationScreenState extends State<IdentityVerificationScreen> {
  final _phone = TextEditingController();
  final _address1 = TextEditingController();
  final _address2 = TextEditingController();
  final _city = TextEditingController();
  final _region = TextEditingController();
  final _postalCode = TextEditingController();
  final _documentNumber = TextEditingController();

  String _documentType = 'national_id';
  bool _accepted = false;
  bool _hideNumber = true;
  bool _saving = false;
  String? _error;

  String get _legalName => [
        widget.profile['legal_first_name'],
        widget.profile['legal_last_name'],
      ].whereType<String>().where((value) => value.trim().isNotEmpty).join(' ');

  String get _dateOfBirth => widget.profile['date_of_birth']?.toString().split('T').first ?? '';

  @override
  void initState() {
    super.initState();
    _phone.text = widget.profile['phone_e164'] as String? ?? '';
  }

  Future<void> _submit() async {
    final phone = _phone.text.trim();
    final documentNumber = _documentNumber.text.trim();
    if (_address1.text.trim().length < 3 ||
        _city.text.trim().length < 2 ||
        _region.text.trim().length < 2 ||
        !RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(phone) ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9 -]{3,38}[A-Za-z0-9]$').hasMatch(documentNumber) ||
        documentNumber.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').length < 5 ||
        !_accepted) {
      setState(() => _error = 'Complete the required fields and confirm the information is accurate.');
      return;
    }

    setState(() { _saving = true; _error = null; });
    try {
      await ApiClient.instance.post('/identity/submissions', {
        'address_line1': _address1.text.trim(),
        if (_address2.text.trim().isNotEmpty) 'address_line2': _address2.text.trim(),
        'city': _city.text.trim(),
        'region': _region.text.trim(),
        if (_postalCode.text.trim().isNotEmpty) 'postal_code': _postalCode.text.trim(),
        'phone_e164': phone,
        'document_type': _documentType,
        'document_number': documentNumber,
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
    _phone.dispose();
    _address1.dispose();
    _address2.dispose();
    _city.dispose();
    _region.dispose();
    _postalCode.dispose();
    _documentNumber.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: ZolaPalette.canvas,
        appBar: AppBar(title: const Text('Identity details')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 30),
              children: [
                const ZolaPageIntro(
                  eyebrow: 'Account verification',
                  title: 'Tell us about yourself',
                  subtitle: 'Complete this secure form for an authorised reviewer. You do not need to upload document images.',
                ),
                ZolaPanel(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Details already on your account', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 10),
                    _DetailRow(label: 'Legal name', value: _legalName.isEmpty ? 'Not provided' : _legalName),
                    const SizedBox(height: 7),
                    _DetailRow(label: 'Date of birth', value: _dateOfBirth.isEmpty ? 'Not provided' : _dateOfBirth),
                    const SizedBox(height: 7),
                    _DetailRow(label: 'Country', value: widget.profile['country_code'] as String? ?? 'Not provided'),
                  ]),
                ),
                const ZolaSectionHeading('Contact and home address'),
                ZolaPanel(
                  child: Column(children: [
                    TextField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Mobile number',
                        hintText: 'Include country code, for example +265…',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _address1,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(labelText: 'Address line 1'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _address2,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(labelText: 'Address line 2 (optional)'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _city,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(labelText: 'Town or city'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _region,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(labelText: 'District, region or state'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _postalCode,
                      textCapitalization: TextCapitalization.characters,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(labelText: 'Postal code (optional)'),
                    ),
                  ]),
                ),
                const ZolaSectionHeading('Identity number'),
                ZolaPanel(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    DropdownButtonFormField<String>(
                      value: _documentType,
                      decoration: const InputDecoration(labelText: 'Document type'),
                      items: const [
                        DropdownMenuItem(value: 'national_id', child: Text('National ID')),
                        DropdownMenuItem(value: 'passport', child: Text('Passport')),
                      ],
                      onChanged: _saving ? null : (value) {
                        if (value != null) setState(() => _documentType = value);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _documentNumber,
                      obscureText: _hideNumber,
                      textCapitalization: TextCapitalization.characters,
                      maxLength: 40,
                      decoration: InputDecoration(
                        labelText: _documentType == 'passport' ? 'Passport number' : 'National ID number',
                        suffixIcon: IconButton(
                          tooltip: _hideNumber ? 'Show number' : 'Hide number',
                          onPressed: () => setState(() => _hideNumber = !_hideNumber),
                          icon: Icon(_hideNumber ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'Enter the number carefully. Zola encrypts it for storage and removes the full number after a final review decision.',
                      style: TextStyle(color: ZolaPalette.muted, fontSize: 12, height: 1.45),
                    ),
                  ]),
                ),
                ZolaPanel(
                  color: const Color(0xFFF0F3EF),
                  child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.schedule_rounded, color: ZolaPalette.forest, size: 19),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Review target: about 2–3 minutes while reviewers are available. You will see the decision in your account. This form collects details only; no identity image is requested.',
                        style: TextStyle(color: ZolaPalette.ink, fontSize: 12, height: 1.45),
                      ),
                    ),
                  ]),
                ),
                CheckboxListTile(
                  value: _accepted,
                  onChanged: _saving ? null : (value) => setState(() => _accepted = value ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('I confirm these details are accurate and may be reviewed for my account.'),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 6),
                  ZolaPanel(
                    color: const Color(0xFFFFF0EC),
                    child: Text(_error!, style: const TextStyle(color: ZolaPalette.danger)),
                  ),
                ],
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: _saving ? null : _submit,
                  child: _saving
                      ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Submit for review'),
                ),
              ],
            ),
          ),
        ),
      );
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Row(
        children: [
          SizedBox(width: 112, child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
          Expanded(child: Text(value, style: Theme.of(context).textTheme.bodyMedium)),
        ],
      );
}