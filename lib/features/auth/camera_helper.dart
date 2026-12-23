export 'camera_stub.dart'
    if (dart.library.io) 'camera_mobile.dart'
    if (dart.library.html) 'camera_web.dart';

