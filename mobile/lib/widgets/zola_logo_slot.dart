import 'package:flutter/material.dart';

import '../core/zola_theme.dart';

/// Reserved space for the Zola logo artwork supplied by the project owner.
class ZolaLogoSlot extends StatelessWidget {
  /// Add the logo under `mobile/assets/brand/`, then put its asset path here.
  static const String? assetPath = null;

  final double size;
  final Color background;

  const ZolaLogoSlot({
    super.key,
    this.size = 42,
    this.background = ZolaPalette.brass,
  });

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(size * .3),
        ),
        child: assetPath == null
            ? const SizedBox.expand()
            : Image.asset(
                assetPath!,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const SizedBox.expand(),
              ),
      );
}
