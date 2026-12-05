import 'package:flutter/material.dart';

import '../core/app_preferences.dart';
import '../core/zola_theme.dart';
import '../core/zola_ui.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: AppPreferences.instance,
        builder: (context, _) {
          final preferences = AppPreferences.instance;
          return Scaffold(
            backgroundColor: ZolaPalette.canvas,
            appBar: AppBar(title: Text(preferences.text('Settings', 'Zokonda'))),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
              children: [
                ZolaPageIntro(
                  eyebrow: preferences.text('Make Zola easier to use', 'Pangani Zola kukhala yosavuta kugwiritsa ntchito'),
                  title: preferences.text('Display & access', 'Maonekedwe ndi kupezeka'),
                  subtitle: preferences.text('These preferences are saved on this device and do not change account, reward or payout rules.', 'Zokondazi zimasungidwa pa chipangizochi ndipo sizisintha malamulo a akaunti, mphotho kapena ndalama.'),
                ),
                const ZolaSectionHeading('Language'),
                ZolaPanel(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(preferences.text('App language', 'Chiyankhulo cha pulogalamu'), style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 10),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'en', label: Text('English'), icon: Icon(Icons.translate_rounded)),
                        ButtonSegment(value: 'ny', label: Text('Chichewa'), icon: Icon(Icons.translate_rounded)),
                      ],
                      selected: {preferences.language},
                      onSelectionChanged: (selection) => preferences.setLanguage(selection.first),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      preferences.text(
                        'Chichewa is being rolled out across the app. Some older account, membership and payout instructions are still in English.',
                        'Chichewa chikuwonjezedwa pang’onopang’ono. Malangizo ena akale a akaunti, umembala ndi ndalama akadali m’Chingelezi.',
                      ),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ]),
                ),
                const ZolaSectionHeading('Readability'),
                ZolaPanel(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(preferences.text('Text size', 'Kukula kwa mawu'), style: Theme.of(context).textTheme.titleMedium)),
                      Text('${(preferences.textScale * 100).round()}%', style: const TextStyle(color: ZolaPalette.forest, fontWeight: FontWeight.w800)),
                    ]),
                    Slider(
                      value: preferences.textScale,
                      min: .9,
                      max: 1.35,
                      divisions: 9,
                      label: '${(preferences.textScale * 100).round()}%',
                      semanticFormatterCallback: (value) => '${(value * 100).round()} percent text size',
                      onChanged: preferences.setTextScale,
                    ),
                    Text(preferences.text('Sample text adjusts as you move the slider.', 'Mawu achitsanzo amasintha mukasuntha chizindikiro.'), style: Theme.of(context).textTheme.bodyMedium),
                    const SizedBox(height: 9),
                    Text(preferences.text('Verified tasks. Clear reward records.', 'Ntchito zotsimikiziridwa. Mbiri ya mphotho yomveka.'), style: Theme.of(context).textTheme.titleLarge),
                  ]),
                ),
                const SizedBox(height: 12),
                ZolaPanel(
                  padding: EdgeInsets.zero,
                  child: SwitchListTile.adaptive(
                    secondary: const Icon(Icons.contrast_rounded, color: ZolaPalette.forest),
                    title: Text(preferences.text('Higher contrast', 'Kusiyanitsa mitundu kwambiri'), style: Theme.of(context).textTheme.titleMedium),
                    subtitle: Text(preferences.text('Strengthen text and control outlines.', 'Limbikitsani kuoneka kwa mawu ndi mizere ya mabatani.')),
                    value: preferences.highContrast,
                    onChanged: preferences.setHighContrast,
                  ),
                ),
                const ZolaSectionHeading('Screen readers'),
                ZolaPanel(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Icon(Icons.accessibility_new_rounded, color: ZolaPalette.forest),
                    const SizedBox(width: 12),
                    Expanded(child: Text(
                      preferences.text(
                        'Zola uses labelled buttons, form fields and status text with Android TalkBack and Apple VoiceOver. You can turn your screen reader on in your device accessibility settings.',
                        'Zola imagwiritsa ntchito mabatani ndi minda ya fomu yokhala ndi mayina kuti igwire ntchito ndi TalkBack ndi VoiceOver. Yatsani screen reader mu zokonda za chipangizo chanu.',
                      ),
                      style: Theme.of(context).textTheme.bodyMedium,
                    )),
                  ]),
                ),
                const SizedBox(height: 16),
                Text(
                  preferences.text('Saved on this device. Display preferences are private to your device.', 'Zasungidwa pa chipangizochi. Zokonda za maonekedwe zimagwiritsidwa ntchito pa chipangizochi chokha.'),
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          );
        },
      );
}
