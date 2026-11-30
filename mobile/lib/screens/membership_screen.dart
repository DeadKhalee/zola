import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/money.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

/// Paid tiers raise the accepted-task cap only. They never set reward amounts or guarantee work.
class MembershipScreen extends StatefulWidget {
  const MembershipScreen({super.key});
  @override
  State<MembershipScreen> createState() => _MembershipScreenState();
}

class _MembershipScreenState extends State<MembershipScreen> {
  late Future<List<dynamic>> _future = _load();

  Future<List<dynamic>> _load() async {
    final me = await ApiClient.instance.get('/me');
    final country = me['profile']?['country_code'];
    final products = await ApiClient.instance.get('/memberships' + (country != null ? '?market=' + country.toString() : ''));
    final mine = await ApiClient.instance.get('/me/memberships');
    final rewards = await ApiClient.instance.get('/me/rewards');
    return [products, mine, rewards];
  }

  Future<void> _refresh() async {
    setState(() { _future = _load(); });
    try {
      await _future;
    } catch (_) {}
  }

  bool _isCurrent(Map<String, dynamic> item) {
    final state = (item['state'] ?? '').toString();
    if (state == 'pending') return true;
    if (state != 'active') return false;
    final end = DateTime.tryParse((item['ends_at'] ?? '').toString());
    return end == null || end.isAfter(DateTime.now().toUtc());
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
                const ZolaPageIntro(eyebrow: 'Membership', title: 'Choose your task allowance', subtitle: 'Plan terms and task limits are shown clearly before purchase.'),
                ZolaEmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'Plans could not load',
                  detail: friendly(snap.error!),
                  action: OutlinedButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh), label: const Text('Try again')),
                ),
              ]);
            }

            final products = (snap.data![0] as List).cast<Map<String, dynamic>>();
            final mine = (snap.data![1] as List).cast<Map<String, dynamic>>();
            final rewards = snap.data![2] as Map<String, dynamic>;
            final payoutMinimum = rewards['payout_minimum'] as Map<String, dynamic>?;
            final minimum = payoutMinimum == null ? null : Money.fromJson(payoutMinimum);
            final providerMinimum = payoutMinimum == null
                ? null
                : Money((payoutMinimum['provider_minimum_minor'] as num).toInt(), payoutMinimum['currency'] as String);
            final current = mine.where(_isCurrent).toList();
            final hasPending = current.any((item) => item['state'] == 'pending');

            return ListView(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 30),
              children: [
                const ZolaPageIntro(
                  eyebrow: 'Membership',
                  title: 'Choose your task allowance',
                  subtitle: 'One-time 30-day plans set the maximum campaign tasks you may accept each day.',
                ),
                ZolaPanel(
                  color: ZolaPalette.forest,
                  child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.verified_user_outlined, color: ZolaPalette.brass, size: 21),
                    SizedBox(width: 12),
                    Expanded(child: Text(
                      'Task rewards stay variable. You receive a reward only when a campaign-funded task is completed and verified. A higher task limit does not guarantee available tasks, earnings, or faster payouts.',
                      style: TextStyle(color: Colors.white, fontSize: 13, height: 1.5, fontWeight: FontWeight.w500),
                    )),
                  ]),
                ),
                const SizedBox(height: 10),
                ZolaPanel(
                  color: const Color(0xFFF5F3EA),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Before choosing a plan', style: TextStyle(color: ZolaPalette.ink, fontSize: 14, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(
                      'The plan price is a separate membership purchase. ' +
                          (minimum == null
                              ? 'The payout minimum depends on your country and provider. It is a withdrawal threshold, not an earnings promise.'
                              : 'The current payout minimum is ' + minimum.format() + '. With an active rank, the threshold follows 75% of that tier price or the provider minimum, whichever is higher.') +
                          ' Membership payments do not become rewards. Actual rewards come only from verified, funded campaigns.',
                      style: const TextStyle(color: ZolaPalette.muted, fontSize: 12, height: 1.45),
                    ),
                    const SizedBox(height: 7),
                    const Text(
                      'This preview uses a payment sandbox. Purchases are disabled here, and no real payment will be taken.',
                      style: TextStyle(color: ZolaPalette.forest, fontSize: 12, height: 1.4, fontWeight: FontWeight.w700),
                    ),
                  ]),
                ),
                const SizedBox(height: 10),
                const ZolaSectionHeading('Included without membership'),
                const ZolaPanel(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.lock_open_rounded, color: ZolaPalette.forest, size: 21),
                    SizedBox(width: 12),
                    Expanded(child: Text(
                      'You can accept up to 1 campaign task per day for free. Approved campaigns appear when they have available budget.',
                      style: TextStyle(color: ZolaPalette.ink, fontSize: 13, height: 1.45),
                    )),
                  ]),
                ),
                if (current.isNotEmpty) ...[
                  const ZolaSectionHeading('Your current plan'),
                  for (final item in current) _CurrentMembershipCard(item: item),
                ],
                const ZolaSectionHeading('Available plans'),
                if (products.isEmpty)
                  const ZolaEmptyState(
                    icon: Icons.workspace_premium_outlined,
                    title: 'No plans available yet',
                    detail: 'Plans will appear here when membership is enabled for your country.',
                  ),
                for (final product in products)
                  _MembershipPlanCard(
                    product: product,
                    providerMinimum: providerMinimum,
                    purchaseBlocked: current.isNotEmpty,
                    pendingCheckout: hasPending,
                  ),
              ],
            );
          },
        ),
      );
}

