import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/app_preferences.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

class HelpSupportScreen extends StatefulWidget {
  const HelpSupportScreen({super.key});

  @override
  State<HelpSupportScreen> createState() => _HelpSupportScreenState();
}

class _HelpSupportScreenState extends State<HelpSupportScreen> {
  late Future<List<dynamic>> _future = _load();
  bool _creating = false;
  String _faqSearch = '';

  static const _faqs = <_HelpFaq>[
    _HelpFaq('When do task rewards appear?', 'Rewards are credited only after campaign work is verified. Each task shows its sponsor and reward before you accept it.', 'Kodi mphotho za ntchito zimawoneka liti?', 'Mphotho imalembedwa pokhapokha ntchito ya kampeni itatsimikiziridwa. Ntchito iliyonse imasonyeza wothandizira ndi mphotho musanavomereze.'),
    _HelpFaq('Why can’t I see any tasks?', 'Tasks appear when approved, funded campaigns are available in your country. Check your account setup and try Explore again later.', 'Chifukwa chiyani sindikuona ntchito?', 'Ntchito zimawoneka kampeni yovomerezeka ndi yolipiridwa ikapezeka m’dziko lanu. Onani makonzedwe a akaunti ndipo yesaninso nthawi ina.'),
    _HelpFaq('Does membership guarantee earnings?', 'No. Membership is separate from rewards. It can set the daily task acceptance limit, but it never guarantees tasks, reward amounts or income.', 'Kodi umembala umatsimikizira ndalama?', 'Ayi. Umembala ndi wosiyana ndi mphotho. Ungakhudze kuchuluka kwa ntchito zomwe mungavomereze patsiku koma suonetsetsa kuti ntchito kapena ndalama zilipo.'),
    _HelpFaq('How is the withdrawal minimum set?', 'Your Rewards page shows the current minimum for your active rank and market. Fees and the amount you receive are shown before you confirm a payout.', 'Kodi ndalama zochepa zochotsa zimayikidwa bwanji?', 'Tsamba la Mphotho limasonyeza ndalama zochepa zaudindo wanu ndi msika wanu. Ndalama zolipirira ndi zomwe mudzalandire zimaonekera musanatsimikizire.'),
    _HelpFaq('When are payouts processed?', 'Payment partners receive payout requests on weekdays from 8:00 a.m. to 4:00 p.m. Malawi time. Requests can be submitted at any time.', 'Kodi ndalama zimatumizidwa liti?', 'Opereka malipiro amalandira zopempha masiku a ntchito kuyambira 8 koloko m\u0027mawa mpaka 4 koloko masana, nthawi ya Malawi. Mungapemphe nthawi iliyonse.'),
    _HelpFaq('Where should I send my identity documents?', 'Never send identity documents through chat or email. If identity verification is available, submit documents only through the secure provider opened from Account.', 'Kodi nditumize kuti zikalata zanga?', 'Musatumize zikalata za chizindikiritso pa macheza kapena imelo. Gwiritsani ntchito wothandizira wotetezeka amene amatsegulidwa mu Akaunti.'),
    _HelpFaq('How do referral rewards work?', 'A referral reward is considered only after your referred person makes their first settled membership payment. Joining alone does not qualify.', 'Kodi mphotho yotumiza munthu imagwira bwanji?', 'Mphotho imaganiziridwa pokhapokha munthu amene mwatumiza atalipira umembala wake koyamba ndipo malipirowo atsimikizika. Kungolembetsa sikokwanira.'),
  ];

  Future<List<dynamic>> _load() async =>
      await ApiClient.instance.get('/me/support') as List<dynamic>;

  Future<void> _refresh() async {
    final next = _load();
    setState(() => _future = next);
    try { await next; } catch (_) {}
  }

  List<_HelpFaq> _visibleFaqs(AppPreferences copy) => _faqs.where((item) {
        final query = _faqSearch.trim().toLowerCase();
        return query.isEmpty || item.question(copy).toLowerCase().contains(query) || item.answer(copy).toLowerCase().contains(query);
      }).toList();

  Widget _faqSearchField(AppPreferences copy) => ZolaPanel(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        child: TextField(
          onChanged: (value) => setState(() => _faqSearch = value),
          decoration: InputDecoration(
            border: InputBorder.none,
            prefixIcon: const Icon(Icons.search_rounded),
            hintText: copy.text('Search help topics', 'Sakani mitu yothandizira'),
            labelText: copy.text('Search the Help Centre', 'Sakani mu malo othandizira'),
          ),
        ),
      );

