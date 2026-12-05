import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/api_client.dart';
import '../core/explore_assets.dart';
import '../core/app_preferences.dart';
import '../core/money.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';
import '../widgets/getting_started_checklist.dart';

/// Shows reward, sponsor, time limit and payout terms before accepting a task.
class TasksScreen extends StatefulWidget {
  final VoidCallback onOpenAccount;
  final VoidCallback onOpenRewards;
  const TasksScreen({super.key, required this.onOpenAccount, required this.onOpenRewards});
  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> {
  late Future<List<dynamic>> _future = _load();
  final Set<String> _savedCampaignIds = {};
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String _typeFilter = 'all';
  bool _savedOnly = false;

  String get _savedKey => 'zola_saved_campaigns_' + (Supabase.instance.client.auth.currentUser?.id ?? 'anonymous');

  @override
  void initState() {
    super.initState();
    _loadSavedCampaigns();
  }

  Future<void> _loadSavedCampaigns() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList(_savedKey) ?? const <String>[];
    if (!mounted) return;
    setState(() { _savedCampaignIds..clear()..addAll(stored); });
  }

  Future<void> _toggleSaved(String campaignId) async {
    setState(() {
      if (_savedCampaignIds.contains(campaignId)) {
        _savedCampaignIds.remove(campaignId);
      } else {
        _savedCampaignIds.add(campaignId);
      }
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_savedKey, _savedCampaignIds.toList());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<List<dynamic>> _load() async {
    final eligibility = await ApiClient.instance.get('/me/eligibility');
    final tasks = eligibility['actions']['tasks'] as Map<String, dynamic>;
    final verificationRequired = tasks['code'] == 'KYC_REQUIRED';
    if (tasks['allowed'] != true && !verificationRequired) {
      throw _Blocked(
        tasks['next_step'] as String? ?? 'Tasks are not available right now.',
        tasks['code'] as String?,
      );
    }
    final mine = await ApiClient.instance.get('/me/tasks') as List;
    final campaigns = await ApiClient.instance.get('/campaigns') as List;
    final open = campaigns.where((campaign) => (campaign['task_type'] ?? '') != 'provider_callback').toList();
    final quota = (tasks['daily_quota'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    final rewards = await ApiClient.instance.get('/me/rewards') as Map<String, dynamic>;
    final payoutProgress = (rewards['payout_progress'] as Map?)?.cast<String, dynamic>();
    final hasLocalPreviews = campaigns.any((campaign) => campaign['demo_only'] == true);
    return [mine, open, campaigns.length - open.length, quota, payoutProgress, verificationRequired, hasLocalPreviews];
  }

  Future<void> _refresh() async {
    final next = _load();
    setState(() { _future = next; });
    try {
      await next;
    } catch (_) {
      // The error state is shown in the page.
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
              return ListView(physics: const AlwaysScrollableScrollPhysics(), children: const [
                SizedBox(height: 280, child: Center(child: CircularProgressIndicator())),
              ]);
            }
            if (snap.error is _Blocked) {
              final blocked = snap.error as _Blocked;
              return ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(22, 0, 22, 28), children: [
                const ZolaPageIntro(
                  eyebrow: 'Your next step',
                  title: 'Explore tasks',
                  subtitle: 'Complete verified work to earn campaign-funded rewards.',
                ),
                GettingStartedChecklist(onOpenAccount: widget.onOpenAccount, onOpenRewards: widget.onOpenRewards),
                ZolaEmptyState(
                  icon: Icons.shield_outlined,
                  title: blocked.code == 'KYC_REQUIRED' ? 'Verify your identity first' : blocked.code == 'EMAIL_UNVERIFIED' ? 'Confirm your email first' : 'Tasks are not available yet',
                  detail: blocked.message,
                  action: const {'KYC_REQUIRED', 'EMAIL_UNVERIFIED', 'ACCOUNT_RESTRICTED', 'RESTRICTED_BY_HOLD'}.contains(blocked.code)
                      ? FilledButton.icon(
                          onPressed: widget.onOpenAccount,
                          icon: const Icon(Icons.manage_accounts_outlined),
                          label: Text(blocked.code == 'KYC_REQUIRED' ? 'Open identity verification' : 'Review account'),
                        )
                      : null,
                ),
              ]);
            }
            if (snap.hasError) {
              return ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(22, 0, 22, 28), children: [
                const ZolaPageIntro(eyebrow: 'Tasks', title: 'Explore', subtitle: 'Your task list could not be loaded.'),
                GettingStartedChecklist(onOpenAccount: widget.onOpenAccount, onOpenRewards: widget.onOpenRewards),
                ZolaEmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'We could not load tasks',
                  detail: friendly(snap.error!),
                  action: OutlinedButton.icon(
                    onPressed: _refresh,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Try again'),
                  ),
                ),
              ]);
            }

            final mine = (snap.data![0] as List)
                .where((task) => task['status'] == 'assigned' || task['status'] == 'submitted')
                .toList();
            final open = snap.data![1] as List;
            final unavailablePartnerTasks = snap.data![2] as int;
            final quota = (snap.data![3] as Map).cast<String, dynamic>();
            final dailyLimit = (quota['daily_limit'] as num?)?.toInt() ?? 1;
            final usedToday = (quota['used_today'] as num?)?.toInt() ?? 0;
            final remainingToday = (quota['remaining_today'] as num?)?.toInt() ?? 0;
            final payoutProgress = (snap.data![4] as Map?)?.cast<String, dynamic>();
            final verificationRequired = snap.data![5] as bool;
            final hasLocalPreviews = snap.data![6] as bool;
            final availableTypes = open.map((campaign) => (campaign['task_type'] ?? '').toString()).where((type) => type.isNotEmpty).toSet().toList()..sort();
            final visibleOpen = open.where((raw) {
              final campaign = (raw as Map).cast<String, dynamic>();
              final type = (campaign['task_type'] ?? '').toString();
              final searchable = [campaign['title'], campaign['sponsor'], campaign['instructions'], _taskTypeLabel(type)].join(' ').toLowerCase();
              return (_typeFilter == 'all' || type == _typeFilter) &&
                  (!_savedOnly || _savedCampaignIds.contains(campaign['campaign_id'].toString())) &&
                  (_query.trim().isEmpty || searchable.contains(_query.trim().toLowerCase()));
            }).toList();
            final liveCampaignCount = visibleOpen.where((campaign) => campaign['demo_only'] != true).length;
            final demoCampaignCount = visibleOpen.length - liveCampaignCount;
            final availabilityDetail = demoCampaignCount > 0
                ? (liveCampaignCount > 0
                    ? liveCampaignCount.toString() + ' live · ' + demoCampaignCount.toString() + ' samples'
                    : demoCampaignCount.toString() + ' sample previews')
                : remainingToday > 0 ? visibleOpen.length.toString() + ' matches' : 'Daily limit reached';
            return ListView(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 30),
              children: [
                const ZolaPageIntro(
                  eyebrow: 'Made for meaningful work',
                  title: 'Explore tasks',
                  subtitle: 'Review the reward and requirements before you decide to begin.',
                ),
                GettingStartedChecklist(onOpenAccount: widget.onOpenAccount, onOpenRewards: widget.onOpenRewards),
                ZolaPanel(
                  color: ZolaPalette.forest,
                  child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.verified_outlined, color: ZolaPalette.brass, size: 20),
                    SizedBox(width: 11),
                    Expanded(child: Text(
                      'Campaign-funded tasks show the reward before you begin. A reward is credited only after the work is verified.',
                      style: TextStyle(color: Colors.white, fontSize: 12, height: 1.45),
                    )),
                  ]),
                ),
                if (verificationRequired)
                  ZolaPanel(
                    color: ZolaPalette.brassSoft,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(Icons.shield_outlined, color: ZolaPalette.forest, size: 19),
                        SizedBox(width: 9),
                        Expanded(child: Text(
                          'Preview available campaigns. Complete identity verification before accepting a task.',
                          style: TextStyle(color: ZolaPalette.ink, fontSize: 12, height: 1.4),
                        )),
                      ]),
                      const SizedBox(height: 11),
                      OutlinedButton.icon(
                        onPressed: widget.onOpenAccount,
                        icon: const Icon(Icons.manage_accounts_outlined),
                        label: const Text('Review identity setup'),
                      ),
                    ]),
                  ),
                if (hasLocalPreviews)
                  ZolaPanel(
                    color: ZolaPalette.brassSoft,
                    child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.info_outline_rounded, color: ZolaPalette.forest, size: 19),
                      SizedBox(width: 9),
                      Expanded(child: Text(
                        'Local preview only. Demo sponsors are fictional, sample rewards are illustrative, and these cards cannot be accepted or paid.',
                        style: TextStyle(color: ZolaPalette.ink, fontSize: 12, height: 1.4),
                      )),
                    ]),
                  ),
                _TaskQuotaPanel(
                  usedToday: usedToday,
                  dailyLimit: dailyLimit,
                  remainingToday: remainingToday,
                  membershipName: quota['membership_name'] as String?,
                  resetsAt: quota['resets_at'] as String?,
                  payoutProgress: payoutProgress,
                ),
                if (mine.isNotEmpty) ...[
                  ZolaSectionHeading('In progress', detail: mine.length.toString() + ' active'),
                  for (final task in mine)
                    _InProgressCard(task: task as Map<String, dynamic>, onTap: () => _openAssignment(task)),
                ],
                if (unavailablePartnerTasks > 0)
                  ZolaPanel(
                    color: const Color(0xFFF0F3EF),
                    child: const Text('Some partner tasks are not available in this app yet. We will show them when their secure provider flow is ready.', style: TextStyle(color: ZolaPalette.ink, fontSize: 12, height: 1.4)),
                  ),
                ZolaSectionHeading(AppPreferences.instance.text('Available now', 'Zilipo pano'), detail: availabilityDetail),
                _TaskDiscoveryControls(query: _query, controller: _searchController, onQueryChanged: (value) => setState(() => _query = value), selectedType: _typeFilter, types: availableTypes, onTypeChanged: (value) => setState(() => _typeFilter = value), savedOnly: _savedOnly, onSavedOnlyChanged: (value) => setState(() => _savedOnly = value)),
                if (visibleOpen.isEmpty && open.isEmpty)
                  const ZolaEmptyState(
                    icon: Icons.hourglass_empty_rounded,
                    title: 'No tasks available right now',
                    detail: 'New campaigns appear here when they are approved and funded. Check back soon.',
                  ),
                if (visibleOpen.isEmpty && open.isNotEmpty)
                  ZolaEmptyState(icon: _savedOnly ? Icons.bookmark_border_rounded : Icons.search_off_rounded, title: _savedOnly ? AppPreferences.instance.text('No saved tasks are available right now', 'Palibe ntchito zosungidwa zomwe zilipo pano') : AppPreferences.instance.text('No tasks match these filters', 'Palibe ntchito zofanana ndi zosankhazi'), detail: AppPreferences.instance.text('Clear the search, choose another category, or check back when saved campaigns are available again.', 'Chotsani mawu osakira, sankhani gulu lina, kapena bwererani kampeni zikapezekanso.')),
                LayoutBuilder(builder: (context, constraints) {
                  final twoColumns = constraints.maxWidth >= 780;
                  final cardWidth = twoColumns ? (constraints.maxWidth - 14) / 2 : constraints.maxWidth;
                  return Wrap(
                    spacing: 14,
                    runSpacing: 14,
                    children: [
                      for (final campaign in visibleOpen)
                        SizedBox(
                          width: cardWidth,
                          child: _CampaignCard(
                            key: ValueKey(campaign['campaign_id']),
                            campaign: campaign as Map<String, dynamic>,
                            onAccepted: _refresh,
                            canAccept: remainingToday > 0,
                            requiresIdentity: verificationRequired,
                            demoOnly: campaign['demo_only'] == true,
                            onVerify: widget.onOpenAccount,
                            isSaved: _savedCampaignIds.contains(campaign['campaign_id'].toString()),
                            onToggleSaved: () => _toggleSaved(campaign['campaign_id'].toString()),
                          ),
                        ),
                    ],
                  );
                }),
              ],
            );
          },
        ),
      );

  void _openAssignment(Map<String, dynamic> task) {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => TaskDetailScreen(assignment: task)))
        .then((_) => _refresh());
  }
}

