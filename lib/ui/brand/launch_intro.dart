import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/services/launch_quote_pref.dart';
import 'package:vehicle_mobile/ui/brand/kanthaka_logo.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

/// Intro timeline (D-152): the logo fades in over [kIntroLogoFade], the quote
/// follows at that moment, the app opens at [kIntroTotal] or on tap.
const Duration kIntroLogoFade = Duration(milliseconds: 1200);
const Duration kIntroQuoteFade = Duration(milliseconds: 1000);
const Duration kIntroTotal = Duration(milliseconds: 4200);

/// Shows [LaunchIntro] once at start, then [child]. The intro is skipped when
/// the rider switched it off, and when the bike is already known to be moving
/// ([moving] is the RideMotion state; at cold start it is normally unknown, so
/// the intro shows). It also ends at once if the bike starts moving during it.
class LaunchGate extends StatefulWidget {
  const LaunchGate(
      {super.key,
      required this.child,
      this.moving,
      this.skip = false,
      this.pref = const LaunchQuotePref()});

  final Widget child;
  final ValueListenable<bool>? moving;

  /// Never show the intro (widget tests of other screens).
  final bool skip;
  final LaunchQuotePref pref;

  @override
  State<LaunchGate> createState() => _LaunchGateState();
}

enum _Phase { loading, intro, done }

class _LaunchGateState extends State<LaunchGate> {
  late _Phase _phase = widget.skip ? _Phase.done : _Phase.loading;

  @override
  void initState() {
    super.initState();
    widget.moving?.addListener(_onMoving);
    if (!widget.skip) _decide();
  }

  @override
  void dispose() {
    widget.moving?.removeListener(_onMoving);
    super.dispose();
  }

  Future<void> _decide() async {
    final enabled = await widget.pref.load();
    if (!mounted) return;
    final moving = widget.moving?.value ?? false;
    setState(() => _phase = enabled && !moving ? _Phase.intro : _Phase.done);
  }

  void _onMoving() {
    if (widget.moving!.value && _phase != _Phase.done) _finish();
  }

  void _finish() {
    if (mounted && _phase != _Phase.done) setState(() => _phase = _Phase.done);
  }

  @override
  Widget build(BuildContext context) => switch (_phase) {
        _Phase.loading => const ColoredBox(color: Colors.black),
        _Phase.intro => LaunchIntro(onDone: _finish),
        _Phase.done => widget.child,
      };
}

/// Pure black screen: the logo fades in, then the quote in white below it.
/// The Dhammapada 21 translation is our own, from the Pali (appamado
/// amatapadam, pamado maccuno padam), so there is no copyright question; the
/// wording is kept verbatim, including "death" (D-152). With reduced motion
/// there is no fade: same timing, items appear, tap skips.
class LaunchIntro extends StatefulWidget {
  const LaunchIntro({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<LaunchIntro> createState() => _LaunchIntroState();
}

class _LaunchIntroState extends State<LaunchIntro>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: kIntroTotal);
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((s) {
      if (s == AnimationStatus.completed) _finish();
    });
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _finish() {
    if (_done) return;
    _done = true;
    widget.onDone();
  }

  double _fade(double ms, double startMs, double lenMs, bool reduced) {
    if (reduced) return ms >= startMs ? 1 : 0;
    return ((ms - startMs) / lenMs).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final quoteAt = kIntroLogoFade.inMilliseconds.toDouble();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _finish,
      // A Material, not a ColoredBox: without one Flutter underlines the text.
      child: Material(
        color: Colors.black,
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.xl),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: AnimatedBuilder(
                  animation: _c,
                  builder: (context, _) {
                    final ms = _c.value * kIntroTotal.inMilliseconds.toDouble();
                    final logo = _fade(ms, 0, quoteAt, reduced);
                    final quote = _fade(ms, quoteAt,
                        kIntroQuoteFade.inMilliseconds.toDouble(), reduced);
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Opacity(
                          key: const ValueKey('intro-logo'),
                          opacity: logo,
                          child: const KanthakaLogo(
                              size: 112, color: Color(0xFF4FCDFF)),
                        ),
                        const SizedBox(height: Spacing.xl),
                        Opacity(
                          key: const ValueKey('intro-quote'),
                          opacity: quote,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                l.launchQuoteText,
                                textAlign: TextAlign.center,
                                style: textFace(20, FontWeight.w400,
                                    color: Colors.white, height: 1.45),
                              ),
                              const SizedBox(height: Spacing.md),
                              Text(
                                l.launchQuoteSource,
                                style: textFace(13, FontWeight.w400,
                                    color: const Color(0xFF8592A3)),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
