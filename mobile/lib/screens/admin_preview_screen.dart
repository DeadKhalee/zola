import 'package:flutter/material.dart';

const _navy = Color(0xFF152236);
const _green = Color(0xFF087F5B);
const _ink = Color(0xFF172234);
const _muted = Color(0xFF718096);
const _line = Color(0xFFE8EDF3);
const _canvas = Color(0xFFF5F7FA);

const _items = <_NavItem>[
  _NavItem('Overview', Icons.grid_view_rounded),
  _NavItem('Markets', Icons.public_rounded),
  _NavItem('KYC queue', Icons.verified_user_outlined),
  _NavItem('Campaigns', Icons.campaign_outlined),
  _NavItem('Payouts', Icons.payments_outlined),
  _NavItem('Reconciliation', Icons.compare_arrows_rounded),
  _NavItem('Finance', Icons.account_balance_wallet_outlined),
  _NavItem('Risk & fraud', Icons.shield_outlined),
  _NavItem('Audit log', Icons.receipt_long_outlined),
  _NavItem('Staff roles', Icons.admin_panel_settings_outlined),
];

class _NavItem {
  final String label;
  final IconData icon;
  const _NavItem(this.label, this.icon);
}

class AdminPreviewApp extends StatelessWidget {
  const AdminPreviewApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Zola Admin Preview',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: _canvas,
          colorScheme: ColorScheme.fromSeed(seedColor: _green, surface: Colors.white),
        ),
        home: const AdminPreviewScreen(),
      );
}

class AdminPreviewScreen extends StatefulWidget {
  const AdminPreviewScreen({super.key});
  @override
  State<AdminPreviewScreen> createState() => _AdminPreviewScreenState();
}

class _AdminPreviewScreenState extends State<AdminPreviewScreen> {
  int _selected = 0;
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  void _select(int index) => setState(() => _selected = index);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 980;
    final mobileIndex = _selected == 0 ? 0 : _selected == 3 ? 1 : _selected == 4 ? 2 : _selected == 2 ? 3 : 4;
    return Scaffold(
      key: _scaffoldKey,
      drawer: wide ? null : Drawer(child: _Sidebar(selected: _selected, onSelect: _select)),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: mobileIndex,
              onDestinationSelected: (i) {
                if (i == 4) {
                  _scaffoldKey.currentState?.openDrawer();
                } else {
                  _select([0, 3, 4, 2][i]);
                }
              },
              destinations: const [
                NavigationDestination(icon: Icon(Icons.grid_view_rounded), label: 'Overview'),
                NavigationDestination(icon: Icon(Icons.campaign_outlined), label: 'Campaigns'),
                NavigationDestination(icon: Icon(Icons.payments_outlined), label: 'Payouts'),
                NavigationDestination(icon: Icon(Icons.verified_user_outlined), label: 'KYC'),
                NavigationDestination(icon: Icon(Icons.more_horiz_rounded), label: 'More'),
              ],
            ),
      body: Row(children: [
        if (wide) _Sidebar(selected: _selected, onSelect: _select),
        Expanded(
          child: Column(children: [
            _TopBar(title: _items[_selected].label, wide: wide),
            Expanded(child: _selected == 0 ? const _OverviewPage() : _SectionPage(index: _selected)),
          ]),
        ),
      ]),
    );
  }
}

class _Sidebar extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onSelect;
  const _Sidebar({required this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) => Container(
        width: 250,
        color: _navy,
        child: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 18, 22),
              child: Row(children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: _green, borderRadius: BorderRadius.circular(12)),
                  child: const Icon(Icons.spa_rounded, color: Colors.white),
                ),
                const SizedBox(width: 11),
                const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Zola', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                  Text('ADMIN CONSOLE', style: TextStyle(color: Color(0xFF9AA8BC), fontSize: 9, letterSpacing: 1.3)),
                ]),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(color: Colors.white.withOpacity(.09), borderRadius: BorderRadius.circular(9)),
                child: const Row(children: [
                  Icon(Icons.visibility_outlined, size: 15, color: Color(0xFF7FE0B5)),
                  SizedBox(width: 8),
                  Text('LOCAL PREVIEW', style: TextStyle(color: Color(0xFFB7C4D6), fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: .8)),
                ]),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(22, 18, 16, 8),
              child: Text('OPERATIONS', style: TextStyle(color: Color(0xFF8290A4), fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 1.1)),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: _items.length,
                itemBuilder: (context, index) {
                  final item = _items[index];
                  final active = selected == index;
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () {
                        onSelect(index);
                        if (Scaffold.of(context).isDrawerOpen) Navigator.of(context).pop();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 11),
                        decoration: BoxDecoration(
                          color: active ? Colors.white.withOpacity(.12) : Colors.transparent,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Row(children: [
                          Icon(item.icon, size: 18, color: active ? const Color(0xFF72D5AB) : const Color(0xFF9CA9BA)),
                          const SizedBox(width: 12),
                          Text(item.label, style: TextStyle(color: active ? Colors.white : const Color(0xFFC5CFDC), fontSize: 13, fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 18),
              child: Text('Sample data only • no live transactions', style: TextStyle(color: Color(0xFF8290A4), fontSize: 10)),
            ),
          ]),
        ),
      );
}