String _statusLabel(String status) => status.replaceAll('_', ' ').replaceFirstMapped(RegExp(r'^[a-z]'), (match) => match.group(0)!.toUpperCase());

String _taskTypeLabel(String type) => switch (type) {
  'survey_answers' => 'Sponsored survey',
  'manual_review' => 'Task reviewed by the campaign team',
  'provider_callback' => 'Partner activity',
  _ => 'Campaign task',
};

class _TaskDiscoveryControls extends StatelessWidget {
  final String query;
  final TextEditingController controller;
  final ValueChanged<String> onQueryChanged;
  final String selectedType;
  final List<String> types;
  final ValueChanged<String> onTypeChanged;
  final bool savedOnly;
  final ValueChanged<bool> onSavedOnlyChanged;

  const _TaskDiscoveryControls({required this.query, required this.controller, required this.onQueryChanged, required this.selectedType, required this.types, required this.onTypeChanged, required this.savedOnly, required this.onSavedOnlyChanged});

  @override
  Widget build(BuildContext context) {
    final copy = AppPreferences.instance;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ZolaPanel(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: controller,
            onChanged: onQueryChanged,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: copy.text('Search loaded tasks', 'Sakani ntchito zomwe zili pano'),
              labelText: copy.text('Search by task or sponsor', 'Sakani ntchito kapena wothandizira'),
              suffixIcon: query.isEmpty ? null : IconButton(tooltip: 'Clear search', onPressed: () { controller.clear(); onQueryChanged(''); }, icon: const Icon(Icons.close_rounded)),
            ),
          ),
          const SizedBox(height: 9),
          Wrap(spacing: 7, runSpacing: 4, children: [
            FilterChip(label: Text(copy.text('All types', 'Mitundu yonse')), selected: selectedType == 'all', onSelected: (_) => onTypeChanged('all')),
            for (final type in types)
              FilterChip(label: Text(_taskTypeLabel(type)), selected: selectedType == type, onSelected: (_) => onTypeChanged(type)),
            FilterChip(avatar: Icon(savedOnly ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, size: 17), label: Text(copy.text('Saved', 'Zosungidwa')), selected: savedOnly, onSelected: onSavedOnlyChanged),
          ]),
          Text(copy.text('Saved tasks are stored on this device. Search covers the tasks currently loaded for your account.', 'Ntchito zosungidwa zimasungidwa pa chipangizochi. Kusaka kumayang’ana ntchito zomwe zalowetsedwa pano.'), style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}

class _Blocked implements Exception {
  final String message;
  final String? code;
  _Blocked(this.message, this.code);
}

class _InProgressCard extends StatelessWidget {
  final Map<String, dynamic> task;
  final VoidCallback onTap;
  const _InProgressCard({required this.task, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final terms = (task['terms'] ?? {}) as Map<String, dynamic>;
    final taskType = terms['task_type'] as String? ?? '';
    final status = task['status'] as String;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ZolaPanel(
        padding: EdgeInsets.zero,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 17, vertical: 8),
          leading: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.pending_actions_outlined, color: ZolaPalette.forest),
          ),
          title: Text((terms['title'] ?? 'Task') as String, style: Theme.of(context).textTheme.titleMedium),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text((status == 'submitted' ? 'Awaiting verification' : 'In progress') + '  ·  ' + Money.fromJson(task['reward']).format()),
          ),
          trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 15, color: ZolaPalette.muted),
          onTap: onTap,
        ),
      ),
    );
  }
}

