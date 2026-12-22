import 'external_link_web.dart'
    if (dart.library.io) 'external_link_io.dart' as impl;

Future<bool> openExternalUrl(String url) => impl.openExternalUrlPlatform(url);
