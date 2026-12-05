import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';

class QuickPicLogo extends StatelessWidget {
  final double size;
  final bool showText;
  final bool lightText;

  const QuickPicLogo({
    super.key,
    this.size = 56,
    this.showText = false,
    this.lightText = false,
  });

  @override
  Widget build(BuildContext context) {
    final badge = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: AppColors.brandGradient,
        borderRadius: BorderRadius.circular(size * 0.28),
        boxShadow: [
          BoxShadow(
            color: AppColors.electricBlue.withValues(alpha: 0.35),
            blurRadius: size * 0.35,
            offset: Offset(0, size * 0.14),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(
            Icons.camera_enhance_rounded,
            color: Colors.white,
            size: size * 0.52,
          ),
          Positioned(
            right: size * 0.16,
            top: size * 0.16,
            child: Container(
              width: size * 0.22,
              height: size * 0.22,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.2),
                    blurRadius: 4,
                  ),
                ],
              ),
              child: Icon(
                Icons.auto_awesome_rounded,
                size: size * 0.14,
                color: AppColors.violetAccent,
              ),
            ),
          ),
        ],
      ),
    );

    if (!showText) return badge;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        badge,
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'QuickPic',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: lightText ? Colors.white : null,
                    letterSpacing: -0.5,
                  ),
            ),
            Text(
              'AI SMART SHARING',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    letterSpacing: 1.5,
                    fontWeight: FontWeight.w700,
                    color: lightText
                        ? Colors.white70
                        : AppColors.electricBlue,
                  ),
            ),
          ],
        ),
      ],
    );
  }
}
