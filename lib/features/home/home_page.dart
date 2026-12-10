import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../widgets/brand_mark.dart';
import '../catalog/catalog_panel.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (size.height >= 560) ...[
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: LinearGradient(
                colors: [
                  AppTheme.night,
                  Color.lerp(AppTheme.night, AppTheme.indigo, .2)!,
                ],
              ),
              border: Border.all(color: AppTheme.cyan.withValues(alpha: .32)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  const BrandMark(size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          headingLevel: 2,
                          child: Text(
                            'Sua mídia, do seu jeito.',
                            style: type.titleMedium?.copyWith(
                              color: AppTheme.snow,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Text(
                          'DOWNLOAD • CONVERT • PLAY',
                          style: type.labelSmall?.copyWith(
                            color: AppTheme.flow,
                            letterSpacing: 1.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        const Expanded(child: CatalogPanel()),
      ],
    );
  }
}
