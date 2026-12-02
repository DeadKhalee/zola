import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

typedef NotificationDestinationCallback = void Function(String destination, String? resourceId);

class NotificationsScreen extends StatefulWidget {
  final NotificationDestinationCallback onOpen;
  const NotificationsScreen({super.key, required this.onOpen});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  late Future<Map<String, dynamic>> _future = _load();
  bool _markingAll = false;

  Future<Map<String, dynamic>> _load() async =>
      await ApiClient.instance.get('/me/notifications') as Map<String, dynamic>;

  Future<void> _refresh() async {
    final next = _load();
    setState(() => _future = next);
    try { await next; } catch (_) {}
  }

  Future<void> _markAllRead() async {
    setState(() => _markingAll = true);
    try {
      await ApiClient.instance.post('/me/notifications/read-all');
      await _refresh();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendly(e))));
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  Future<void> _openItem(Map<String, dynamic> item) async {
    final id = item['id'] as String? ?? '';
    if (item['state'] != 'read' && id.isNotEmpty) {
      try {
        await ApiClient.instance.post('/me/notifications/' + id + '/read');
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendly(e))));
      }
    }
    if (!mounted) return;
    final destination = item['destination'] as String? ?? 'inbox';
    final resourceId = item['related_resource_type'] == 'support_case' ? item['related_resource_id'] as String? : null;
    Navigator.of(context).pop();
    widget.onOpen(destination, resourceId);
  }

  IconData _icon(String template) {
    if (template.startsWith('identity_')) return Icons.verified_user_outlined;
    if (template.startsWith('payout_')) return Icons.account_balance_wallet_outlined;
    if (template == 'reward_posted') return Icons.redeem_rounded;
    if (template == 'task_rejected') return Icons.task_alt_rounded;
    if (template == 'support_reply') return Icons.support_agent_rounded;
    return Icons.notifications_none_rounded;
  }

  String _date(dynamic value) {
    if (value is! String) return '';
    final date = DateTime.tryParse(value)?.toLocal();
    if (date == null) return '';
    return date.year.toString() + '-' + date.month.toString().padLeft(2, '0') + '-' +
        date.day.toString().padLeft(2, '0') + ' · ' + date.hour.toString().padLeft(2, '0') + ':' +
        date.minute.toString().padLeft(2, '0');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: ZolaPalette.canvas,
        appBar: AppBar(title: const Text('Inbox')),
        body: FutureBuilder<Map<String, dynamic>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done && !snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError || !snapshot.hasData) {
              return Padding(
                padding: const EdgeInsets.all(22),
                child: ZolaEmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'Updates are unavailable',
                  detail: friendly(snapshot.error ?? Exception('Please try again.')),
                  action: OutlinedButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh), label: const Text('Try again')),
                ),
              );
            }
            final data = snapshot.data!;
            final items = (data['items'] as List? ?? const []).cast<Map<String, dynamic>>();
            final unread = (data['unread_count'] as num?)?.toInt() ?? 0;
            return RefreshIndicator(
              color: ZolaPalette.forest,
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                children: [
                  ZolaPageIntro(
                    eyebrow: 'Your updates',
                    title: unread == 0 ? 'You’re all caught up' : unread.toString() + ' unread update' + (unread == 1 ? '' : 's'),
                    subtitle: 'Important changes to identity checks, verified task rewards, payouts and support requests.',
                  ),
                  if (unread > 0)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: _markingAll ? null : _markAllRead,
                        icon: _markingAll
                            ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.done_all_rounded, size: 18),
                        label: const Text('Mark all as read'),
                      ),
                    ),
                  if (items.isEmpty)
                    const ZolaEmptyState(
                      icon: Icons.notifications_none_rounded,
                      title: 'No updates yet',
                      detail: 'We’ll show important account updates here when they arrive.',
                    )
                  else
                    ...items.map((item) {
                      final template = item['template_code'] as String? ?? '';
                      final isUnread = item['state'] != 'read';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: ZolaPanel(
                          padding: EdgeInsets.zero,
                          child: InkWell(
                            onTap: () => _openItem(item),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Container(
                                  width: 42, height: 42,
                                  decoration: BoxDecoration(
                                    color: isUnread ? ZolaPalette.brassSoft : ZolaPalette.canvas,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Icon(_icon(template), color: ZolaPalette.forest),
                                ),
                                const SizedBox(width: 13),
                                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Row(children: [
                                    Expanded(child: Text(item['title'] as String? ?? 'Zola update', style: Theme.of(context).textTheme.titleMedium)),
                                    if (isUnread) Container(width: 8, height: 8, decoration: const BoxDecoration(color: ZolaPalette.brass, shape: BoxShape.circle)),
                                  ]),
                                  const SizedBox(height: 5),
                                  Text(item['body'] as String? ?? 'You have a new account update.', style: Theme.of(context).textTheme.bodyMedium),
                                  const SizedBox(height: 8),
                                  Text(_date(item['queued_at']), style: const TextStyle(color: ZolaPalette.muted, fontSize: 11)),
                                ])),
                                const SizedBox(width: 8),
                                const Icon(Icons.chevron_right_rounded, color: ZolaPalette.muted),
                              ]),
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            );
          },
        ),
      );
}