class _TaskQuotaPanel extends StatelessWidget {
  final int usedToday;
  final int dailyLimit;
  final int remainingToday;
  final String? membershipName;
  final String? resetsAt;
  final Map<String, dynamic>? payoutProgress;

  const _TaskQuotaPanel({
    required this.usedToday,
    required this.dailyLimit,
    required this.remainingToday,
    required this.membershipName,
    required this.resetsAt,
    required this.payoutProgress,
  });

  @override
  Widget build(BuildContext context) {
    final progress = dailyLimit <= 0 ? 0.0 : (usedToday / dailyLimit).clamp(0.0, 1.0).toDouble();
    final reset = resetsAt == null ? null : DateTime.tryParse(resetsAt!)?.toLocal();
    final resetLabel = reset == null ? null : TimeOfDay.fromDateTime(reset).format(context);
    final rewardCurrency = payoutProgress?['currency'] as String?;
    final weeklyTarget = (payoutProgress?['weekly_target_minor'] as num?)?.toInt();
    final weeklyActual = (payoutProgress?['last_7_days_minor'] as num?)?.toInt() ?? 0;
    final weeklyProgress = weeklyTarget == null || weeklyTarget <= 0 ? 0.0 : (weeklyActual / weeklyTarget).clamp(0.0, 1.0).toDouble();

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: ZolaPanel(
        color: const Color(0xFFF5F3EA),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.today_outlined, color: ZolaPalette.forest, size: 19),
            const SizedBox(width: 8),
            Expanded(child: Text(membershipName == null ? 'Today’s task allowance' : '$membershipName task allowance',
                style: Theme.of(context).textTheme.titleMedium)),
            Text('$usedToday / $dailyLimit', style: const TextStyle(color: ZolaPalette.forest, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 8,
              backgroundColor: Colors.white,
              color: remainingToday == 0 ? ZolaPalette.brass : ZolaPalette.forest,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            remainingToday == 0
                ? 'You have used today’s allowance. It refreshes at midnight UTC.'
                : '$remainingToday ' + (remainingToday == 1 ? 'task' : 'tasks') + ' remaining today' + (resetLabel == null ? '' : ' · resets at $resetLabel') + '.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 5),
          const Text(
            'This is an acceptance limit, not an earnings target. Tasks depend on live, funded campaigns.',
            style: TextStyle(color: ZolaPalette.muted, fontSize: 11, height: 1.4),
          ),
          if (payoutProgress != null && rewardCurrency != null && weeklyTarget != null) ...[
            const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Divider(height: 1)),
            Row(children: [
              const Expanded(child: Text('Verified rewards · last 7 days', style: TextStyle(color: ZolaPalette.ink, fontSize: 12, fontWeight: FontWeight.w700))),
              Text(Money(weeklyActual, rewardCurrency).format() + ' / ' + Money(weeklyTarget, rewardCurrency).format(),
                  style: const TextStyle(color: ZolaPalette.forest, fontSize: 11, fontWeight: FontWeight.w800)),
            ]),
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: weeklyProgress,
                minHeight: 7,
                backgroundColor: Colors.white,
                color: ZolaPalette.forest,
              ),
            ),
            const SizedBox(height: 6),
            const Text('The weekly marker is a guide, not a promise. Only verified tasks create rewards.',
                style: TextStyle(color: ZolaPalette.muted, fontSize: 11, height: 1.4)),
          ],
        ]),
      ),
    );
  }
}

