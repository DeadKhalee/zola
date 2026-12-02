import 'package:flutter/material.dart';
import 'account_screen.dart';
import 'membership_screen.dart';
import 'rewards_screen.dart';
import 'referrals_screen.dart';
import 'tasks_screen.dart';
import 'notifications_screen.dart';
import 'support_screen.dart';
import '../core/api_client.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  int _unreadCount = 0;

  @override
  void initState() {
    super.initState();
    _refreshUnread();
  }

  Future<void> _refreshUnread() async {
    try {
      final inbox = await ApiClient.instance.get('/me/notifications') as Map<String, dynamic>;
      if (mounted) setState(() => _unreadCount = (inbox['unread_count'] as num?)?.toInt() ?? 0);
    } catch (_) {}
  }

  void _openInbox() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => NotificationsScreen(onOpen: _openNotificationDestination))).then((_) => _refreshUnread());
  }

  void _openSupport() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HelpSupportScreen())).then((_) => _refreshUnread());
  }

  void _openNotificationDestination(String destination, String? resourceId) {
    if (!mounted) return;
    if (destination == 'support') {
      if (resourceId != null && resourceId.isNotEmpty) {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => SupportCaseScreen(caseId: resourceId))).then((_) => _refreshUnread());
      } else {
        _openSupport();
      }
      return;
    }
    setState(() => _index = destination == 'rewards' ? 1 : destination == 'account' ? 4 : _index);
  }

  late final List<Widget> _pages = [
    TasksScreen(onOpenAccount: _openAccount),
    const RewardsScreen(),
    const MembershipScreen(),
    const ReferralsScreen(),
    const AccountScreen(),
  ];

  void _openAccount() => setState(() => _index = 4);
  static const _labels = ['Explore', 'Rewards', 'Membership', 'Referrals', 'Account'];
  static const _icons = [
    Icons.explore_outlined,
    Icons.account_balance_wallet_outlined,
    Icons.workspace_premium_outlined,
    Icons.group_add_outlined,
    Icons.person_outline_rounded,
  ];

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 940;
    return Scaffold(
      body: SafeArea(
        child: Row(children: [
          if (wide) _DesktopNavigation(
            selected: _index,
            onSelect: (value) => setState(() => _index = value),
          ),
          Expanded(child: Column(children: [
            _TopBar(
              title: _labels[_index],
              wide: wide,
              onAccount: () => setState(() => _index = 4),
              onNotifications: _openInbox,
              onSupport: _openSupport,
              unreadCount: _unreadCount,
            ),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: IndexedStack(index: _index, children: _pages),
                ),
              ),
            ),
          ])),
        ]),
      ),
      bottomNavigationBar: wide
          ? null
          : SafeArea(
              top: false,
              child: NavigationBar(
                selectedIndex: _index,
                onDestinationSelected: (value) => setState(() => _index = value),
                destinations: const [
                  NavigationDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore), label: 'Explore'),
                  NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), selectedIcon: Icon(Icons.account_balance_wallet), label: 'Rewards'),
                  NavigationDestination(icon: Icon(Icons.workspace_premium_outlined), selectedIcon: Icon(Icons.workspace_premium), label: 'Membership'),
                  NavigationDestination(icon: Icon(Icons.group_add_outlined), selectedIcon: Icon(Icons.groups_rounded), label: 'Referrals'),
                  NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Account'),
                ],
              ),
            ),
    );
  }
}

