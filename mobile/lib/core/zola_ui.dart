import 'package:flutter/material.dart';
import 'zola_theme.dart';

class ZolaPageIntro extends StatelessWidget {
  final String title;
  final String subtitle;
  final String? eyebrow;

  const ZolaPageIntro({super.key, required this.title, required this.subtitle, this.eyebrow});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (eyebrow != null) ...[
            Text(eyebrow!.toUpperCase(), style: const TextStyle(color: ZolaPalette.brass, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.5)),
            const SizedBox(height: 7),
          ],
          Text(title, style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 5),
          Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
        ]),
      );
}

class ZolaPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;

  const ZolaPanel({super.key, required this.child, this.padding = const EdgeInsets.all(18), this.color});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: color ?? ZolaPalette.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Theme.of(context).dividerColor),
          boxShadow: const [
            BoxShadow(color: Color(0x0C173B32), blurRadius: 24, offset: Offset(0, 8)),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding, child: child),
        ),
      );
}
class ZolaSectionHeading extends StatelessWidget {
  final String title;
  final String? detail;
  const ZolaSectionHeading(this.title, {super.key, this.detail});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(3, 22, 3, 11),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
          if (detail != null) Text(detail!, style: Theme.of(context).textTheme.bodyMedium),
        ]),
      );
}

class ZolaEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;
  final Widget? action;

  const ZolaEmptyState({super.key, required this.icon, required this.title, required this.detail, this.action});

  @override
  Widget build(BuildContext context) => ZolaPanel(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: ZolaPalette.brassSoft, borderRadius: BorderRadius.circular(14)),
            child: Icon(icon, color: ZolaPalette.forest, size: 21),
          ),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 5),
            Text(detail, style: Theme.of(context).textTheme.bodyMedium),
            if (action != null) ...[const SizedBox(height: 14), action!],
          ])),
        ]),
      );
}

class ZolaStatusPill extends StatelessWidget {
  final String label;
  final bool positive;

  const ZolaStatusPill({super.key, required this.label, this.positive = false});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: positive ? const Color(0xFFE5F0E9) : ZolaPalette.brassSoft,
          borderRadius: BorderRadius.circular(30),
        ),
        child: Text(label, style: TextStyle(
          color: positive ? ZolaPalette.success : ZolaPalette.forest,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        )),
      );
}

class ZolaPayoutHoursNotice extends StatelessWidget {
  const ZolaPayoutHoursNotice({super.key});

  @override
  Widget build(BuildContext context) => ZolaPanel(
        color: const Color(0xFFF5F3EA),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.schedule_rounded, color: ZolaPalette.forest, size: 21),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Payout processing hours', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 5),
            const Text(
              'Withdrawals are sent to payment partners Monday to Friday, 8:00 a.m.–4:00 p.m. Malawi time (CAT, UTC+2). You may submit a request any time; requests outside these hours wait for the next working window. Status updates can arrive at any time.',
              style: TextStyle(color: ZolaPalette.muted, fontSize: 12, height: 1.45),
            ),
          ])),
        ]),
      );
}
