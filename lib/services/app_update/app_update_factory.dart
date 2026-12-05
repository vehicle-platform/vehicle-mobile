// `dart:io`-free selection of the in-app updater (D-153): the web build gets
// the stub (no updater), every other build the real factory, which still
// returns null off Android.
export 'package:vehicle_mobile/services/app_update/app_update_factory_stub.dart'
    if (dart.library.io) 'package:vehicle_mobile/services/app_update/app_update_factory_io.dart';
