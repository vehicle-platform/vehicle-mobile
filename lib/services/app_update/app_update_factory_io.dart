import 'package:flutter/foundation.dart';

import 'package:vehicle_mobile/services/app_update/apk_fetcher_io.dart';
import 'package:vehicle_mobile/services/app_update/app_update_controller.dart';
import 'package:vehicle_mobile/services/app_update/app_update_port.dart';

/// The updater exists on Android only (a non-Play APK install); macOS and iOS
/// builds get none.
AppUpdateController? createAppUpdateController() {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  return AppUpdateController(
      port: ChannelAppUpdatePort(), fetcher: IoApkFetcher());
}