class _CampaignCard extends StatefulWidget {
  final Map<String, dynamic> campaign;
  final VoidCallback onAccepted;
  final bool canAccept;
  final bool requiresIdentity;
  final bool demoOnly;
  final VoidCallback onVerify;
  final bool isSaved;
  final VoidCallback onToggleSaved;
  const _CampaignCard({
    super.key,
    required this.campaign,
    required this.onAccepted,
    required this.canAccept,
    required this.requiresIdentity,
    required this.demoOnly,
    required this.onVerify,
    required this.isSaved,
    required this.onToggleSaved,
  });
  @override
  State<_CampaignCard> createState() => _CampaignCardState();
}

class _CampaignCardState extends State<_CampaignCard> {
  final String _idempotencyKey = const Uuid().v4();
  bool _busy = false;

  Future<void> _accept() async {
    final campaign = widget.campaign;
    final disclosure = campaign['payout_disclosure'] as Map<String, dynamic>?;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(campaign['title'] as String),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Sponsored by ' + (campaign['sponsor'] as String)),
            const SizedBox(height: 10),
            Text('Reward if verified: ' + Money.fromJson(campaign['reward']).format(),
                style: const TextStyle(color: ZolaPalette.forest, fontWeight: FontWeight.w800)),
            Text('Estimated time: ' + campaign['time_limit_minutes'].toString() + ' minutes'),
            const SizedBox(height: 14),
            Text(campaign['instructions'] as String),
            if (disclosure != null) ...[
              const SizedBox(height: 14),
              Text('Minimum payout: ' + Money.fromJson(disclosure['minimum']).format() +
                  '. Any payout fees will be shown before you confirm a withdrawal.'),
            ],
            const SizedBox(height: 14),
            const Text('A reward is posted only after the submitted task is verified.'),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Accept task')),
        ],
      ),
    );
    if (accepted != true) return;

    setState(() => _busy = true);
    try {
      await ApiClient.instance.post(
        '/tasks/' + campaign['campaign_id'].toString() + '/assign',
        {},
        _idempotencyKey,
      );
      widget.onAccepted();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendly(e))));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final campaign = widget.campaign;
    final title = (campaign['title'] ?? 'Campaign task').toString();
    final sponsor = (campaign['sponsor'] ?? 'Verified campaign').toString();
    final taskType = campaign['task_type'] as String? ?? '';
    final instructions = (campaign['instructions'] ?? '').toString();
    final imageAsset = ExploreAssets.forCampaign(campaign);

    return ZolaPanel(
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _CampaignArtwork(
          assetPath: imageAsset,
          taskType: taskType,
          title: title,
          demoOnly: widget.demoOnly,
          isSaved: widget.isSaved,
          onToggleSaved: widget.onToggleSaved,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Sponsored by $sponsor', style: Theme.of(context).textTheme.bodyMedium),
            if (widget.demoOnly) ...[
              const SizedBox(height: 9),
              Text(instructions, style: const TextStyle(color: ZolaPalette.muted, fontSize: 12, height: 1.45)),
            ],
            const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider(height: 1)),
            Row(children: [
              const Icon(Icons.schedule_rounded, size: 16, color: ZolaPalette.muted),
              const SizedBox(width: 6),
              Text('${campaign['time_limit_minutes']} min', style: Theme.of(context).textTheme.bodyMedium),
              const Spacer(),
              Text(widget.demoOnly ? 'DEMO VALUE' : 'IF VERIFIED', style: const TextStyle(color: ZolaPalette.muted, fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
              const SizedBox(width: 8),
              Text(Money.fromJson(campaign['reward']).format(), style: const TextStyle(color: ZolaPalette.forest, fontSize: 17, fontWeight: FontWeight.w800)),
            ]),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _busy
                    ? null
                    : widget.demoOnly
                        ? null
                        : widget.requiresIdentity
                            ? widget.onVerify
                            : widget.canAccept
                                ? _accept
                                : null,
                child: _busy
                    ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2, color: ZolaPalette.surface))
                    : Text(widget.demoOnly ? 'Preview only · no payout' : widget.requiresIdentity ? 'Verify identity to accept' : widget.canAccept ? 'Review task' : 'Daily task limit reached'),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _CampaignArtwork extends StatelessWidget {
  final String? assetPath;
  final String taskType;
  final String title;
  final bool demoOnly;
  final bool isSaved;
  final VoidCallback onToggleSaved;

  const _CampaignArtwork({
    required this.assetPath,
    required this.taskType,
    required this.title,
    required this.demoOnly,
    required this.isSaved,
    required this.onToggleSaved,
  });

  IconData get _icon => switch (taskType) {
        'survey_answers' => Icons.forum_outlined,
        'manual_review' => Icons.rate_review_outlined,
        'provider_callback' => Icons.open_in_new_rounded,
        _ => Icons.campaign_outlined,
      };

  Widget _placeholder() => Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [ZolaPalette.forestSoft, ZolaPalette.forest],
          ),
        ),
        child: Stack(fit: StackFit.expand, children: [
          Positioned(
            top: -44,
            right: -16,
            child: Container(
              width: 170,
              height: 170,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: .08),
              ),
            ),
          ),
          Positioned(
            right: 24,
            bottom: -12,
            child: Icon(_icon, size: 118, color: Colors.white.withValues(alpha: .13)),
          ),
          Positioned(
            left: 22,
            top: 30,
            child: Icon(Icons.auto_awesome_rounded, size: 25, color: ZolaPalette.brass.withValues(alpha: .85)),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        child: SizedBox(
          height: 172,
          width: double.infinity,
          child: Stack(fit: StackFit.expand, children: [
            if (assetPath == null)
              _placeholder()
            else
              Image.asset(assetPath!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _placeholder()),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black.withValues(alpha: .08), Colors.black.withValues(alpha: .68)],
                ),
              ),
            ),
            Positioned(
              top: 12,
              left: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: demoOnly ? ZolaPalette.brass : Colors.white.withValues(alpha: .94),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  demoOnly ? 'SAMPLE PREVIEW' : _taskTypeLabel(taskType).toUpperCase(),
                  style: const TextStyle(color: ZolaPalette.forest, fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: .8),
                ),
              ),
            ),
            Positioned(
              top: 7,
              right: 8,
              child: IconButton.filled(
                tooltip: isSaved ? 'Remove saved task' : 'Save task',
                onPressed: onToggleSaved,
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: .94),
                  foregroundColor: ZolaPalette.forest,
                  minimumSize: const Size(38, 38),
                ),
                icon: Icon(isSaved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, size: 20),
              ),
            ),
            Positioned(
              left: 17,
              right: 17,
              bottom: 15,
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 18, height: 1.15, fontWeight: FontWeight.w800),
              ),
            ),
          ]),
        ),
      );
}
class TaskDetailScreen extends StatefulWidget {
  final Map<String, dynamic> assignment;
  const TaskDetailScreen({super.key, required this.assignment});
  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  final _answer = TextEditingController();
  final String _idempotencyKey = const Uuid().v4();
  bool _busy = false;
  String? _message;
  bool _submitted = false;

