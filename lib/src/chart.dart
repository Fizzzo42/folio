import 'package:flutter/material.dart';
import 'package:folio_core/folio_core.dart';

import 'format.dart';

class ReturnChart extends StatelessWidget {
  const ReturnChart({super.key, required this.series});

  final PerformanceSeries series;

  @override
  Widget build(BuildContext context) {
    if (series.points.length < 2) {
      return const SizedBox(height: 180, child: Center(child: Text('Not enough dates to draw a return.')));
    }
    final line = Theme.of(context).colorScheme.primary;
    final label = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7);
    return SizedBox(
      height: 220,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        builder: (context, progress, _) {
          return CustomPaint(
            painter: _ReturnPainter(
              series: series,
              line: line,
              fill: line.withValues(alpha: 0.28),
              grid: Theme.of(context).dividerColor,
              label: label,
              progress: progress,
            ),
            child: const SizedBox.expand(),
          );
        },
      ),
    );
  }
}

class _ReturnPainter extends CustomPainter {
  _ReturnPainter({
    required this.series,
    required this.line,
    required this.fill,
    required this.grid,
    required this.label,
    this.progress = 1,
  });

  final PerformanceSeries series;
  final Color line;
  final Color fill;
  final Color grid;
  final Color label;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 56.0;
    const bottom = 28.0;
    final plot = Rect.fromLTWH(left, 8, size.width - left - 8, size.height - bottom - 8);
    final values = series.points.map((p) => p.accumulated).toList();
    var minY = values.reduce((a, b) => a < b ? a : b);
    var maxY = values.reduce((a, b) => a > b ? a : b);
    if (minY == maxY) {
      minY -= 0.01;
      maxY += 0.01;
    }
    final pad = (maxY - minY) * 0.12;
    minY -= pad;
    maxY += pad;

    double yOf(double value) => plot.bottom - ((value - minY) / (maxY - minY)) * plot.height;
    double xOf(int index) => plot.left + plot.width * index / (values.length - 1);

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    final text = TextPainter(textDirection: TextDirection.ltr);
    for (final tick in [minY, 0.0, maxY]) {
      if (tick < minY - 0.0001 || tick > maxY + 0.0001) continue;
      final y = yOf(tick);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      text.text = TextSpan(text: formatPercent(tick), style: TextStyle(color: label, fontSize: 11, fontFamily: 'SpaceGrotesk'));
      text.layout();
      text.paint(canvas, Offset(0, y - text.height / 2));
    }

    final shown = (values.length * progress).ceil().clamp(2, values.length);
    final path = Path();
    final fillPath = Path();
    for (var i = 0; i < shown; i++) {
      final point = Offset(xOf(i), yOf(values[i]));
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
        fillPath.moveTo(point.dx, plot.bottom);
        fillPath.lineTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
        fillPath.lineTo(point.dx, point.dy);
      }
    }
    fillPath.lineTo(xOf(shown - 1), plot.bottom);
    fillPath.close();
    canvas.drawPath(fillPath, Paint()..color = fill);
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round,
    );

    final first = formatDate(series.points.first.date);
    final last = formatDate(series.points.last.date);
    text.text = TextSpan(text: first, style: TextStyle(color: label, fontSize: 11, fontFamily: 'SpaceGrotesk'));
    text.layout();
    text.paint(canvas, Offset(plot.left, plot.bottom + 6));
    text.text = TextSpan(text: last, style: TextStyle(color: label, fontSize: 11, fontFamily: 'SpaceGrotesk'));
    text.layout();
    text.paint(canvas, Offset(plot.right - text.width, plot.bottom + 6));
  }

  @override
  bool shouldRepaint(covariant _ReturnPainter oldDelegate) =>
      oldDelegate.series != series || oldDelegate.line != line || oldDelegate.progress != progress;
}

class QuoteChart extends StatelessWidget {
  const QuoteChart({super.key, required this.prices});

  final List<Price> prices;

