import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/api_client.dart';
import '../core/app_preferences.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

/// A short account-readiness guide. Membership is not a setup requirement.
class GettingStartedChecklist extends StatefulWidget {
  final VoidCallback onOpenAccount;
  final VoidCallback onOpenRewards;

  const GettingStartedChecklist({super.key, required this.onOpenAccount, required this.onOpenRewards});

  @override
  State<GettingStartedChecklist> createState() => _GettingStartedChecklistState();
}

class _GettingStartedChecklistState extends State<GettingStartedChecklist> {
  late Future<_SetupStatus> _future = _load();
  bool _expanded = true;

  Future<_SetupStatus> _load() async {
    final values = await Future.wait<dynamic>([
      ApiClient.instance.get('/me'),
      ApiClient.instance.get('/me/eligibility'),
      ApiClient.instance.get('/me/payout-destinations').catchError((_) => <dynamic>[]),
    ]);
    final me = values[0] as Map<String, dynamic>;
    final eligibility = values[1] as Map<String, dynamic>;
    final profile = me['profile'] as Map<String, dynamic>?;
    final taskGate = ((eligibility['actions'] as Map?)?['tasks'] as Map?)?.cast<String, dynamic>() ?? {};
    final kyc = (eligibility['kyc'] as Map?)?.cast<String, dynamic>() ?? {};
    final user = Supabase.instance.client.auth.currentUser;
    final emailVerified = user?.emailConfirmedAt != null || taskGate['code'] != 'EMAIL_UNVERIFIED';
    final destinations = values[2] as List;
    return _SetupStatus(
      profileReady: profile != null && (profile['country_code'] as String? ?? '').isNotEmpty,
      emailVerified: emailVerified,
      identityApproved: kyc['status'] == 'approved',
      tasksAllowed: taskGate['allowed'] == true,
      hasPayoutMethod: destinations.isNotEmpty,
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_SetupStatus>(
        future: _future,
        builder: (context, snapshot) {
          final status = snapshot.data;
          final copy = AppPreferences.instance;
          final ready = status?.tasksAllowed == true;
          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: ZolaPanel(
              padding: EdgeInsets.zero,
              child: Column(children: [
                ListTile(
                  leading: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(color: ready ? const Color(0xFFE6F0E9) : ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(14)),
                    child: Icon(ready ? Icons.check_circle_outline_rounded : Icons.flag_outlined, color: ZolaPalette.forest),
                  ),
                  title: Text(copy.text('Getting started', 'Yambani pano'), style: Theme.of(context).textTheme.titleMedium),
                  subtitle: Text(snapshot.hasError
                      ? copy.text('Check your account setup and try again.', 'Onani makonzedwe a akaunti yanu ndipo yesaninso.')
                      : ready
                          ? copy.text('Your account can access tasks available in your market.', 'Akaunti yanu ingathe kupeza ntchito zomwe zilipo m’dziko lanu.')
                          : copy.text('A few checks help protect your account and unlock available tasks.', 'Zinthu zingapo zimathandiza kuteteza akaunti yanu ndi kutsegula ntchito zomwe zilipo.')),
                  trailing: IconButton(
                    tooltip: _expanded ? 'Hide setup checklist' : 'Show setup checklist',
                    onPressed: () => setState(() => _expanded = !_expanded),
                    icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
                  ),
                ),
                if (_expanded && snapshot.connectionState == ConnectionState.waiting)
                  const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
                if (_expanded && snapshot.hasError)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                    child: OutlinedButton.icon(
                      onPressed: () => setState(() => _future = _load()),
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(copy.text('Refresh checklist', 'Konzanso mndandanda')),
                    ),
                  ),
                if (_expanded && status != null) ...[
                  const Divider(height: 1, indent: 18, endIndent: 18),
                  _ChecklistRow(title: copy.text('Profile and country', 'Mbiri ndi dziko'), complete: status.profileReady, onTap: widget.onOpenAccount),
                  _ChecklistRow(title: copy.text('Email confirmed', 'Imelo yatsimikiziridwa'), complete: status.emailVerified, onTap: widget.onOpenAccount),
                  _ChecklistRow(title: copy.text('Identity verified for task access', 'Chizindikiritso chatsimikiziridwa'), complete: status.identityApproved, onTap: widget.onOpenAccount),
                  _ChecklistRow(
                    title: copy.text('Withdrawal method (optional until payout)', 'Njira yolandirira ndalama (mukakonzeka kuchotsa)'),
                    complete: status.hasPayoutMethod,
                    optional: true,
                    onTap: widget.onOpenRewards,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 3, 18, 16),
                    child: Text(
                      copy.text('Task access also depends on market availability and account checks. Membership is optional.', 'Kupeza ntchito kumadaliranso kupezeka kwa msika ndi kuunika kwa akaunti. Umembala ndi wosankha.'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ]),
            ),
          );
        },
      );
}

class _SetupStatus {
  final bool profileReady;
  final bool emailVerified;
  final bool identityApproved;
  final bool tasksAllowed;
  final bool hasPayoutMethod;

  const _SetupStatus({required this.profileReady, required this.emailVerified, required this.identityApproved, required this.tasksAllowed, required this.hasPayoutMethod});
}

class _ChecklistRow extends StatelessWidget {
  final String title;
  final bool complete;
  final bool optional;
  final VoidCallback onTap;

  const _ChecklistRow({required this.title, required this.complete, required this.onTap, this.optional = false});

  @override
  Widget build(BuildContext context) => ListTile(
        dense: true,
        onTap: onTap,
        leading: Icon(complete ? Icons.check_circle_rounded : optional ? Icons.circle_outlined : Icons.radio_button_unchecked_rounded,
            color: complete ? ZolaPalette.success : ZolaPalette.muted, size: 20),
        title: Text(title, style: Theme.of(context).textTheme.bodyMedium),
        trailing: const Icon(Icons.chevron_right_rounded, size: 20),
      );
}
