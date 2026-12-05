import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/money.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';
import 'payout_screen.dart';

/// Balance and history come from the ledger via the API. Never mixes currencies.
class RewardsScreen extends StatefulWidget {
  const RewardsScreen({super.key});
  @override
  State<RewardsScreen> createState() => _RewardsScreenState();
}

class _RewardsScreenState extends State<RewardsScreen> {
  late Future<List<dynamic>> _future = _load();

  Future<List<dynamic>> _load() async => [
        await ApiClient.instance.get('/me/rewards'),
        await ApiClient.instance.get('/me/rewards/ledger'),
        await ApiClient.instance.get('/me/payouts'),
      ];

  Future<void> _refresh() async {
    final next = _load();
    setState(() {
      _future = next;
    });
    try {
      await next;
    } catch (_) {
      // The page renders the error state.
    }
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        color: ZolaPalette.forest,
        onRefresh: _refresh,
        child: FutureBuilder<List<dynamic>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return ListView(children: const [
                SizedBox(height: 280, child: Center(child: CircularProgressIndicator())),
              ]);
            }
            if (snap.hasError) {
              return ListView(padding: const EdgeInsets.fromLTRB(22, 0, 22, 28), children: [
                const ZolaPageIntro(eyebrow: 'Your money', title: 'Rewards', subtitle: 'A clear record of verified earnings and payouts.'),
                ZolaEmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'Your rewards could not load',
                  detail: friendly(snap.error!),
                  action: OutlinedButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh), label: const Text('Try again')),
                ),
              ]);
            }

            final rewards = snap.data![0] as Map<String, dynamic>;
            final entries = (snap.data![1]['entries'] as List);
            final payouts = snap.data![2] as List;
            final available = Money.fromJson(rewards['available']);
            final payoutMinimum = rewards['payout_minimum'] as Map<String, dynamic>?;
            final minimum = payoutMinimum == null ? null : Money.fromJson(payoutMinimum);
            final rankName = payoutMinimum?['rank_name'] as String?;
            final rankPercent = (payoutMinimum?['rank_percent'] as num?)?.toInt();
            final progress = (rewards['payout_progress'] as Map?)?.cast<String, dynamic>();

            return ListView(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 30),
              children: [
                const ZolaPageIntro(
                  eyebrow: 'Your earnings',
                  title: 'Rewards',
                  subtitle: 'Task rewards follow verification; referral rewards follow settled membership payments. Each balance stays in its original currency.',
                ),
                _BalanceCard(
                  available: available,
                  minimum: minimum,
                  rankName: rankName,
                  rankPercent: rankPercent,
                  onWithdraw: () => Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => PayoutScreen(available: available, minimum: minimum)))
                      .then((_) => _refresh()),
                ),
                if (progress != null) _PayoutProgressCard(progress: progress),
                const ZolaSectionHeading('Transaction processing'),
                const ZolaPayoutHoursNotice(),
                const ZolaSectionHeading('Payouts'),
                if (payouts.isEmpty)
                  const ZolaEmptyState(
                    icon: Icons.account_balance_outlined,
                    title: 'No payouts yet',
                    detail: 'When you request a withdrawal, its status and reference will appear here.',
                  ),
                for (final payout in payouts) _PayoutCard(payout: payout as Map<String, dynamic>),
                const ZolaSectionHeading('Reward activity'),
                if (entries.isEmpty)
                  const ZolaEmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'Your history starts here',
                    detail: 'Verified task rewards, settled referral commissions, and payout updates will be recorded here.',
                  ),
                for (final entry in entries) _LedgerEntry(entry: entry as Map<String, dynamic>, label: _label(entry)),
              ],
            );
          },
        ),
      );

  String _label(Map<String, dynamic> entry) => switch (entry['type']) {
        'reward_award' => 'Task reward',
        'referral_commission' => 'Referral commission',
        'payout_reserve' => 'Payout requested',
        'payout_failed' => 'Payout failed — returned to balance',
        'payout_settled' => 'Payout completed',
        _ => 'Account adjustment',
      };
}

class _PayoutProgressCard extends StatelessWidget {
  final Map<String, dynamic> progress;
  const _PayoutProgressCard({required this.progress});

  @override
  Widget build(BuildContext context) {
    final currency = progress['currency'] as String;
    final weeklyTarget = (progress['weekly_target_minor'] as num).toInt();
    final weeklyActual = (progress['last_7_days_minor'] as num).toInt();
    final fortnightTarget = (progress['two_week_target_minor'] as num).toInt();
    final fortnightActual = (progress['last_14_days_minor'] as num).toInt();

    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 18),
      child: ZolaPanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Progress toward payout minimum', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 5),
          const Text(
            'Rolling progress based on credited rewards in your payout currency. These are planning markers, not promised earnings; task supply, verification, and campaign budgets affect actual rewards.',
            style: TextStyle(color: ZolaPalette.muted, fontSize: 11, height: 1.45),
          ),
          const SizedBox(height: 15),
          _ProgressTarget(
            label: 'Last 7 days · weekly marker',
            actual: weeklyActual,
            target: weeklyTarget,
            currency: currency,
          ),
          const SizedBox(height: 14),
          _ProgressTarget(
            label: 'Last 14 days · payout marker',
            actual: fortnightActual,
            target: fortnightTarget,
            currency: currency,
          ),
        ]),
      ),
    );
  }
}