class _TopBar extends StatelessWidget {
  final String title;
  final bool wide;
  const _TopBar({required this.title, required this.wide});

  @override
  Widget build(BuildContext context) => Container(
        height: 76,
        padding: const EdgeInsets.symmetric(horizontal: 26),
        decoration: const BoxDecoration(color: Colors.white, border: Border(bottom: BorderSide(color: _line))),
        child: Row(children: [
          if (!wide)
            Builder(builder: (context) => IconButton(
              tooltip: 'Open navigation',
              onPressed: () => Scaffold.of(context).openDrawer(),
              icon: const Icon(Icons.menu_rounded),
            )),
          if (!wide) const SizedBox(width: 6),
          Text(title, style: const TextStyle(color: _ink, fontSize: 18, fontWeight: FontWeight.w800)),
          const Spacer(),
          if (wide) Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(color: const Color(0xFFF1F8F5), borderRadius: BorderRadius.circular(20)),
            child: const Row(children: [
              Icon(Icons.circle, color: _green, size: 8),
              SizedBox(width: 7),
              Text('Sandbox environment', style: TextStyle(color: _green, fontSize: 11, fontWeight: FontWeight.w700)),
            ]),
          ),
          const SizedBox(width: 14),
          const Icon(Icons.notifications_none_rounded, color: _muted),
          const SizedBox(width: 14),
          const CircleAvatar(radius: 17, backgroundColor: Color(0xFFE6F2ED), child: Text('A', style: TextStyle(color: _green, fontWeight: FontWeight.w800))),
          if (wide) const SizedBox(width: 9),
          if (wide) const Text('Admin preview', style: TextStyle(color: _ink, fontSize: 12, fontWeight: FontWeight.w700)),
        ]),
      );
}

class _OverviewPage extends StatelessWidget {
  const _OverviewPage();

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.all(26),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Good afternoon', style: TextStyle(color: _muted, fontSize: 13)),
              SizedBox(height: 4),
              Text('Operations overview', style: TextStyle(color: _ink, fontSize: 24, fontWeight: FontWeight.w800)),
            ]),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              decoration: BoxDecoration(color: const Color(0xFFFFF5E6), borderRadius: BorderRadius.circular(20)),
              child: const Text('MALAWI LAUNCH PREVIEW', style: TextStyle(color: Color(0xFF98600D), fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: .5)),
            ),
          ]),
          const SizedBox(height: 20),
          const _Notice(),
          const SizedBox(height: 17),
          const Wrap(spacing: 14, runSpacing: 14, children: [
            _StatCard(title: 'Verified outcomes', value: '148', note: '+12% this week', icon: Icons.task_alt_rounded, tint: Color(0xFFE8F6EF), iconColor: _green),
            _StatCard(title: 'Pending payouts', value: 'MWK 4.28m', note: '26 requests', icon: Icons.payments_outlined, tint: Color(0xFFFFF4E5), iconColor: Color(0xFFD58714)),
            _StatCard(title: 'Campaign budget', value: 'USD 8,750', note: 'Advertiser-funded', icon: Icons.campaign_outlined, tint: Color(0xFFEBF1FF), iconColor: Color(0xFF4268BC)),
            _StatCard(title: 'Active markets', value: '1 / 195', note: 'Malawi enabled', icon: Icons.public_rounded, tint: Color(0xFFF1ECFF), iconColor: Color(0xFF7655B4)),
          ]),
          const SizedBox(height: 18),
          LayoutBuilder(builder: (context, box) {
            if (box.maxWidth < 820) {
              return const Column(children: [_PayoutCard(), SizedBox(height: 15), _CampaignCard()]);
            }
            return const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 6, child: _PayoutCard()),
              SizedBox(width: 15),
              Expanded(flex: 5, child: _CampaignCard()),
            ]);
          }),
          const SizedBox(height: 18),
          const Text('Platform health', style: TextStyle(color: _ink, fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 11),
          const Wrap(spacing: 12, runSpacing: 12, children: [
            _HealthCard(title: 'Ledger balance', value: 'Balanced', detail: 'Debits equal credits', good: true),
            _HealthCard(title: 'Webhook failures', value: '2', detail: 'Needs review', good: false),
            _HealthCard(title: 'Reconciliation', value: '3 exceptions', detail: 'Oldest: 1.4 days', good: false),
          ]),
          const SizedBox(height: 18),
          const _ActivityCard(),
        ]),
      );
}
class _Notice extends StatelessWidget {
  const _Notice();

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(color: const Color(0xFFEAF4FF), border: Border.all(color: const Color(0xFFD8E8FA)), borderRadius: BorderRadius.circular(11)),
        child: const Row(children: [
          Icon(Icons.info_outline_rounded, color: Color(0xFF3F6E9E), size: 18),
          SizedBox(width: 10),
          Expanded(child: Text('Local Flutter preview. Figures are sample data and controls are read-only.', style: TextStyle(color: Color(0xFF365A7E), fontSize: 12))),
        ]),
      );
}

