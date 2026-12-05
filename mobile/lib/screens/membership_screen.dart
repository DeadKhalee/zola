import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/api_client.dart';
import '../core/money.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

/// Paid tiers raise only the accepted-task cap. They never set reward amounts or guarantee work.
class MembershipScreen extends StatefulWidget {
  const MembershipScreen({super.key});
  @override
  State<MembershipScreen> createState() => _MembershipScreenState();
}

class _MembershipScreenState extends State<MembershipScreen> {
  late Future<List<dynamic>> _future = _load();
  bool _busy = false;
  String? _actionMessage;
  String? _actionError;

  Future<List<dynamic>> _load() async {
    final me = await ApiClient.instance.get('/me');
    final country = me['profile']?['country_code'];
    final products = await ApiClient.instance.get('/memberships' + (country != null ? '?market=' + country.toString() : ''));
    final mine = await ApiClient.instance.get('/me/memberships');
    final rewards = await ApiClient.instance.get('/me/rewards');
    return [products, mine, rewards];
  }

  Future<void> _refresh() async {
    final next = _load();
    setState(() => _future = next);
    try { await next; } catch (_) {}
  }

  Future<void> _startCheckout(Map<String, dynamic> product, {Map<String, dynamic>? currentMembership}) async {
    if (_busy) return;
    setState(() { _busy = true; _actionError = null; _actionMessage = null; });
    final isUpgrade = currentMembership != null;
    try {
      final response = await ApiClient.instance.post(
        isUpgrade ? '/memberships/upgrade-checkout' : '/memberships/checkout',
        {
          if (isUpgrade) 'membership_id': currentMembership['id'],
          'product_id': product['id'],
        },
        const Uuid().v4(),
      ) as Map<String, dynamic>;
      final amount = Money.fromJson(response['amount'] as Map<String, dynamic>);
      final provider = (response['provider_code'] ?? '').toString();
      final checkoutUrl = (response['checkout_url'] ?? '').toString();
      String message;
      if (provider == 'mock' || checkoutUrl.contains('.invalid')) {
        message = 'Sandbox selection created for ' + amount.format() + '. No real payment is taken. In production, the rank activates only after payment settlement and admin approval.';
      } else {
        final uri = Uri.tryParse(checkoutUrl);
        final opened = uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication);
        message = opened
            ? 'Complete the secure provider payment for ' + amount.format() + '. Your rank becomes active after the provider confirms settlement and an admin approves it. Return here and refresh for status updates.'
            : 'The checkout was created for ' + amount.format() + ', but this device could not open it. Contact support before retrying.';
      }
      if (!mounted) return;
      final next = _load();
      setState(() { _future = next; _actionMessage = message; _busy = false; });
      try { await next; } catch (_) {}
    } catch (e) {
      if (mounted) setState(() { _actionError = friendly(e); _busy = false; });
    }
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
              return ListView(children: const [SizedBox(height: 280, child: Center(child: CircularProgressIndicator()))]);
            }
            if (snap.hasError) {
              return ListView(padding: const EdgeInsets.fromLTRB(22, 0, 22, 28), children: [
                const ZolaPageIntro(eyebrow: 'Membership', title: 'Select your rank', subtitle: 'Choose a plan, complete its payment, then wait for admin approval before it becomes active.'),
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
            Map<String, dynamic>? activeMembership;
            for (final item in current) {
              if (item['state'] == 'active') { activeMembership = item; break; }
            }
            final hasPendingCheckout = current.any((item) =>
                (item['state'] == 'pending' && item['latest_payment_state'] != 'settled') ||
                (item['pending_upgrade_id'] != null && item['pending_upgrade_payment_state'] == 'pending'));
            final hasPendingUpgrade = current.any((item) => item['pending_upgrade_id'] != null);
            final hasPendingApproval = current.any((item) =>
                item['approval_state'] == 'pending_approval' || item['pending_upgrade_state'] == 'pending_approval');
            final selectedPending = current.where((item) => item['state'] == 'pending').isEmpty ? null : current.firstWhere((item) => item['state'] == 'pending');
            final pendingUpgradeItem = current.where((item) => item['pending_upgrade_state'] == 'pending_approval').isEmpty ? null : current.firstWhere((item) => item['pending_upgrade_state'] == 'pending_approval');
            final selectedProductId = pendingUpgradeItem?['pending_upgrade_product_id'] ??
                selectedPending?['product_id'] ?? activeMembership?['product_id'];

            return ListView(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 30),
              children: [
                const ZolaPageIntro(
                  eyebrow: 'Membership',
                  title: 'Select your rank',
                  subtitle: 'Choose a plan and complete payment. Admin approval is required before its task allowance becomes active.',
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
                    const Text('Clear upgrade pricing', style: TextStyle(color: ZolaPalette.ink, fontSize: 14, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(
                      'Select a rank and complete payment. Admin approval is required before a new rank or higher task allowance becomes active. Upgrades cost the difference and keep your current end date. Membership payments stay separate from rewards; ranks never promise earnings.' +
                          (minimum == null
                              ? ' The payout threshold depends on your country and approved provider.'
                              : ' Your current payout minimum is ' + minimum.format() + ', a withdrawal threshold, not an earnings promise.'),
                      style: const TextStyle(color: ZolaPalette.muted, fontSize: 12, height: 1.45),
                    ),
                    const SizedBox(height: 7),
                    const Text(
                      'Checkout is currently a payment sandbox. No real payment is taken in this preview.',
                      style: TextStyle(color: ZolaPalette.forest, fontSize: 12, height: 1.4, fontWeight: FontWeight.w700),
                    ),
                  ]),
                ),
                if (_actionMessage != null) ...[
                  const SizedBox(height: 10),
                  ZolaPanel(color: const Color(0xFFEAF4ED), child: Text(_actionMessage!, style: const TextStyle(color: ZolaPalette.forest, fontSize: 12, height: 1.45))),
                ],
                if (_actionError != null) ...[
                  const SizedBox(height: 10),
                  ZolaPanel(color: const Color(0xFFFFF0EC), child: Text(_actionError!, style: const TextStyle(color: ZolaPalette.danger, fontSize: 12, height: 1.45))),
                ],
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
                  ZolaSectionHeading(activeMembership == null ? 'Your selected rank' : 'Your current plan'),
                  for (final item in current) _CurrentMembershipCard(item: item),
                ],
                ZolaSectionHeading(hasPendingApproval
                    ? 'Selected rank · awaiting admin approval'
                    : activeMembership == null ? 'Available ranks' : 'Ranks you can upgrade to'),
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
                    currentMembership: activeMembership,
                    selectedProductId: selectedProductId?.toString(),
                    pendingCheckout: hasPendingCheckout,
                    pendingUpgrade: hasPendingUpgrade,
                    pendingApproval: hasPendingApproval,
                    busy: _busy,
                    onChoose: () => _startCheckout(product, currentMembership: activeMembership),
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
    final approvalPending = item['approval_state'] == 'pending_approval';
    final planLine = state == 'pending'
        ? approvalPending ? 'Payment confirmed · awaiting admin approval' : 'Selected · awaiting payment settlement'
        : 'Up to $limit accepted tasks per day';
    final pendingUpgrade = item['pending_upgrade_id'] != null;
    final upgradeAmount = pendingUpgrade ? Money((item['pending_upgrade_amount_minor'] as num).toInt(), item['pending_upgrade_currency'] as String).format() : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ZolaPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.workspace_premium_rounded, color: ZolaPalette.brass, size: 23),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((item['display_name'] ?? 'Membership').toString(), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(planLine, style: Theme.of(context).textTheme.bodyMedium),
            if (end != null) ...[const SizedBox(height: 3), Text('Ends ' + end.toString(), style: Theme.of(context).textTheme.bodySmall)],
          ])),
          ZolaStatusPill(
            label: state == 'active' ? 'Active · ' + (item['display_name'] ?? 'Rank').toString() + ' user'
                : approvalPending ? 'Awaiting approval' : state == 'pending' ? 'Payment pending' : state,
            positive: state == 'active',
          ),
        ]),
        if (pendingUpgrade) ...[
          const SizedBox(height: 12),
          Text('Upgrade to ' + (item['pending_upgrade_name'] ?? 'higher rank').toString() + ' is waiting for ' +
              (item['pending_upgrade_state'] == 'pending_approval' ? 'admin approval after payment of ' : 'payment of ') + upgradeAmount! + '.',
              style: const TextStyle(color: ZolaPalette.forest, fontSize: 12, height: 1.4, fontWeight: FontWeight.w700)),
          const Text('Your current task allowance stays in place until an admin approves the settled payment.',
              style: TextStyle(color: ZolaPalette.muted, fontSize: 11, height: 1.4)),
        ],
      ])),
    );
  }
}