class _ProgressTarget extends StatelessWidget {
  final String label;
  final int actual;
  final int target;
  final String currency;
  const _ProgressTarget({required this.label, required this.actual, required this.target, required this.currency});

  @override
  Widget build(BuildContext context) {
    final ratio = target <= 0 ? 0.0 : (actual / target).clamp(0.0, 1.0).toDouble();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(label, style: Theme.of(context).textTheme.bodyMedium)),
        Text(Money(target, currency).format(), style: const TextStyle(color: ZolaPalette.forest, fontSize: 11, fontWeight: FontWeight.w800)),
      ]),
      const SizedBox(height: 7),
      ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: LinearProgressIndicator(
          value: ratio,
          minHeight: 7,
          backgroundColor: ZolaPalette.brassSoft,
          color: ZolaPalette.forest,
        ),
      ),
      const SizedBox(height: 5),
      Text(Money(actual, currency).format() + ' credited in this period',
          style: const TextStyle(color: ZolaPalette.muted, fontSize: 11)),
    ]);
  }
}

class _BalanceCard extends StatelessWidget {
  final Money available;
  final Money? minimum;
  final String? rankName;
  final int? rankPercent;
  final VoidCallback onWithdraw;
  const _BalanceCard({required this.available, required this.minimum, required this.rankName, required this.rankPercent, required this.onWithdraw});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(23),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: const LinearGradient(
            colors: [ZolaPalette.forest, ZolaPalette.forestSoft],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          boxShadow: const [BoxShadow(color: Color(0x26173B32), blurRadius: 24, offset: Offset(0, 10))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.account_balance_wallet_outlined, color: ZolaPalette.brass, size: 18),
            const SizedBox(width: 8),
            const Text('AVAILABLE BALANCE', style: TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.3)),
          ]),
          const SizedBox(height: 17),
          Text(available.format(), style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -1)),
          const SizedBox(height: 5),
          Text(minimum == null ? 'Payout threshold depends on your market.' : 'Minimum payout ' + minimum!.format(),
              style: const TextStyle(color: Colors.white70, fontSize: 12)),
          if (minimum != null) ...[
            const SizedBox(height: 5),
            Text(
              rankName == null
                  ? 'The payout provider’s market minimum applies.'
                  : 'Based on ' + rankName! + ': ' + (rankPercent ?? 75).toString() + '% of the tier price, subject to the provider minimum.',
              style: const TextStyle(color: Colors.white70, fontSize: 11, height: 1.35),
            ),
          ],
          const SizedBox(height: 19),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: ZolaPalette.brass,
                foregroundColor: ZolaPalette.forest,
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: onWithdraw,
              icon: const Icon(Icons.arrow_outward_rounded, size: 18),
              label: const Text('Review withdrawal'),
            ),
          ),
          const SizedBox(height: 10),
          const Text('Fees and the amount you receive are shown before you confirm.',
              style: TextStyle(color: Colors.white70, fontSize: 11, height: 1.4)),
        ]),
      );
}

class _PayoutCard extends StatelessWidget {
  final Map<String, dynamic> payout;
  const _PayoutCard({required this.payout});

  @override
  Widget build(BuildContext context) {
    final reference = (payout['reference'] ?? '').toString();
    final shortReference = reference.length > 8 ? reference.substring(0, 8) : reference;
    final state = (payout['state'] ?? 'processing').toString();
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: ZolaPanel(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(13)),
            child: const Icon(Icons.south_west_rounded, color: ZolaPalette.forest, size: 19),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(Money.fromJson(payout['gross']).format() + ' requested', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 3),
            Text(state + '  ·  ref ' + shortReference, style: Theme.of(context).textTheme.bodyMedium),
          ])),
          const SizedBox(width: 8),
          Text(Money.fromJson(payout['net']).format(), style: const TextStyle(color: ZolaPalette.forest, fontWeight: FontWeight.w800)),
        ]),
      ),
    );
  }
}

class _LedgerEntry extends StatelessWidget {
  final Map<String, dynamic> entry;
  final String label;
  const _LedgerEntry({required this.entry, required this.label});

  @override
  Widget build(BuildContext context) {
    final amount = ((entry['credit_minor'] as num) - (entry['debit_minor'] as num)).toInt();
    final money = Money(amount, entry['currency'] as String).format();
    final isCredit = amount >= 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ZolaPanel(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          Icon(isCredit ? Icons.add_circle_outline_rounded : Icons.remove_circle_outline_rounded,
              color: isCredit ? ZolaPalette.success : ZolaPalette.muted, size: 20),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 2),
            Text((entry['at'] ?? '').toString(), style: Theme.of(context).textTheme.bodyMedium),
          ])),
          const SizedBox(width: 8),
          Text((isCredit ? '+' : '') + money,
              style: TextStyle(color: isCredit ? ZolaPalette.success : ZolaPalette.ink, fontWeight: FontWeight.w800)),
        ]),
      ),
    );
  }
}

