import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/app_preferences.dart';
import '../core/money.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key});

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  late Future<List<_ActivityEntry>> _future = _load();
  String _filter = 'all';

  Future<List<_ActivityEntry>> _load() async {
    final data = await Future.wait<dynamic>([
      ApiClient.instance.get('/me/tasks'),
      ApiClient.instance.get('/me/rewards/ledger?limit=100'),
      ApiClient.instance.get('/me/payouts'),
      ApiClient.instance.get('/me/memberships'),
    ]);
    final entries = <_ActivityEntry>[];

    for (final raw in data[0] as List) {
      final task = (raw as Map).cast<String, dynamic>();
      final terms = (task['terms'] as Map?)?.cast<String, dynamic>() ?? {};
      final status = task['status'] as String? ?? 'assigned';
      entries.add(_ActivityEntry(
        kind: 'tasks',
        title: (terms['title'] as String?) ?? 'Campaign task',
        detail: _taskStatus(status),
        status: _taskStatus(status),
        timestamp: _date(task['assigned_at']),
        icon: Icons.task_alt_rounded,
      ));
    }

    final ledger = (data[1] as Map)['entries'] as List? ?? const [];
    for (final raw in ledger) {
      final item = (raw as Map).cast<String, dynamic>();
      final account = item['account'] as String? ?? '';
      final credit = _minor(item['credit_minor']);
      if (account != 'PARTICIPANT_REWARD_PAYABLE' || credit <= 0) continue;
      final money = Money(credit, item['currency'] as String? ?? 'MWK').format();
      entries.add(_ActivityEntry(
        kind: 'rewards',
        title: 'Reward credited',
        detail: '$money · ${_pretty((item['reason'] ?? item['type'] ?? 'verified work').toString())}',
        status: 'Posted',
        timestamp: _date(item['at']),
        icon: Icons.account_balance_wallet_outlined,
      ));
    }

    for (final raw in data[2] as List) {
      final payout = (raw as Map).cast<String, dynamic>();
      final netValue = payout['net'];
      final netMap = netValue is Map ? netValue.cast<String, dynamic>() : <String, dynamic>{};
      final net = netMap.isEmpty ? '' : Money(_minor(netMap['amount_minor']), netMap['currency'] as String? ?? 'MWK').format();
      final state = _pretty((payout['state'] ?? 'requested').toString());
      entries.add(_ActivityEntry(
        kind: 'payouts',
        title: 'Withdrawal · $net',
        detail: payout['failure'] == null ? 'Payout status: $state' : 'Payout needs attention: ${_pretty(payout['failure'].toString())}',
        status: state,
        timestamp: _date(payout['requested_at']),
        icon: Icons.payments_outlined,
      ));
    }

    for (final raw in data[3] as List) {
      final membership = (raw as Map).cast<String, dynamic>();
      final name = membership['display_name'] as String? ?? 'Membership';
      final state = membership['state'] as String? ?? 'pending';
      entries.add(_ActivityEntry(
        kind: 'membership',
        title: name,
        detail: 'Membership · ${_pretty(state)}${membership['approval_state'] == 'pending' ? ' · awaiting admin approval' : ''}',
        status: _pretty(state),
        timestamp: _date(membership['latest_payment_at'] ?? membership['starts_at']),
        icon: Icons.workspace_premium_outlined,
      ));
      final upgradeState = membership['pending_upgrade_state'] as String?;
      if (upgradeState != null) {
        entries.add(_ActivityEntry(
          kind: 'membership',
          title: 'Rank upgrade · ${membership['pending_upgrade_name'] ?? 'Selected rank'}',
          detail: 'Upgrade · ${_pretty(upgradeState)}${membership['pending_upgrade_payment_state'] == 'settled' ? ' · paid, awaiting approval' : ''}',
          status: _pretty(upgradeState),
          timestamp: _date(membership['latest_payment_at']),
          icon: Icons.upgrade_rounded,
        ));
      }
    }

    entries.sort((a, b) => (b.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0)).compareTo(a.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0)));
    return entries;
  }

  int _minor(dynamic value) => value is num ? value.toInt() : int.tryParse(value?.toString() ?? '') ?? 0;

  DateTime? _date(dynamic value) => value is String ? DateTime.tryParse(value)?.toLocal() : null;

  String _taskStatus(String status) => switch (status) {
        'assigned' => 'In progress',
        'submitted' => 'Awaiting verification',
        'settled' => 'Verified',
        'rejected' => 'Not approved',
        'expired' => 'Expired',
        'cancelled' => 'Cancelled',
        _ => _pretty(status),
      };

  String _pretty(String value) => value.replaceAll('_', ' ').replaceFirstMapped(RegExp(r'^[a-z]'), (match) => match.group(0)!.toUpperCase());

  Future<void> _refresh() async {
    final next = _load();
    setState(() => _future = next);
    try { await next; } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final copy = AppPreferences.instance;
    final filters = <String, String>{
      'all': copy.text('All', 'Zonse'),
      'tasks': copy.text('Tasks', 'Ntchito'),
      'rewards': copy.text('Rewards', 'Mphotho'),
      'payouts': copy.text('Payouts', 'Ndalama zotuluka'),
      'membership': copy.text('Membership', 'Umembala'),
    };
    return Scaffold(
      backgroundColor: ZolaPalette.canvas,
      appBar: AppBar(title: Text(copy.text('Activity', 'Zochitika'))),
      body: FutureBuilder<List<_ActivityEntry>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done && !snapshot.hasData) return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError || !snapshot.hasData) {
            return Padding(
              padding: const EdgeInsets.all(22),
              child: ZolaEmptyState(
                icon: Icons.cloud_off_outlined,
                title: copy.text('Activity could not load', 'Zochitika sizinathe kutseguka'),
                detail: friendly(snapshot.error ?? Exception('Please try again.')),
                action: OutlinedButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh), label: Text(copy.text('Try again', 'Yesaninso'))),
              ),
            );
          }
          final entries = snapshot.data!.where((entry) => _filter == 'all' || entry.kind == _filter).toList();
          return RefreshIndicator(
            color: ZolaPalette.forest,
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
              children: [
                ZolaPageIntro(
                  eyebrow: copy.text('Your account', 'Akaunti yanu'),
                  title: copy.text('Activity', 'Zochitika'),
                  subtitle: copy.text('See task progress, verified reward credits, payout updates and membership decisions together.', 'Onani momwe ntchito zikuyendera, mphotho zotsimikiziridwa, ndalama zotuluka ndi zisankho za umembala pamodzi.'),
                ),
                Wrap(spacing: 7, runSpacing: 7, children: [
                  for (final item in filters.entries)
                    ChoiceChip(label: Text(item.value), selected: _filter == item.key, onSelected: (_) => setState(() => _filter = item.key)),
                ]),
                const SizedBox(height: 16),
                if (entries.isEmpty)
                  ZolaEmptyState(
                    icon: Icons.timeline_rounded,
                    title: copy.text('Nothing to show yet', 'Palibe chochitika chatsopano'),
                    detail: copy.text('New task, reward, payout and membership updates will appear here.', 'Zosintha za ntchito, mphotho, ndalama zotuluka ndi umembala zidzaonekera pano.'),
                  )
                else
                  for (final entry in entries) _ActivityCard(entry: entry),
                const SizedBox(height: 10),
                Text(copy.text('Statuses come from your account records. Reward credits appear only after verification.', 'Maimidwe amachokera ku mbiri ya akaunti yanu. Mphotho imalembedwa pambuyo potsimikizira ntchito.'), style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ActivityEntry {
  final String kind;
  final String title;
  final String detail;
  final String status;
  final DateTime? timestamp;
  final IconData icon;

  const _ActivityEntry({required this.kind, required this.title, required this.detail, required this.status, required this.timestamp, required this.icon});
}

class _ActivityCard extends StatelessWidget {
  final _ActivityEntry entry;
  const _ActivityCard({required this.entry});

  @override
  Widget build(BuildContext context) {
    final date = entry.timestamp;
    final prefix = entry.kind == 'tasks' ? 'Assigned' : entry.kind == 'payouts' ? 'Requested' : entry.kind == 'rewards' ? 'Posted' : 'Updated';
    final dateText = date == null ? '' : date.year.toString() + '-' + date.month.toString().padLeft(2, '0') + '-' + date.day.toString().padLeft(2, '0') + ' · ' + date.hour.toString().padLeft(2, '0') + ':' + date.minute.toString().padLeft(2, '0');
    final dateLabel = date == null ? 'Date unavailable' : prefix + ' · ' + dateText;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ZolaPanel(
        padding: const EdgeInsets.all(15),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: 40, height: 40, decoration: BoxDecoration(color: ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(13)), child: Icon(entry.icon, color: ZolaPalette.forest, size: 19)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(entry.title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(entry.detail, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 6),
            Text(dateLabel, style: const TextStyle(color: ZolaPalette.muted, fontSize: 11)),
          ])),
          const SizedBox(width: 8),
          ZolaStatusPill(label: entry.status, positive: entry.status == 'Verified' || entry.status == 'Posted' || entry.status == 'Paid'),
        ]),
      ),
    );
  }
}