class _CurrentMembershipCard extends StatelessWidget {
  final Map<String, dynamic> item;
  const _CurrentMembershipCard({required this.item});

  @override
  Widget build(BuildContext context) {
    final state = (item['state'] ?? 'active').toString();
    final end = item['ends_at'];
    final features = (item['feature_entitlements'] as Map?)?.cast<String, dynamic>() ?? const {};
    final limit = (features['daily_task_limit'] as num?)?.toInt() ?? 1;
    final planLine = state == 'pending' ? 'Task limit starts after payment settlement' : 'Up to $limit accepted tasks per day';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ZolaPanel(child: Row(children: [
        const Icon(Icons.workspace_premium_rounded, color: ZolaPalette.brass, size: 23),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text((item['display_name'] ?? 'Membership').toString(), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(planLine, style: Theme.of(context).textTheme.bodyMedium),
          if (end != null) ...[
            const SizedBox(height: 3),
            Text('Ends ' + end.toString(), style: Theme.of(context).textTheme.bodySmall),
          ],
        ])),
        ZolaStatusPill(label: state, positive: state == 'active'),
      ])),
    );
  }
}

class _MembershipPlanCard extends StatelessWidget {
  final Map<String, dynamic> product;
  final Money? providerMinimum;
  final bool purchaseBlocked;
  final bool pendingCheckout;
  const _MembershipPlanCard({required this.product, required this.providerMinimum, required this.purchaseBlocked, required this.pendingCheckout});

  @override
  Widget build(BuildContext context) {
    final price = Money((product['price_minor'] as num).toInt(), product['currency'] as String);
    final rankMinimumMinor = (price.minor * 3 + 3) ~/ 4;
    final providerFloor = providerMinimum;
    final effectiveMinimum = providerFloor == null || providerFloor.currency != price.currency
        ? null
        : Money(rankMinimumMinor > providerFloor.minor ? rankMinimumMinor : providerFloor.minor, price.currency);
    final features = (product['feature_entitlements'] as Map?)?.cast<String, dynamic>() ?? const {};
    final limit = (features['daily_task_limit'] as num?)?.toInt() ?? 1;
    final summary = (features['summary'] ?? 'Access up to $limit accepted campaign tasks per day, when campaigns are available.').toString();
    final termDays = (product['term_days'] as num?)?.toInt() ?? 30;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ZolaPanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(14)),
              child: const Icon(Icons.workspace_premium_outlined, color: ZolaPalette.forest),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((product['display_name'] ?? 'Plan').toString(), style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 5),
              Text(price.format(), style: const TextStyle(color: ZolaPalette.forest, fontSize: 18, fontWeight: FontWeight.w800)),
              Text('One-time · $termDays days', style: Theme.of(context).textTheme.bodyMedium),
            ])),
          ]),
          const SizedBox(height: 13),
          Row(children: [
            const Icon(Icons.task_alt_rounded, color: ZolaPalette.forest, size: 18),
            const SizedBox(width: 8),
            Text('Up to $limit accepted tasks each day', style: const TextStyle(color: ZolaPalette.forest, fontWeight: FontWeight.w800, fontSize: 13)),
          ]),
          const SizedBox(height: 7),
          Text(summary, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 9),
          if (effectiveMinimum != null) ...[
            Text('Payout minimum while active: ' + effectiveMinimum.format(),
                style: const TextStyle(color: ZolaPalette.forest, fontSize: 12, fontWeight: FontWeight.w800)),
            Text(
              '75% of this tier price, or the payout provider’s minimum if that is higher.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ] else
            Text(
              'Payout minimum depends on the payout currency and approved provider for your market.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 12),
          Text('No automatic renewal. ' + (product['cancellation_rule'] ?? 'See plan terms').toString(),
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          Text('Refunds: ' + (product['refund_rule'] ?? 'See plan terms').toString(),
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: null,
              child: Text(pendingCheckout ? 'Resolve your pending payment first' : purchaseBlocked ? 'Available after your current plan ends' : 'Payments unavailable in preview'),
            ),
          ),
          if (purchaseBlocked)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                pendingCheckout ? 'Your pending membership has not activated a task limit yet.' : 'Only one membership can be active at a time.',
                style: const TextStyle(color: ZolaPalette.muted, fontSize: 11),
              ),
            ),
        ]),
      ),
    );
  }
}