class _MembershipPlanCard extends StatelessWidget {
  final Map<String, dynamic> product;
  final Money? providerMinimum;
  final Map<String, dynamic>? currentMembership;
  final String? selectedProductId;
  final bool pendingCheckout;
  final bool pendingUpgrade;
  final bool pendingApproval;
  final bool busy;
  final VoidCallback onChoose;
  const _MembershipPlanCard({
    required this.product,
    required this.providerMinimum,
    required this.currentMembership,
    required this.selectedProductId,
    required this.pendingCheckout,
    required this.pendingUpgrade,
    required this.pendingApproval,
    required this.busy,
    required this.onChoose,
  });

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
    final currentFeatures = (currentMembership?['feature_entitlements'] as Map?)?.cast<String, dynamic>() ?? const {};
    final currentLimit = (currentFeatures['daily_task_limit'] as num?)?.toInt() ?? 1;
    final currentPrice = currentMembership == null ? 0 : (currentMembership!['price_minor'] as num).toInt();
    final currentCurrency = (currentMembership?['currency'] ?? '').toString();
    final sameProduct = currentMembership != null && currentMembership!['product_id'] == product['id'];
    final selectedForApproval = selectedProductId == product['id'] && !sameProduct;
    final difference = price.minor - currentPrice;
    final upgradeAvailable = currentMembership != null && !sameProduct && price.currency == currentCurrency && difference > 0 && limit > currentLimit;
    final pending = pendingCheckout || pendingUpgrade || pendingApproval;
    final canChoose = !busy && !pending && (currentMembership == null || upgradeAvailable);
    final String actionLabel;
    if (sameProduct && currentMembership != null) {
      actionLabel = 'Active rank';
    } else if (pendingApproval) {
      actionLabel = selectedForApproval ? 'Awaiting admin approval' : 'Review in progress';
    } else if (pendingCheckout) {
      actionLabel = 'Complete selected payment';
    } else if (pendingUpgrade) {
      actionLabel = 'Upgrade payment pending';
    } else if (busy) {
      actionLabel = 'Preparing checkout…';
    } else if (currentMembership == null) {
      actionLabel = 'Select rank';
    } else if (upgradeAvailable) {
      actionLabel = 'Select upgrade · pay ' + Money(difference, price.currency).format();
    } else {
      actionLabel = 'Below your current rank';
    }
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
              Text((product['display_name'] ?? 'Rank').toString(), style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 5),
              Text(price.format(), style: const TextStyle(color: ZolaPalette.forest, fontSize: 18, fontWeight: FontWeight.w800)),
              Text('One-time · $termDays days', style: Theme.of(context).textTheme.bodyMedium),
            ])),
            if (sameProduct) const ZolaStatusPill(label: 'Active rank', positive: true),
            if (selectedForApproval && pendingApproval) const ZolaStatusPill(label: 'Awaiting approval', positive: false),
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
            Text('75% of this rank price, or the provider minimum if that is higher.', style: Theme.of(context).textTheme.bodySmall),
          ] else
            Text('Payout minimum depends on the payout currency and approved provider for your market.', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          if (currentMembership == null)
            Text('Rank price: ' + price.format() + '. Admin approval follows confirmed payment.',
                style: const TextStyle(color: ZolaPalette.ink, fontSize: 12, height: 1.4, fontWeight: FontWeight.w700)),
          if (currentMembership != null && upgradeAvailable)
            Text('Upgrade cost: ' + Money(difference, price.currency).format() + ' now. After settlement and approval, your current end date stays the same.',
                style: const TextStyle(color: ZolaPalette.ink, fontSize: 12, height: 1.4, fontWeight: FontWeight.w700)),
          if (currentMembership != null && !sameProduct && !upgradeAvailable && difference > 0)
            Text('This rank does not increase your current daily task allowance.', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 10),
          Text('No automatic renewal. ' + (product['cancellation_rule'] ?? 'See plan terms').toString(), style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          Text('Refunds: ' + (product['refund_rule'] ?? 'See plan terms').toString(), style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: canChoose ? onChoose : null,
              child: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(actionLabel),
            ),
          ),
        ]),
      ),
    );
  }
}
