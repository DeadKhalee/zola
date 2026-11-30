import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

/// Every country remains visible; only markets with registration enabled can be selected.
class CountryPicker extends StatefulWidget {
  const CountryPicker({super.key});

  @override
  State<CountryPicker> createState() => _CountryPickerState();
}

class _CountryPickerState extends State<CountryPicker> {
  late Future<dynamic> _future = _load();

  Future<dynamic> _load() => ApiClient.instance.get('/markets');
  String _query = '';

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Choose your country')),
        body: FutureBuilder<dynamic>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Padding(
                padding: const EdgeInsets.all(22),
                child: ZolaEmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'Countries could not load',
                  detail: friendly(snapshot.error!),
                  action: OutlinedButton.icon(
                    onPressed: () => setState(() { _future = _load(); }),
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Try again'),
                  ),
                ),
              );
            }

            final all = (snapshot.data as List).cast<Map<String, dynamic>>();
            final countries = all.where((country) =>
                (country['name'] as String).toLowerCase().contains(_query.trim().toLowerCase())).toList();

            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 8, 20, 10),
                child: Text(
                  'All countries are listed. Registration is available only in approved markets.',
                  style: TextStyle(color: ZolaPalette.muted, fontSize: 12, height: 1.4),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 14),
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: 'Search countries',
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              Expanded(
                child: countries.isEmpty
                    ? ListView(
                        padding: const EdgeInsets.fromLTRB(18, 4, 18, 22),
                        children: const [
                          ZolaEmptyState(
                            icon: Icons.search_off_rounded,
                            title: 'No countries found',
                            detail: 'Check the spelling or try another search.',
                          ),
                        ],
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
                        itemCount: countries.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 7),
                        itemBuilder: (context, index) {
                          final country = countries[index];
                          final capabilities = country['capabilities'] as Map<String, dynamic>? ?? {};
                          final canRegister = capabilities['registration'] == true;
                          return Opacity(
                            opacity: canRegister ? 1 : .72,
                            child: ZolaPanel(
                              padding: EdgeInsets.zero,
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 5),
                                leading: Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: canRegister ? ZolaPalette.brassSoft : const Color(0xFFECEBE7),
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                  child: Icon(
                                    canRegister ? Icons.public_rounded : Icons.lock_outline_rounded,
                                    color: canRegister ? ZolaPalette.forest : ZolaPalette.muted,
                                    size: 19,
                                  ),
                                ),
                                title: Text(country['name'] as String, style: Theme.of(context).textTheme.titleMedium),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(canRegister
                                      ? 'Registration available · ' + (country['country_code'] as String)
                                      : 'Visible worldwide · registration not open yet'),
                                ),
                                trailing: canRegister
                                    ? const ZolaStatusPill(label: 'Available', positive: true)
                                    : const Icon(Icons.lock_outline_rounded, color: ZolaPalette.muted, size: 17),
                                onTap: canRegister ? () => Navigator.of(context).pop(country) : null,
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ]);
          },
        ),
      );
}