  Widget _faqList(AppPreferences copy) {
    final items = _visibleFaqs(copy);
    if (items.isEmpty) {
      return ZolaEmptyState(
        icon: Icons.search_off_rounded,
        title: copy.text('No matching answers', 'Palibe yankho lofanana'),
        detail: copy.text('Try another word or send a support request.', 'Yesani mawu ena kapena tumizani pempho lothandizira.'),
      );
    }
    return ZolaPanel(
      padding: EdgeInsets.zero,
      child: Column(children: [
        for (var i = 0; i < items.length; i++) ...[
          ExpansionTile(
            leading: const Icon(Icons.help_outline_rounded, color: ZolaPalette.forest),
            title: Text(items[i].question(copy), style: Theme.of(context).textTheme.titleMedium),
            childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(items[i].answer(copy), style: Theme.of(context).textTheme.bodyMedium)],
          ),
          if (i < items.length - 1) const Divider(height: 1, indent: 16, endIndent: 16),
        ],
      ]),
    );
  }

  Future<void> _newRequest() async {
    final request = await showDialog<_SupportDraft>(
      context: context,
      builder: (context) => const _SupportRequestDialog(),
    );
    if (request == null) return;
    setState(() => _creating = true);
    try {
      final ticket = await ApiClient.instance.post('/support/cases', {
        'category': request.category,
        'subject': request.subject,
        'message': request.message,
      }) as Map<String, dynamic>;
      if (!mounted) return;
      await _openCase(ticket['id'] as String);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendly(e))));
    } finally {
      if (mounted) {
        setState(() => _creating = false);
        await _refresh();
      }
    }
  }

  Future<void> _openCase(String id) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => SupportCaseScreen(caseId: id)));
    if (mounted) await _refresh();
  }

  String _date(dynamic value) {
    if (value is! String) return '';
    final date = DateTime.tryParse(value)?.toLocal();
    if (date == null) return '';
    return date.year.toString() + '-' + date.month.toString().padLeft(2, '0') + '-' + date.day.toString().padLeft(2, '0');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: ZolaPalette.canvas,
        appBar: AppBar(title: const Text('Help & support')),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _creating ? null : _newRequest,
          backgroundColor: ZolaPalette.forest,
          foregroundColor: Colors.white,
          icon: _creating
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.add_comment_outlined),
          label: Text(_creating ? 'Sending…' : 'New request'),
        ),
        body: FutureBuilder<List<dynamic>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done && !snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError || !snapshot.hasData) {
              final copy = AppPreferences.instance;
              return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 28), children: [
                ZolaPageIntro(
                  eyebrow: copy.text('We’re here to help', 'Tili pano kukuthandizani'),
                  title: copy.text('Help Centre', 'Malo othandizira'),
                  subtitle: copy.text('Search clear answers or send a private request to our support team.', 'Sakani mayankho kapena tumizani pempho lachinsinsi ku gulu lathu.'),
                ),
                _faqSearchField(copy),
                const ZolaSectionHeading('Quick answers'),
                _faqList(copy),
                const SizedBox(height: 14),
                ZolaEmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'Support requests are unavailable',
                  detail: friendly(snapshot.error ?? Exception('Please try again.')),
                  action: OutlinedButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh), label: const Text('Try again')),
                ),
              ]);
            }
            final cases = snapshot.data!;
            return RefreshIndicator(
              color: ZolaPalette.forest,
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 92),
                children: [
                  const ZolaPageIntro(
                    eyebrow: 'We’re here to help',
                    title: 'Help & support',
                    subtitle: 'Send a request and continue the conversation here. Your request stays linked to your account.',
                  ),
                  ZolaPanel(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: const [
                      Icon(Icons.lock_outline_rounded, color: ZolaPalette.forest),
                      SizedBox(width: 11),
                      Expanded(child: Text(
                        'For your safety, never send passwords, full account numbers, or identity documents in a support message. Identity documents are handled only through the secure verification provider.',
                        style: TextStyle(color: ZolaPalette.ink, fontSize: 13, height: 1.45),
                      )),
                    ]),
                  ),
                  const ZolaSectionHeading('Search the Help Centre'),
                  _faqSearchField(AppPreferences.instance),
                  const ZolaSectionHeading('Quick answers'),
                  _faqList(AppPreferences.instance),
                  const ZolaSectionHeading('Your requests'),
                  if (cases.isEmpty)
                    const ZolaEmptyState(
                      icon: Icons.forum_outlined,
                      title: 'No support requests yet',
                      detail: 'If something is unclear or not working, send us a message and we’ll follow up here.',
                    )
                  else
                    ...cases.map((raw) {
                      final item = (raw as Map).cast<String, dynamic>();
                      final state = item['state'] as String? ?? 'open';
                      final preview = item['last_message'] as String? ?? 'Open this request to view the conversation.';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: ZolaPanel(
                          padding: EdgeInsets.zero,
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                            leading: Container(
                              width: 42, height: 42,
                              decoration: BoxDecoration(color: ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(14)),
                              child: Icon(_categoryIcon(item['category'] as String? ?? ''), color: ZolaPalette.forest),
                            ),
                            title: Text(item['subject'] as String? ?? 'Support request', maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Text(preview, maxLines: 2, overflow: TextOverflow.ellipsis),
                            ),
                            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                              _CaseState(state: state),
                              const SizedBox(height: 5),
                              Text(_date(item['opened_at']), style: const TextStyle(fontSize: 10, color: ZolaPalette.muted)),
                            ]),
                            onTap: () => _openCase(item['id'] as String),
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

IconData _categoryIcon(String category) {
  switch (category) {
    case 'task':
    case 'appeal': return Icons.task_alt_rounded;
    case 'payout': return Icons.account_balance_wallet_outlined;
    case 'kyc': return Icons.verified_user_outlined;
    case 'membership': return Icons.workspace_premium_outlined;
    default: return Icons.help_outline_rounded;
  }
}

class _CaseState extends StatelessWidget {
  final String state;
  const _CaseState({required this.state});

  @override
  Widget build(BuildContext context) {
    final waiting = state == 'waiting_user';
    final closed = state == 'closed' || state == 'resolved';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: closed ? ZolaPalette.canvas : waiting ? ZolaPalette.brassSoft : const Color(0xFFE6F0E9),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        state.replaceAll('_', ' '),
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: closed ? ZolaPalette.muted : ZolaPalette.forest),
      ),
    );
  }
}

