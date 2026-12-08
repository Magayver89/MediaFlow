import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../widgets/brand_mark.dart';
import '../catalog/catalog_panel.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          headingLevel: 2,
          child: Text(
            'Sua mídia, do seu jeito.',
            style: type.displaySmall?.copyWith(
              color: AppTheme.snow,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'DOWNLOAD • CONVERT • PLAY',
          style: type.labelLarge?.copyWith(
            color: AppTheme.flow,
            letterSpacing: 1.1,
          ),
        ),
      ],
    );

    final banner = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppTheme.night,
            Color.lerp(AppTheme.night, AppTheme.indigo, .2)!,
          ],
        ),
        border: Border.all(color: AppTheme.cyan.withValues(alpha: .32)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide =
              constraints.maxWidth >= 640 &&
              MediaQuery.textScalerOf(context).scale(16) < 24;
          return Padding(
            padding: EdgeInsets.all(wide ? 40 : 24),
            child: wide
                ? Row(
                    children: [
                      Expanded(child: heading),
                      const SizedBox(width: 32),
                      const BrandMark(size: 128),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const BrandMark(size: 72),
                      const SizedBox(height: 20),
                      heading,
                    ],
                  ),
          );
        },
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [banner, const SizedBox(height: 24), const CatalogPanel()],
    );
  }
}