class _DesktopNavigation extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onSelect;
  const _DesktopNavigation({required this.selected, required this.onSelect});

  static const labels = ['Explore', 'Rewards', 'Membership', 'Referrals', 'Account'];
  static const icons = [
    Icons.explore_outlined,
    Icons.account_balance_wallet_outlined,
    Icons.workspace_premium_outlined,
    Icons.group_add_outlined,
    Icons.person_outline_rounded,
  ];

  @override
  Widget build(BuildContext context) => Container(
        width: 248,
        color: ZolaPalette.forest,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 20, 14, 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: ZolaPalette.brass, borderRadius: BorderRadius.circular(14)),
                child: const Icon(Icons.spa_rounded, color: ZolaPalette.forest, size: 24),
              ),
              const SizedBox(width: 11),
              const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Zola', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -.5)),
                Text('PARTICIPANT SPACE', style: TextStyle(color: Color(0xBFFFFFFF), fontSize: 9, fontWeight: FontWeight.w700, letterSpacing: 1.1)),
              ]),
            ]),
            const SizedBox(height: 42),
            const Padding(
              padding: EdgeInsets.only(left: 12, bottom: 12),
              child: Text('YOUR SPACE', style: TextStyle(color: Color(0x99FFFFFF), fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.5)),
            ),
            for (var i = 0; i < labels.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: _NavigationItem(
                  label: labels[i],
                  icon: icons[i],
                  selected: selected == i,
                  onTap: () => onSelect(i),
                ),
              ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: Colors.white.withOpacity(.08), borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.white.withOpacity(.1))),
              child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.verified_outlined, color: ZolaPalette.brass, size: 18),
                SizedBox(width: 9),
                Expanded(child: Text('Task rewards require verification; referral rewards require a settled first membership payment.', style: TextStyle(color: Colors.white, fontSize: 11, height: 1.4))),
              ]),
            ),
          ]),
        ),
      );
}

class _NavigationItem extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  const _NavigationItem({required this.label, required this.icon, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? Colors.white.withOpacity(.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(13),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
            child: Row(children: [
              Icon(icon, color: selected ? ZolaPalette.brass : Colors.white70, size: 19),
              const SizedBox(width: 12),
              Text(label, style: TextStyle(color: selected ? Colors.white : Colors.white70, fontSize: 13, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
              if (selected) ...[
                const Spacer(),
                Container(width: 5, height: 5, decoration: const BoxDecoration(color: ZolaPalette.brass, shape: BoxShape.circle)),
              ],
            ]),
          ),
        ),
      );
}

class _TopBar extends StatelessWidget {
  final String title;
  final bool wide;
  final VoidCallback onAccount;
  final VoidCallback onNotifications;
  final VoidCallback onSupport;
  final int unreadCount;
  const _TopBar({required this.title, required this.wide, required this.onAccount, required this.onNotifications, required this.onSupport, required this.unreadCount});

  @override
  Widget build(BuildContext context) => Container(
        height: 74,
        padding: EdgeInsets.symmetric(horizontal: wide ? 34 : 20),
        decoration: const BoxDecoration(
          color: ZolaPalette.surface,
          border: Border(bottom: BorderSide(color: ZolaPalette.line)),
        ),
        child: Row(children: [
          if (!wide) ...[
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.spa_rounded, color: ZolaPalette.forest, size: 20),
            ),
            const SizedBox(width: 10),
            const Text('Zola', style: TextStyle(color: ZolaPalette.forest, fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(width: 14),
            Container(width: 1, height: 24, color: ZolaPalette.line),
            const SizedBox(width: 14),
          ],
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const Spacer(),
          if (wide) ZolaStatusPill(label: 'Verified work. Transparent rewards.', positive: true),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Inbox',
            onPressed: onNotifications,
            style: IconButton.styleFrom(backgroundColor: ZolaPalette.canvas),
            icon: Badge(
              isLabelVisible: unreadCount > 0,
              label: Text(unreadCount > 9 ? '9+' : unreadCount.toString()),
              child: const Icon(Icons.notifications_none_rounded, color: ZolaPalette.forest),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Help & support',
            onPressed: onSupport,
            style: IconButton.styleFrom(backgroundColor: ZolaPalette.canvas),
            icon: const Icon(Icons.help_outline_rounded, color: ZolaPalette.forest),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Account',
            onPressed: onAccount,
            style: IconButton.styleFrom(backgroundColor: ZolaPalette.canvas),
            icon: const Icon(Icons.person_outline_rounded, color: ZolaPalette.forest),
          ),
        ]),
      );
}
