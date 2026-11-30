import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/api_client.dart';
import '../core/money.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';
import '../core/referral_link.dart';

class ReferralsScreen extends StatefulWidget {
  const ReferralsScreen({super.key});

  @override
  State<ReferralsScreen> createState() => _ReferralsScreenState();
}

class _ReferralsScreenState extends State<ReferralsScreen> {
  late Future<Map<String, dynamic>> _future = _load();

  Future<Map<String, dynamic>> _load() async =>
      await ApiClient.instance.get('/me/referrals') as Map<String, dynamic>;

  Future<void> _refresh() async {
    final next = _load();
    setState(() { _future = next; });
    try {
      await next;
    } catch (_) {
      // The page renders the error state.
    }
  }

  Future<void> _copyText(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Copied to clipboard.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        color: ZolaPalette.forest,
        onRefresh: _refresh,
        child: FutureBuilder<Map<String, dynamic>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return ListView(children: const [
                SizedBox(height: 280, child: Center(child: CircularProgressIndicator())),
              ]);
            }
            if (snap.hasError) {
              return ListView(padding: const EdgeInsets.fromLTRB(22, 0, 22, 28), children: [
                const ZolaPageIntro(eyebrow: 'Invite someone', title: 'Referrals', subtitle: 'Your referral details could not load.'),
                ZolaEmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'We could not load referrals',
                  detail: friendly(snap.error!),
                  action: OutlinedButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh), label: const Text('Try again')),
                ),
              ]);
            }

            final data = snap.data!;
            final program = (data['program'] as Map).cast<String, dynamic>();
            final summary = (data['summary'] as Map).cast<String, dynamic>();
            final rows = data['referrals'] as List;
            final enabled = program['enabled'] == true;
            final code = data['referral_code'] as String?;
            final inviteLink = code == null ? null : referralInviteLink(code);
            final earned = (summary['earned_by_currency'] as List?) ?? const [];
            final percent = ((program['commission_bps'] as num?)?.toDouble() ?? 0) / 100;

            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 30),
              children: [
                const ZolaPageIntro(
                  eyebrow: 'Share with someone',
                  title: 'Referrals',
                  subtitle: 'Your invite is linked to a real membership purchase, not just an account signup.',
                ),
                if (enabled && code != null)
                  ZolaPanel(
                    color: ZolaPalette.forest,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('YOUR INVITE CODE', style: TextStyle(color: Color(0xBFFFFFFF), fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                      const SizedBox(height: 9),
                      Row(children: [
                        Expanded(child: SelectableText(code, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 2))),
                        IconButton.filledTonal(
                          onPressed: () => _copyText(code),
                          tooltip: 'Copy invite code',
                          icon: const Icon(Icons.copy_rounded),
                        ),
                      ]),
                      const SizedBox(height: 8),
                      const Text('Share this link. It opens account setup with your referral already attached.', style: TextStyle(color: Colors.white, fontSize: 12, height: 1.45)),
                      if (inviteLink != null) ...[
                        const SizedBox(height: 12),
                        SelectableText(inviteLink, maxLines: 2, style: const TextStyle(color: Colors.white, fontSize: 11, height: 1.4)),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: () => _copyText(inviteLink),
                          icon: const Icon(Icons.link_rounded),
                          label: const Text('Copy invite link'),
                          style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Color(0x80FFFFFF))),
                        ),
                      ],
                    ]),
                  )
                else
                  ZolaPanel(
                    color: ZolaPalette.brassSoft,
                    child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.info_outline_rounded, color: ZolaPalette.forest, size: 20),
                      SizedBox(width: 10),
                      Expanded(child: Text(
                        'The referral program is not enabled for your country yet. Your referral code will appear when the program is approved and available.',
                        style: TextStyle(color: ZolaPalette.ink, fontSize: 12, height: 1.45),
                      )),
                    ]),
                  ),
                if (enabled) ...[
                  ZolaPanel(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Earn ${percent.toStringAsFixed(0)}% once', style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 7),
                      const Text(
                        'A referral reward is recorded only after the person you invited makes their first membership payment and the payment provider confirms it has settled. Signups alone do not earn a reward. One direct referral level applies.',
                        style: TextStyle(color: ZolaPalette.muted, fontSize: 12, height: 1.5),
                      ),
                    ]),
                  ),
                  ZolaSectionHeading('Your activity'),
                  Row(children: [
                    Expanded(child: _MetricCard(label: 'Invited', value: '${summary['referred_count'] ?? 0}')),
                    const SizedBox(width: 10),
                    Expanded(child: _MetricCard(label: 'First payment settled', value: '${summary['qualified_count'] ?? 0}')),
                  ]),
                  if (earned.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    ZolaPanel(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Referral rewards credited', style: Theme.of(context).textTheme.titleSmall),
                        const SizedBox(height: 8),
                        for (final item in earned)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(Money.fromJson(item).format(), style: const TextStyle(color: ZolaPalette.forest, fontWeight: FontWeight.w800)),
                          ),
                      ]),
                    ),
                  ],
                  const ZolaSectionHeading('Invites'),
                  if (rows.isEmpty)
                    const ZolaEmptyState(
                      icon: Icons.group_add_outlined,
                      title: 'No referrals yet',
                      detail: 'When someone uses your code during account setup, their progress will appear here without exposing their personal details.',
                    ),
                  for (final item in rows) _ReferralRow(item: (item as Map).cast<String, dynamic>()),
                ],
              ],
            );
          },
        ),
      );
}

class _MetricCard extends StatelessWidget {
  final String label;
  final String value;
  const _MetricCard({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => ZolaPanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: ZolaPalette.forest, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(label, style: const TextStyle(color: ZolaPalette.muted, fontSize: 11)),
        ]),
      );
}

class _ReferralRow extends StatelessWidget {
  final Map<String, dynamic> item;
  const _ReferralRow({required this.item});

  @override
  Widget build(BuildContext context) {
    final rewarded = item['status'] == 'rewarded';
    final amount = item['amount_minor'] == null ? null : Money.fromJson(item);
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: ZolaPanel(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: Icon(rewarded ? Icons.verified_outlined : Icons.hourglass_bottom_rounded,
              color: rewarded ? ZolaPalette.forest : ZolaPalette.muted),
          title: Text(rewarded ? 'Membership payment settled' : 'Waiting for first membership payment',
              style: Theme.of(context).textTheme.titleSmall),
          subtitle: Text(rewarded ? 'Your one-time referral reward is credited.' : 'No reward is credited for signup alone.'),
          trailing: amount == null
              ? null
              : Text(amount.format(), style: const TextStyle(color: ZolaPalette.forest, fontWeight: FontWeight.w800)),
        ),
      ),
    );
  }
}