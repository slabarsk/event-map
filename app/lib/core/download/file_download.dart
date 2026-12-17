/// Tarayıcıda dosya indirme; web dışında false döner.
library;

export 'file_download_stub.dart'
    if (dart.library.js_interop) 'file_download_web.dart';
