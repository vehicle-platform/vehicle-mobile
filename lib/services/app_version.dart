import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:vehicle_mobile/models/session_meta.dart';
import 'package:vehicle_mobile/services/app_update/app_update_port.dart';

/// `<versionName>+<versionCode>` of the installed app. CI sets the versionCode
/// (D-153), so only the installed package knows it; [kAppVersion] where it
/// cannot be read.
Future<String> readAppVersion() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return kAppVersion;
  }
  // The channel itself, not a second ChannelAppUpdatePort: that would take the
  // install status calls away from the updater.
  const channel = MethodChannel(ChannelAppUpdatePort.channelName);
  try {
    final name = await channel.invokeMethod<Object?>('versionName');
    final code = await channel.invokeMethod<Object?>('versionCode');
    if (name is String && name.isNotEmpty && code is int && code > 0) {
      return '$name+$code';
    }
  } catch (_) {
    // Not running inside the Android shell.
  }
  return kAppVersion;
}
