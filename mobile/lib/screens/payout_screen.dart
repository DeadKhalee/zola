import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../core/api_client.dart';
import '../core/money.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

/// Quote first (fee, net and timing shown), then explicit confirm.
class PayoutScreen extends StatefulWidget {
  final Money available;
  final Money? minimum;
  const PayoutScreen({super.key, required this.available, this.minimum});
  @override
  State<PayoutScreen> createState() => _PayoutScreenState();
}

class _PayoutScreenState extends State<PayoutScreen> {
  final _amount = TextEditingController();
  final _account = TextEditingController();
  List<dynamic> _destinations = [];
  String? _destinationId;
  Map<String, dynamic>? _quote;
  Map<String, dynamic>? _result;
  String _quoteKey = const Uuid().v4();
  String _confirmKey = const Uuid().v4();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadDestinations();
  }

  @override
  void dispose() {
    _amount.dispose();
    _account.dispose();
    super.dispose();
  }

  Future<void> _loadDestinations() async {
    try {
      final destinations = await ApiClient.instance.get('/me/payout-destinations') as List;
      if (!mounted) return;
      setState(() {
        _destinations = destinations;
        _destinationId = destinations.isNotEmpty ? destinations.first['id'] as String : null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendly(e));
    }
  }

  Future<void> _addDestination() async {
    setState(() { _busy = true; _error = null; });
    try {
      await ApiClient.instance.post('/me/payout-destinations', {
        'destination_type': 'mobile_money',
        'account_ref': _account.text.trim(),
      });
      _account.clear();
      await _loadDestinations();
    } catch (e) {
      _error = friendly(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _getQuote() async {
    final minor = Money.parseMajor(_amount.text, widget.available.currency);
    if (minor == null || _destinationId == null) {
      setState(() => _error = 'Enter a valid amount and choose a payout destination.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      _quote = await ApiClient.instance.post(
        '/payouts/quote',
        {'destination_id': _destinationId, 'amount_minor': minor},
        _quoteKey,
      ) as Map<String, dynamic>;
    } catch (e) {
      _error = friendly(e);
      _quoteKey = const Uuid().v4();
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _confirm() async {
    setState(() { _busy = true; _error = null; });
    try {
      _result = await ApiClient.instance.post(
        '/payouts',
        {'quote_id': _quote!['id']},
        _confirmKey,
      ) as Map<String, dynamic>;
    } catch (e) {
      _error = friendly(e);
      if (e is ApiException && !e.retryable && e.status < 500) {
        _quote = null;
        _quoteKey = const Uuid().v4();
        _confirmKey = const Uuid().v4();
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  void _changeQuote() {
    setState(() {
      _quote = null;
      _quoteKey = const Uuid().v4();
      _confirmKey = const Uuid().v4();
    });
  }

  @override
  Widget build(BuildContext context) {
    final currency = widget.available.currency;
    if (_result != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Payout requested')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 650),
            child: ListView(padding: const EdgeInsets.all(22), children: [
              ZolaPanel(
                color: ZolaPalette.forest,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.check_circle_outline_rounded, color: ZolaPalette.brass, size: 32),
                  const SizedBox(height: 16),
                  const Text('Request received', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  Text('You will receive ' + Money.fromJson(_result!['net']).format(),
                      style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  Text('Reference: ' + _result!['reference'].toString(), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  Text('Status: ' + _result!['state'].toString(), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                ]),
              ),
              const SizedBox(height: 14),
              const ZolaPanel(
                child: Text('We will notify you when it is paid. If the payout fails, the full amount returns to your balance.',
                    style: TextStyle(color: ZolaPalette.muted, height: 1.5)),
              ),
              const SizedBox(height: 18),
              FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
            ]),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Withdraw')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(padding: const EdgeInsets.fromLTRB(22, 4, 22, 30), children: [
            const ZolaPageIntro(
              eyebrow: 'Payout review',
              title: 'Withdraw rewards',
              subtitle: 'Review the destination, fee and amount you will receive before confirming.',
            ),
            const SizedBox(height: 10),
            const ZolaPayoutHoursNotice(),
            ZolaPanel(
              color: ZolaPalette.forest,
              child: Row(children: [
                const Icon(Icons.account_balance_wallet_outlined, color: ZolaPalette.brass, size: 22),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Available balance', style: TextStyle(color: Colors.white70, fontSize: 11)),
                  const SizedBox(height: 3),
                  Text(widget.available.format(), style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                ])),
                if (widget.minimum != null)
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    const Text('MINIMUM', style: TextStyle(color: Colors.white70, fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 1)),
                    const SizedBox(height: 4),
                    Text(widget.minimum!.format(), style: const TextStyle(color: ZolaPalette.brass, fontSize: 12, fontWeight: FontWeight.w700)),
                  ]),
              ]),
            ),
            const ZolaSectionHeading('Payout destination'),
            if (_destinations.isEmpty)
              ZolaPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Add a mobile money number', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 5),
                Text('Use the number registered to your payout account.', style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 13),
                TextField(controller: _account, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Mobile money number')),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _busy ? null : _addDestination,
                  child: _busy ? const CircularProgressIndicator(color: ZolaPalette.surface) : const Text('Add destination'),
                ),
              ]))
            else
              ZolaPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Pay to', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: _destinationId,
                  decoration: const InputDecoration(labelText: 'Saved payout destination'),
                  items: [
                    for (final destination in _destinations)
                      DropdownMenuItem(
                        value: destination['id'] as String,
                        child: Text((destination['masked_label'] ?? 'Mobile money').toString() +
                            ' · ' + (destination['provider_code'] ?? '').toString()),
                      ),
                  ],
                  onChanged: _quote == null ? (value) => setState(() => _destinationId = value) : null,
                ),
              ])),
            const ZolaSectionHeading('Amount'),
            ZolaPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                controller: _amount,
                enabled: _quote == null,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: 'Amount (' + currency + ')', prefixIcon: const Icon(Icons.payments_outlined)),
              ),
              const SizedBox(height: 13),
              if (_quote == null)
                FilledButton(
                  onPressed: _busy || _destinations.isEmpty ? null : _getQuote,
                  child: _busy ? const CircularProgressIndicator(color: ZolaPalette.surface) : const Text('Review fees and amount'),
                ),
            ])),
            if (_quote != null) ...[
              const ZolaSectionHeading('Confirm your quote'),
              ZolaPanel(child: Column(children: [
                _QuoteLine(label: 'Withdrawal amount', value: Money.fromJson(_quote!['gross']).format()),
                const SizedBox(height: 12),
                _QuoteLine(label: 'Payout fee', value: Money.fromJson(_quote!['fee']).format()),
                const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Divider(height: 1)),
                _QuoteLine(label: 'You will receive', value: Money.fromJson(_quote!['net']).format(), emphasized: true),
                const SizedBox(height: 12),
                Row(children: [
                  const Icon(Icons.schedule_rounded, color: ZolaPalette.muted, size: 17),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Expected: ' + _quote!['expected_timing'].toString(), style: Theme.of(context).textTheme.bodyMedium)),
                ]),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(child: OutlinedButton(onPressed: _busy ? null : _changeQuote, child: const Text('Change'))),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy ? null : _confirm,
                      child: _busy ? const CircularProgressIndicator(color: ZolaPalette.surface) : const Text('Confirm payout'),
                    ),
                  ),
                ]),
              ])),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              ZolaPanel(
                color: const Color(0xFFFFF0EC),
                child: Row(children: [
                  const Icon(Icons.error_outline_rounded, color: ZolaPalette.danger),
                  const SizedBox(width: 10),
                  Expanded(child: Text(_error!, style: const TextStyle(color: ZolaPalette.danger, fontSize: 12))),
                ]),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _QuoteLine extends StatelessWidget {
  final String label;
  final String value;
  final bool emphasized;
  const _QuoteLine({required this.label, required this.value, this.emphasized = false});

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(child: Text(label, style: TextStyle(
          color: emphasized ? ZolaPalette.forest : ZolaPalette.muted,
          fontSize: emphasized ? 14 : 12,
          fontWeight: emphasized ? FontWeight.w700 : FontWeight.w500,
        ))),
        Text(value, style: TextStyle(
          color: ZolaPalette.forest,
          fontSize: emphasized ? 17 : 13,
          fontWeight: FontWeight.w800,
        )),
      ]);
}