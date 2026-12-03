import 'package:flutter/widgets.dart';

import 'package:vehicle_mobile/models/live_alert.dart';
import 'package:vehicle_mobile/services/alerts/alert_controller.dart';

/// Hands the shell's [AlertController] to the screens inside it, so the ride
/// screen can tint a readout that an active server alert (D-129) is about.
/// The app computes no thresholds: the tint only follows the alert's class.
class AlertScope extends InheritedNotifier<AlertController> {
  const AlertScope({
    super.key,
    required AlertController controller,
    required super.child,
  }) : super(notifier: controller);

  /// The alert currently on screen, or null (also without a scope).
  static LiveAlert? bannerOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<AlertScope>()
      ?.notifier
      ?.banner;

  /// Whether the alert stream (the server link) is connected; null without a
  /// scope.
  static bool? connectedOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<AlertScope>()
      ?.notifier
      ?.connected;
}