  Future<void> _submit() async {
    if (_answer.text.trim().isEmpty) {
      setState(() => _message = 'Add your response before submitting.');
      return;
    }
    setState(() { _busy = true; _message = null; });
    try {
      await ApiClient.instance.post(
        '/tasks/' + widget.assignment['id'].toString() + '/submission',
        {'evidence': {'answers': {'q1': _answer.text.trim()}}, 'client_build': '1.0.0'},
        _idempotencyKey,
      );
      _submitted = true;
      _message = 'Your response has been received. A reward is posted only if the work passes verification.';
    } catch (e) {
      _message = friendly(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.assignment;
    final terms = (task['terms'] ?? {}) as Map<String, dynamic>;
    final taskType = terms['task_type'] as String? ?? '';
    final title = (terms['title'] ?? 'Task').toString();
    final instructions = (terms['instructions'] ?? '').toString();
    final isProviderTask = taskType == 'provider_callback';

    return Scaffold(
      appBar: AppBar(title: const Text('Task details')),
      body: ListView(padding: const EdgeInsets.all(22), children: [
        Text(title, style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text(instructions, style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 12),
        const Text('The amount below is the campaign reward for this task. It is not credited until the work is verified.', style: TextStyle(color: ZolaPalette.muted, fontSize: 12, height: 1.4)),
        const SizedBox(height: 18),
        ZolaPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Reward if verified', style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 5),
          Text(Money.fromJson(task['reward']).format(), style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 12),
          ZolaStatusPill(label: 'Due ' + (task['expires_at'] as String)),
        ])),
        const SizedBox(height: 18),
        if (isProviderTask && task['status'] == 'assigned')
          const ZolaEmptyState(
            icon: Icons.open_in_new_rounded,
            title: 'Partner step not ready',
            detail: 'This campaign needs a secure provider connection that is not active in this app yet. Do not submit unrelated information.',
          )
        else if (task['status'] == 'assigned' && !_submitted)
          _AnimatedQuestionnaireFlow(
            controller: _answer,
            taskType: taskType,
            onSubmit: _submit,
            busy: _busy,
          )
        else
          ZolaStatusPill(label: _submitted ? 'Awaiting verification' : _statusLabel(task['status'] as String), positive: _submitted || task['status'] == 'settled'),
        if (_message != null) Padding(
          padding: const EdgeInsets.only(top: 14),
          child: ZolaPanel(child: Text(_message!, style: Theme.of(context).textTheme.bodyMedium)),
        ),
      ]),
    );
  }
}