class _StatCard extends StatelessWidget {
  final String title, value, note;
  final IconData icon;
  final Color tint, iconColor;
  const _StatCard({required this.title, required this.value, required this.note, required this.icon, required this.tint, required this.iconColor});

  @override
  Widget build(BuildContext context) => Container(
        width: 250,
        height: 126,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: _line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(title, style: const TextStyle(color: _muted, fontSize: 12, fontWeight: FontWeight.w600))),
            Container(width: 31, height: 31, decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(9)), child: Icon(icon, color: iconColor, size: 17)),
          ]),
          const Spacer(),
          Text(value, style: const TextStyle(color: _ink, fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(note, style: const TextStyle(color: _muted, fontSize: 10)),
        ]),
      );
}

class _PayoutCard extends StatelessWidget {
  const _PayoutCard();
  @override
  Widget build(BuildContext context) => _Card(title: 'Payout queue', action: '26 requests', child: const Column(children: [
        _PayoutRow(name: 'M. Banda', reference: 'ZL-2048 • review', amount: 'MWK 120,000', status: 'Review'),
        _PayoutRow(name: 'T. Phiri', reference: 'ZL-2044 • mobile money', amount: 'MWK 85,000', status: 'Queued'),
        _PayoutRow(name: 'A. Nkhoma', reference: 'ZL-2041 • mobile money', amount: 'MWK 62,500', status: 'Queued'),
        _PayoutRow(name: 'C. Zulu', reference: 'ZL-2039 • review', amount: 'MWK 250,000', status: 'Review'),
      ]));
}

class _PayoutRow extends StatelessWidget {
  final String name, reference, amount, status;
  const _PayoutRow({required this.name, required this.reference, required this.amount, required this.status});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(children: [
          CircleAvatar(radius: 16, backgroundColor: const Color(0xFFEAF1F6), child: Text(name.substring(0, 1), style: const TextStyle(color: _ink, fontSize: 12, fontWeight: FontWeight.w700))),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: const TextStyle(color: _ink, fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 3),
            Text(reference, style: const TextStyle(color: _muted, fontSize: 10)),
          ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(amount, style: const TextStyle(color: _ink, fontSize: 11, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            _Badge(label: status, good: status == 'Queued'),
          ]),
        ]),
      );
}

class _CampaignCard extends StatelessWidget {
  const _CampaignCard();
  @override
  Widget build(BuildContext context) => _Card(title: 'Campaign delivery', action: 'This week', child: const Column(children: [
        _CampaignProgress(name: 'Market research • Malawi', spent: 'USD 3,420', total: 'USD 5,000', progress: .68, color: _green),
        SizedBox(height: 18),
        _CampaignProgress(name: 'Retail feedback • Malawi', spent: 'USD 1,875', total: 'USD 2,500', progress: .75, color: Color(0xFF5376C4)),
        SizedBox(height: 15),
        Row(children: [
          Icon(Icons.info_outline_rounded, size: 15, color: _muted),
          SizedBox(width: 7),
          Expanded(child: Text('Rewards are limited by verified campaign budgets.', style: TextStyle(color: _muted, fontSize: 10))),
        ]),
      ]));
}