class _SupportDraft {
  final String category;
  final String subject;
  final String message;
  const _SupportDraft(this.category, this.subject, this.message);
}

class _SupportRequestDialog extends StatefulWidget {
  const _SupportRequestDialog();

  @override
  State<_SupportRequestDialog> createState() => _SupportRequestDialogState();
}

class _SupportRequestDialogState extends State<_SupportRequestDialog> {
  final _formKey = GlobalKey<FormState>();
  final _subject = TextEditingController();
  final _message = TextEditingController();
  String _category = 'other';

  @override
  void dispose() {
    _subject.dispose();
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('New support request'),
        content: SizedBox(
          width: 460,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                DropdownButtonFormField<String>(
                  value: _category,
                  decoration: const InputDecoration(labelText: 'What do you need help with?'),
                  items: const [
                    DropdownMenuItem(value: 'task', child: Text('A task or task decision')),
                    DropdownMenuItem(value: 'appeal', child: Text('Appeal a task decision')),
                    DropdownMenuItem(value: 'kyc', child: Text('Identity verification')),
                    DropdownMenuItem(value: 'payout', child: Text('A payout')),
                    DropdownMenuItem(value: 'membership', child: Text('Membership')),
                    DropdownMenuItem(value: 'complaint', child: Text('Feedback or complaint')),
                    DropdownMenuItem(value: 'other', child: Text('Something else')),
                  ],
                  onChanged: (value) => setState(() => _category = value ?? 'other'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _subject,
                  maxLength: 160,
                  decoration: const InputDecoration(labelText: 'Subject'),
                  validator: (value) => (value?.trim().length ?? 0) < 3 ? 'Enter a short subject.' : null,
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _message,
                  minLines: 3,
                  maxLines: 5,
                  maxLength: 4000,
                  decoration: const InputDecoration(labelText: 'How can we help?'),
                  validator: (value) => (value?.trim().isEmpty ?? true) ? 'Add a message for the support team.' : null,
                ),
              ]),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (!_formKey.currentState!.validate()) return;
              Navigator.pop(context, _SupportDraft(_category, _subject.text.trim(), _message.text.trim()));
            },
            child: const Text('Send request'),
          ),
        ],
      );
}

