import 'package:flutter/material.dart';

import 'format.dart';
import 'theme.dart';

/// Counts a money figure up once. The animation is finite so tests can settle.
class AnimatedAmount extends StatelessWidget {
  const AnimatedAmount({
    super.key,
    required this.cents,
    this.signed = false,
    this.style,
  });

  final int cents;
  final bool signed;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: cents.toDouble()),
      duration: const Duration(milliseconds: 720),
      curve: folioEase,
      builder: (context, value, _) {
        return Text(
          formatAmount(value.round(), signed: signed),
          style: style,
        );
      },
    );
  }
}