class _CampaignProgress extends StatelessWidget {
  final String name, spent, total;
  final double progress;
  final Color color;
  const _CampaignProgress({required this.name, required this.spent, required this.total, required this.progress, required this.color});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(name, style: const TextStyle(color: _ink, fontSize: 11, fontWeight: FontWeight.w700))),
          Text((progress * 100).round().toString() + '%', style: const TextStyle(color: _muted, fontSize: 10)),
        ]),
        const SizedBox(height: 9),
        ClipRRect(borderRadius: BorderRadius.circular(10), child: LinearProgressIndicator(value: progress, minHeight: 7, color: color, backgroundColor: const Color(0xFFE9EDF2))),
        const SizedBox(height: 6),
        Text(spent + ' spent of ' + total, style: const TextStyle(color: _muted, fontSize: 10)),
      ]);
}

class _HealthCard extends StatelessWidget {
  final String title, value, detail;
  final bool good;
  const _HealthCard({required this.title, required this.value, required this.detail, required this.good});

  @override
  Widget build(BuildContext context) => Container(
        width: 220,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(13), border: Border.all(color: _line)),
        child: Row(children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: good ? const Color(0xFFE7F5EC) : const Color(0xFFFFF0E9), borderRadius: BorderRadius.circular(10)),
            child: Icon(good ? Icons.check_circle_outline : Icons.error_outline, color: good ? _green : const Color(0xFFC75B32), size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(color: _muted, fontSize: 10)),
            const SizedBox(height: 3),
            Text(value, style: const TextStyle(color: _ink, fontSize: 12, fontWeight: FontWeight.w800)),
            Text(detail, style: const TextStyle(color: _muted, fontSize: 9)),
          ])),
        ]),
      );
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard();
  @override
  Widget build(BuildContext context) => _Card(title: 'Recent activity', action: 'Sample audit entries', child: const Column(children: [
        _ActivityRow(event: 'Campaign reward budget funded', detail: 'Market research • dual approval', time: '9 min ago', icon: Icons.account_balance_wallet_outlined),
        _ActivityRow(event: 'Payout held for review', detail: 'ZL-2048 • velocity threshold', time: '32 min ago', icon: Icons.pause_circle_outline),
        _ActivityRow(event: 'KYC case approved', detail: 'KYC-8821 • passport', time: '1 hr ago', icon: Icons.verified_user_outlined),
      ]));
}

class _ActivityRow extends StatelessWidget {
  final String event, detail, time;
  final IconData icon;
  const _ActivityRow({required this.event, required this.detail, required this.time, required this.icon});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          Icon(icon, size: 17, color: _green),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(event, style: const TextStyle(color: _ink, fontSize: 11, fontWeight: FontWeight.w700)),
            const SizedBox(height: 3),
            Text(detail, style: const TextStyle(color: _muted, fontSize: 10)),
          ])),
          Text(time, style: const TextStyle(color: _muted, fontSize: 10)),
        ]),
      );
}

class _Card extends StatelessWidget {
  final String title;
  final String? action;
  final Widget child;
  const _Card({required this.title, this.action, required this.child});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 15, 16, 12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: _line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(title, style: const TextStyle(color: _ink, fontSize: 13, fontWeight: FontWeight.w800))),
            if (action != null) Text(action!, style: const TextStyle(color: _green, fontSize: 10, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 8),
          const Divider(height: 1, color: _line),
          const SizedBox(height: 4),
          child,
        ]),
      );
}

class _Badge extends StatelessWidget {
  final String label;
  final bool good;
  const _Badge({required this.label, this.good = false});

  @override
  Widget build(BuildContext context) {
    final bg = good ? const Color(0xFFE8F6EF) : const Color(0xFFFFF3E5);
    final fg = good ? _green : const Color(0xFF9A650F);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(label, style: TextStyle(color: fg, fontSize: 9, fontWeight: FontWeight.w700)),
    );
  }
}

class _SectionPage extends StatelessWidget {
  final int index;
  const _SectionPage({required this.index});