  @override
  Widget build(BuildContext context) {
    final ordered = [...prices]..sort((a, b) => a.date.compareTo(b.date));
    final sampled = _samplePrices(ordered, 360);
    if (sampled.length < 2) {
      return const SizedBox(height: 120, child: Center(child: Text('Not enough quotes to draw.')));
    }
    return SizedBox(
      height: 180,
      child: CustomPaint(
        painter: _QuotePainter(
          prices: sampled,
          line: Theme.of(context).colorScheme.primary,
          fill: Theme.of(context).colorScheme.primary.withValues(alpha: 0.16),
          grid: Theme.of(context).dividerColor,
          label: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7),
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

List<Price> _samplePrices(List<Price> prices, int maxPoints) {
  if (prices.length <= maxPoints) return prices;
  final step = (prices.length - 1) / (maxPoints - 1);
  final seen = <int>{};
  final result = <Price>[];
  for (var i = 0; i < maxPoints; i++) {
    final index = (i * step).round().clamp(0, prices.length - 1);
    if (seen.add(index)) result.add(prices[index]);
  }
  return result;
}

class _QuotePainter extends CustomPainter {
  _QuotePainter({
    required this.prices,
    required this.line,
    required this.fill,
    required this.grid,
    required this.label,
  });

  final List<Price> prices;
  final Color line;
  final Color fill;
  final Color grid;
  final Color label;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 72.0;
    const bottom = 28.0;
    final plot = Rect.fromLTWH(left, 8, size.width - left - 8, size.height - bottom - 8);
    final values = prices.map((price) => price.value.toDouble()).toList();
    var minY = values.reduce((a, b) => a < b ? a : b);
    var maxY = values.reduce((a, b) => a > b ? a : b);
    if (minY == maxY) {
      minY -= minY.abs() * 0.01 + 1;
      maxY += maxY.abs() * 0.01 + 1;
    }
    final pad = (maxY - minY) * 0.12;
    minY -= pad;
    maxY += pad;

    double yOf(double value) => plot.bottom - ((value - minY) / (maxY - minY)) * plot.height;
    double xOf(int index) => plot.left + plot.width * index / (values.length - 1);

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    final text = TextPainter(textDirection: TextDirection.ltr);
    for (final tick in [minY, (minY + maxY) / 2, maxY]) {
      final y = yOf(tick);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      text.text = TextSpan(
        text: formatQuote(tick.round()),
        style: TextStyle(color: label, fontSize: 11, fontFamily: 'SpaceGrotesk'),
      );
      text.layout(maxWidth: left - 4);
      text.paint(canvas, Offset(0, y - text.height / 2));
    }

    final path = Path();
    final fillPath = Path();
    for (var i = 0; i < values.length; i++) {
      final point = Offset(xOf(i), yOf(values[i]));
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
        fillPath.moveTo(point.dx, plot.bottom);
        fillPath.lineTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
        fillPath.lineTo(point.dx, point.dy);
      }
    }
    fillPath.lineTo(xOf(values.length - 1), plot.bottom);
    fillPath.close();
    canvas.drawPath(fillPath, Paint()..color = fill);
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round,
    );

    text.text = TextSpan(text: formatDate(prices.first.date), style: TextStyle(color: label, fontSize: 11, fontFamily: 'SpaceGrotesk'));
    text.layout();
    text.paint(canvas, Offset(plot.left, plot.bottom + 6));
    text.text = TextSpan(text: formatDate(prices.last.date), style: TextStyle(color: label, fontSize: 11, fontFamily: 'SpaceGrotesk'));
    text.layout();
    text.paint(canvas, Offset(plot.right - text.width, plot.bottom + 6));
  }

  @override
  bool shouldRepaint(covariant _QuotePainter oldDelegate) => oldDelegate.prices != prices || oldDelegate.line != line;
}

class ValueChart extends StatelessWidget {
  const ValueChart({super.key, required this.series});

  final PerformanceSeries series;

  @override
  Widget build(BuildContext context) {
    if (series.points.length < 2) return const SizedBox.shrink();
    return SizedBox(
      height: 180,
      child: CustomPaint(
        painter: _ValuePainter(
          series: series,
          line: Theme.of(context).colorScheme.secondary,
          fill: Theme.of(context).colorScheme.secondary.withValues(alpha: 0.16),
          grid: Theme.of(context).dividerColor,
          label: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7),
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _ValuePainter extends CustomPainter {
  _ValuePainter({required this.series, required this.line, required this.fill, required this.grid, required this.label});

  final PerformanceSeries series;
  final Color line;
  final Color fill;
  final Color grid;
  final Color label;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 72.0;
    const bottom = 28.0;
    final plot = Rect.fromLTWH(left, 8, size.width - left - 8, size.height - bottom - 8);
    final step = series.points.length <= 360 ? 1 : (series.points.length / 360).ceil();
    final sampled = <PerformancePoint>[];
    for (var i = 0; i < series.points.length; i += step) {
      sampled.add(series.points[i]);
    }
    if (sampled.last != series.points.last) sampled.add(series.points.last);
    final values = sampled.map((point) => point.value.toDouble()).toList();
    var minY = values.reduce((a, b) => a < b ? a : b);
    var maxY = values.reduce((a, b) => a > b ? a : b);
    if (minY == maxY) {
      minY -= 1;
      maxY += 1;
    }
    final pad = (maxY - minY) * 0.08;
    minY -= pad;
    maxY += pad;
    double yOf(double value) => plot.bottom - ((value - minY) / (maxY - minY)) * plot.height;
    double xOf(int index) => plot.left + plot.width * index / (values.length - 1);
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    final text = TextPainter(textDirection: TextDirection.ltr);
    for (final tick in [minY, maxY]) {
      final y = yOf(tick);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      text.text = TextSpan(text: formatAmount(tick.round()), style: TextStyle(color: label, fontSize: 11, fontFamily: 'SpaceGrotesk'));
      text.layout(maxWidth: left - 4);
      text.paint(canvas, Offset(0, y - text.height / 2));
    }
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final point = Offset(xOf(i), yOf(values[i]));
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round,
    );
    text.text = TextSpan(text: formatDate(sampled.first.date), style: TextStyle(color: label, fontSize: 11, fontFamily: 'SpaceGrotesk'));
    text.layout();
    text.paint(canvas, Offset(plot.left, plot.bottom + 6));
    text.text = TextSpan(text: formatDate(sampled.last.date), style: TextStyle(color: label, fontSize: 11, fontFamily: 'SpaceGrotesk'));
    text.layout();
    text.paint(canvas, Offset(plot.right - text.width, plot.bottom + 6));
  }

  @override
  bool shouldRepaint(covariant _ValuePainter oldDelegate) => oldDelegate.series != series;
}
