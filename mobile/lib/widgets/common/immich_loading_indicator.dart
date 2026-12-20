import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:immich_mobile/widgets/common/immich_logo.dart';

class ImmichLoadingIndicator extends HookWidget {
  final double? borderRadius;

  const ImmichLoadingIndicator({super.key, this.borderRadius});

  @override
  Widget build(BuildContext context) {
    final logoAnimationController = useAnimationController(duration: const Duration(seconds: 6));
    unawaited(logoAnimationController.reverse());
    unawaited(logoAnimationController.repeat());

    final borderAnimationController = useAnimationController(duration: const Duration(seconds: 6));
    unawaited(borderAnimationController.repeat());

    return Container(
      height: 80,
      width: 80,
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(borderRadius ?? 50),
        backgroundBlendMode: BlendMode.luminosity,
      ),
      child: AnimatedBuilder(
        animation: borderAnimationController,
        builder: (context, child) {
          return CustomPaint(
            painter: GradientBorderPainter(animation: borderAnimationController.value, strokeWidth: 3),
            child: child,
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: RotationTransition(turns: logoAnimationController, child: const ImmichLogo()),
        ),
      ),
    );
  }
}

class GradientBorderPainter extends CustomPainter {
  final double animation;
  final double strokeWidth;
  final double opacity = 0.7;
  final colors = [
    const Color(0xFFFA2921),
    const Color(0xFFED79B5),
    const Color(0xFFFFB400),
    const Color(0xFF1E83F7),
    const Color(0xFF18C249),
  ];

  GradientBorderPainter({required this.animation, required this.strokeWidth});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = min(size.width, size.height) / 2 - strokeWidth / 2;

    final Rect rect = Rect.fromCircle(center: center, radius: radius);

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    final shader = SweepGradient(
      startAngle: 0,
      endAngle: 2 * 3.14159,
      colors: [
        ...colors.map((c) => c.withValues(alpha: opacity)),
        colors.first.withValues(alpha: opacity),
      ],
      stops: List.generate(colors.length + 1, (index) => index / colors.length),
      tileMode: TileMode.clamp,
      transform: GradientRotation(-animation * 2 * 3.14159),
    ).createShader(rect);

    paint.shader = shader;

    canvas.drawCircle(center, radius, paint);
  }

  @override
  bool shouldRepaint(GradientBorderPainter oldDelegate) {
    return animation != oldDelegate.animation;
  }

  double min(double a, double b) => a < b ? a : b;
}