  @override
  Widget build(BuildContext context) {
    final title = _items[index].label;
    final columns = _columnsFor(title);
    final records = _rowsFor(index);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(26),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(color: _ink, fontSize: 24, fontWeight: FontWeight.w800)),
        const SizedBox(height: 5),
        const Text('Operational workspace • sample records for local preview', style: TextStyle(color: _muted, fontSize: 12)),
        const SizedBox(height: 18),
        const _Notice(),
        const SizedBox(height: 16),
        const Wrap(spacing: 12, runSpacing: 10, children: [
          _MiniStat(label: 'Open items', value: '8'),
          _MiniStat(label: 'Updated today', value: '6'),
          _MiniStat(label: 'Needs review', value: '3'),
        ]),
        const SizedBox(height: 18),
        _Card(
          title: title + ' • sample records',
          action: 'Read-only preview',
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 42,
              dataRowMinHeight: 48,
              dataRowMaxHeight: 58,
              columns: columns.map((c) => DataColumn(label: Text(c, style: const TextStyle(color: _muted, fontSize: 10, fontWeight: FontWeight.w700)))).toList(),
              rows: records.map((r) => DataRow(cells: r.map((v) => DataCell(_isStatus(v) ? _Badge(label: v, good: v == 'Active' || v == 'Approved') : Text(v, style: const TextStyle(color: _ink, fontSize: 11)))).toList())).toList(),
            ),
          ),
        ),
      ]),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label, value;
  const _MiniStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Container(
        width: 170,
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: _line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(color: _muted, fontSize: 10)),
          const SizedBox(height: 5),
          Text(value, style: const TextStyle(color: _ink, fontSize: 18, fontWeight: FontWeight.w800)),
        ]),
      );
}

bool _isStatus(String value) => const {'Active', 'Pending', 'Review', 'Approved', 'Open', 'Queued', 'High', 'Medium'}.contains(value);

List<String> _columnsFor(String title) {
  switch (title) {
    case 'Markets': return ['Country', 'Status', 'Currency', 'Payouts'];
    case 'KYC queue': return ['Case', 'Applicant', 'Document', 'Status'];
    case 'Campaigns': return ['Campaign', 'Advertiser', 'Budget', 'Status'];
    case 'Payouts': return ['Reference', 'Recipient', 'Amount', 'Status'];
    case 'Reconciliation': return ['Batch', 'Provider', 'Difference', 'Status'];
    case 'Finance': return ['Account', 'Currency', 'Balance', 'Updated'];
    case 'Risk & fraud': return ['Alert', 'Reason', 'Severity', 'Status'];
    case 'Audit log': return ['Event', 'Actor', 'Resource', 'Time'];
    default: return ['Staff member', 'Email', 'Role', 'Status'];
  }
}

List<List<String>> _rowsFor(int index) {
  switch (index) {
    case 1: return [['Malawi', 'Active', 'MWK', 'Enabled'], ['Kenya', 'Pending', 'KES', 'Disabled'], ['Ghana', 'Pending', 'GHS', 'Disabled']];
    case 2: return [['KYC-8824', 'A. Chirwa', 'National ID', 'Review'], ['KYC-8821', 'B. Tembo', 'Passport', 'Approved'], ['KYC-8819', 'C. Mbewe', 'National ID', 'Pending']];
    case 3: return [['Market research', 'Fieldstone Ltd', 'USD 5,000', 'Active'], ['Retail feedback', 'Northstar Research', 'USD 2,500', 'Active'], ['App usability', 'Fieldstone Ltd', 'USD 1,200', 'Pending']];
    case 4: return [['ZL-2048', 'M. Banda', 'MWK 120,000', 'Review'], ['ZL-2044', 'T. Phiri', 'MWK 85,000', 'Queued'], ['ZL-2041', 'A. Nkhoma', 'MWK 62,500', 'Queued']];
    case 5: return [['REC-119', 'Sandbox MW', 'MWK 18,500', 'Open'], ['REC-118', 'Sandbox MW', 'MWK 0', 'Approved'], ['REC-116', 'Sandbox MW', 'MWK 4,200', 'Review']];
    case 6: return [['Campaign escrow', 'USD', '8,750.00', 'Today'], ['Rewards payable', 'USD', '2,140.00', 'Today'], ['Payout suspense', 'MWK', '640,500', 'Today']];
    case 7: return [['RISK-421', 'Rapid task pattern', 'High', 'Review'], ['RISK-418', 'Device mismatch', 'Medium', 'Open'], ['RISK-416', 'Repeated payout detail', 'Medium', 'Review']];
    case 8: return [['Payout held', 'staff.one@zola.test', 'ZL-2048', '10:42'], ['KYC approved', 'staff.two@zola.test', 'KYC-8821', '09:58'], ['Budget funded', 'staff.three@zola.test', 'CMP-040', '09:20']];
    default: return [['A. Moyo', 'staff.one@zola.test', 'Super admin', 'Active'], ['T. Chirwa', 'staff.two@zola.test', 'KYC reviewer', 'Active'], ['S. Kayira', 'staff.three@zola.test', 'Finance', 'Pending']];
  }
}