class _AnimatedQuestionnaireFlow extends StatefulWidget {
  final TextEditingController controller;
  final String taskType;
  final VoidCallback onSubmit;
  final bool busy;

  const _AnimatedQuestionnaireFlow({
    required this.controller,
    required this.taskType,
    required this.onSubmit,
    required this.busy,
  });

  @override
  State<_AnimatedQuestionnaireFlow> createState() => _AnimatedQuestionnaireFlowState();
}

class _AnimatedQuestionnaireFlowState extends State<_AnimatedQuestionnaireFlow> {
  int _step = 0;
  int _direction = 1;
  String? _validationMessage;

  void _goTo(int next) {
    setState(() {
      _direction = next >= _step ? 1 : -1;
      _step = next;
      _validationMessage = null;
    });
  }

  void _reviewResponse() {
    if (widget.controller.text.trim().isEmpty) {
      setState(() => _validationMessage = 'Write a response before you continue.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    _goTo(2);
  }

  Widget _stepContent(BuildContext context) {
    switch (_step) {
      case 0:
        return Column(
          key: const ValueKey('brief'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(width: 38, height: 38, decoration: BoxDecoration(color: ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(12)), child: const Icon(Icons.fact_check_outlined, color: ZolaPalette.forest, size: 20)),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('A calm, guided flow', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 3),
                Text('Read · respond · review', style: Theme.of(context).textTheme.bodyMedium),
              ])),
            ]),
            const SizedBox(height: 16),
            const Text('Take a moment to read the campaign brief above. Then share only the feedback requested for this task.', style: TextStyle(color: ZolaPalette.ink, fontSize: 13, height: 1.5)),
            const SizedBox(height: 12),
            const Text('Your response is reviewed as part of this task. Rewards are credited only after the work is verified.', style: TextStyle(color: ZolaPalette.muted, fontSize: 12, height: 1.45)),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: () => _goTo(1),
              icon: const Icon(Icons.arrow_forward_rounded),
              label: const Text('Start questionnaire'),
            ),
          ],
        );
      case 1:
        return Column(
          key: const ValueKey('answer'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.taskType == 'survey_answers' ? 'Share your survey response' : 'Share your feedback', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text('Use your own words and answer the task brief directly.', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 14),
            TextField(
              controller: widget.controller,
              minLines: 5,
              maxLines: 8,
              maxLength: 1200,
              decoration: const InputDecoration(
                labelText: 'Your response',
                hintText: 'Write your answer here…',
                alignLabelWithHint: true,
              ),
            ),
            if (_validationMessage != null) Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_validationMessage!, style: const TextStyle(color: ZolaPalette.danger, fontSize: 12)),
            ),
            const SizedBox(height: 10),
            Row(children: [
              TextButton.icon(onPressed: () => _goTo(0), icon: const Icon(Icons.arrow_back_rounded), label: const Text('Back')),
              const Spacer(),
              FilledButton.icon(onPressed: _reviewResponse, icon: const Icon(Icons.visibility_outlined), label: const Text('Review response')),
            ]),
          ],
        );
      default:
        return Column(
          key: const ValueKey('review'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Review your response', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text('Make sure it answers the brief before sending.', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 13),
            Container(
              constraints: const BoxConstraints(maxHeight: 170),
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: ZolaPalette.canvas, borderRadius: BorderRadius.circular(14)),
              child: SingleChildScrollView(child: Text(widget.controller.text.trim(), style: const TextStyle(color: ZolaPalette.ink, fontSize: 13, height: 1.5))),
            ),
            const SizedBox(height: 11),
            const Text('The submission is checked before any campaign reward is credited.', style: TextStyle(color: ZolaPalette.muted, fontSize: 12, height: 1.45)),
            const SizedBox(height: 12),
            Row(children: [
              TextButton.icon(onPressed: () => _goTo(1), icon: const Icon(Icons.edit_outlined), label: const Text('Edit')),
              const Spacer(),
              FilledButton.icon(
                onPressed: widget.busy ? null : widget.onSubmit,
                icon: widget.busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: ZolaPalette.surface)) : const Icon(Icons.send_rounded),
                label: Text(widget.busy ? 'Sending…' : 'Submit response'),
              ),
            ]),
          ],
        );
    }
  }

  @override
  Widget build(BuildContext context) => ZolaPanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(widget.taskType == 'survey_answers' ? 'Questionnaire' : 'Guided response', style: const TextStyle(color: ZolaPalette.ink, fontSize: 14, fontWeight: FontWeight.w800))),
            Text('STEP ${_step + 1} OF 3', style: const TextStyle(color: ZolaPalette.forestSoft, fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 1.1)),
          ]),
          const SizedBox(height: 9),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: (_step + 1) / 3),
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => LinearProgressIndicator(
                value: value,
                minHeight: 6,
                backgroundColor: ZolaPalette.brassSoft,
                color: ZolaPalette.forest,
              ),
            ),
          ),
          const SizedBox(height: 17),
          AnimatedSize(
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOutCubic,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 320),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) {
                final position = Tween<Offset>(
                  begin: Offset(.07 * _direction, 0),
                  end: Offset.zero,
                ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic));
                return FadeTransition(opacity: animation, child: SlideTransition(position: position, child: child));
              },
              child: _stepContent(context),
            ),
          ),
        ]),
      );
}