class SupportCaseScreen extends StatefulWidget {
  final String caseId;
  const SupportCaseScreen({super.key, required this.caseId});

  @override
  State<SupportCaseScreen> createState() => _SupportCaseScreenState();
}

class _SupportCaseScreenState extends State<SupportCaseScreen> {
  late Future<Map<String, dynamic>> _future = _load();
  final _message = TextEditingController();
  bool _sending = false;

  Future<Map<String, dynamic>> _load() async =>
      await ApiClient.instance.get('/me/support/' + widget.caseId) as Map<String, dynamic>;

  Future<void> _refresh() async {
    final next = _load();
    setState(() => _future = next);
    try { await next; } catch (_) {}
  }

  Future<void> _send() async {
    final text = _message.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await ApiClient.instance.post('/me/support/' + widget.caseId + '/messages', {'message': text});
      _message.clear();
      await _refresh();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendly(e))));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _date(dynamic value) {
    if (value is! String) return '';
    final date = DateTime.tryParse(value)?.toLocal();
    if (date == null) return '';
    return date.month.toString().padLeft(2, '0') + '/' + date.day.toString().padLeft(2, '0') + ' ' +
        date.hour.toString().padLeft(2, '0') + ':' + date.minute.toString().padLeft(2, '0');
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: ZolaPalette.canvas,
        appBar: AppBar(title: const Text('Support request')),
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
                  title: 'Conversation unavailable',
                  detail: friendly(snapshot.error ?? Exception('Please try again.')),
                  action: OutlinedButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh), label: const Text('Try again')),
                ),
              );
            }
            final data = snapshot.data!;
            final ticket = (data['case'] as Map).cast<String, dynamic>();
            final messages = (data['messages'] as List? ?? const []).cast<Map<String, dynamic>>();
            final closed = ticket['state'] == 'closed';
            return Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                child: ZolaPanel(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(ticket['subject'] as String? ?? 'Support request', style: Theme.of(context).textTheme.titleLarge)),
                      _CaseState(state: ticket['state'] as String? ?? 'open'),
                    ]),
                    const SizedBox(height: 7),
                    Text((ticket['category'] as String? ?? 'other').replaceAll('_', ' ') + ' · Opened ' + _date(ticket['opened_at']), style: Theme.of(context).textTheme.bodyMedium),
                  ]),
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  color: ZolaPalette.forest,
                  onRefresh: _refresh,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
                    children: messages.map((item) {
                      final mine = item['sender_type'] == 'user';
                      return Align(
                        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 620),
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
                          decoration: BoxDecoration(
                            color: mine ? ZolaPalette.forest : ZolaPalette.surface,
                            borderRadius: BorderRadius.circular(17),
                            border: mine ? null : Border.all(color: ZolaPalette.line),
                          ),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(mine ? 'You' : 'Zola Support', style: TextStyle(color: mine ? ZolaPalette.brass : ZolaPalette.forest, fontSize: 11, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 5),
                            Text(item['body'] as String? ?? '', style: TextStyle(color: mine ? Colors.white : ZolaPalette.ink, height: 1.45)),
                            const SizedBox(height: 5),
                            Text(_date(item['created_at']), style: TextStyle(color: mine ? Colors.white70 : ZolaPalette.muted, fontSize: 10)),
                          ]),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
              if (!closed)
                SafeArea(
                  top: false,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    decoration: const BoxDecoration(color: ZolaPalette.surface, border: Border(top: BorderSide(color: ZolaPalette.line))),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Expanded(
                        child: TextField(
                          controller: _message,
                          minLines: 1,
                          maxLines: 4,
                          maxLength: 4000,
                          decoration: const InputDecoration(hintText: 'Write a reply…', counterText: ''),
                          onSubmitted: (_) => _send(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        onPressed: _sending ? null : _send,
                        style: IconButton.styleFrom(backgroundColor: ZolaPalette.forest, foregroundColor: Colors.white),
                        icon: _sending
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.send_rounded),
                      ),
                    ]),
                  ),
                ),
            ]);
          },
        ),
      );
}
class _HelpFaq {
  final String questionEnglish;
  final String answerEnglish;
  final String questionChichewa;
  final String answerChichewa;

  const _HelpFaq(this.questionEnglish, this.answerEnglish, this.questionChichewa, this.answerChichewa);

  String question(AppPreferences copy) => copy.text(questionEnglish, questionChichewa);
  String answer(AppPreferences copy) => copy.text(answerEnglish, answerChichewa);
}
