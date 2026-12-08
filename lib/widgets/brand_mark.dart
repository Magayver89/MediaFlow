import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

const mediaFlowLogoAsset = 'assets/logos/mediaflow.svg';

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SvgPicture.asset(mediaFlowLogoAsset, width: size, height: size),
    );
  }
}
