import 'package:flutter/material.dart';

import 'theme.dart';

class WelcomeFlow extends StatefulWidget {
  const WelcomeFlow({
    super.key,
    required this.onDemo,
    required this.onFresh,
    required this.onImport,
  });

  final VoidCallback onDemo;
  final VoidCallback onFresh;
  final VoidCallback onImport;

  @override
  State<WelcomeFlow> createState() => _WelcomeFlowState();
}

class _WelcomeFlowState extends State<WelcomeFlow> {
  int _step = 0;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 800;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2A1218), Color(0xFF120C14), Color(0xFF1A140C)],
        ),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wide ? 560 : 460),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: AnimatedSwitcher(
                duration: folioMotion,
                switchInCurve: folioEase,
                child: _step == 0
                    ? _HeroStep(key: const ValueKey('hero'), onNext: () => setState(() => _step = 1))
                    : _ChoiceStep(
                        key: const ValueKey('choice'),
                        onDemo: widget.onDemo,
                        onFresh: widget.onFresh,
                        onImport: widget.onImport,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroStep extends StatelessWidget {
  const _HeroStep({super.key, required this.onNext});

  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 72,
          height: 72,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(colors: [folioApricot, folioGold]),
          ),
          child: const Text(
            'F',
            style: TextStyle(fontFamily: 'Syne', fontSize: 36, fontWeight: FontWeight.w700, color: folioInk),
          ),
        ),
        const SizedBox(height: 36),
        Text(
          'Your money,\nin one calm place.',
          style: Theme.of(context).textTheme.headlineLarge?.copyWith(color: Colors.white, fontSize: 52),
        ),
        const SizedBox(height: 16),
        const Text(
          'A private ledger for what you hold, what it returned, and what happened.',
          style: TextStyle(fontFamily: 'Sora', fontSize: 16, height: 1.5, color: Color(0xFFD9CBC2)),
        ),
        const SizedBox(height: 36),
        FilledButton(onPressed: onNext, child: const Text('Continue')),
      ],
    );
  }
}

class _ChoiceStep extends StatelessWidget {
  const _ChoiceStep({
    super.key,
    required this.onDemo,
    required this.onFresh,
    required this.onImport,
  });

  final VoidCallback onDemo;
  final VoidCallback onFresh;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return ListView(
      shrinkWrap: true,
      children: [
        Text(
          'How do you want to begin?',
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(color: Colors.white),
        ),
        const SizedBox(height: 8),
        const Text(
          'You can change this later. Nothing leaves this device.',
          style: TextStyle(fontFamily: 'Sora', color: Color(0xFFD9CBC2)),
        ),
        const SizedBox(height: 24),
        _Choice(
          title: 'Try the demo',
          detail: 'A worked portfolio, so you can look around.',
          onTap: onDemo,
        ),
        _Choice(
          title: 'Start fresh',
          detail: 'An empty euro portfolio and a cash account.',
          onTap: onFresh,
        ),
        _Choice(
          title: 'Import a file',
          detail: 'A Portfolio Performance file, or a broker statement.',
          onTap: onImport,
        ),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({required this.title, required this.detail, required this.onTap});

  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontFamily: 'Syne', fontSize: 20, color: Colors.white, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text(detail, style: const TextStyle(fontFamily: 'Sora', color: Color(0xFFD9CBC2))),
                    ],
                  ),
                ),
                const Icon(Icons.arrow_forward, color: folioApricot),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
