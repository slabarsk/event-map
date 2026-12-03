import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// Dış bağlantıyı tarayıcıda / ilgili uygulamada açar; açılamazsa false döner.
typedef UrlOpener = Future<bool> Function(Uri url);

/// Testlerde sahte bir açıcıyla override edilir.
final urlOpenerProvider = Provider<UrlOpener>(
  (ref) =>
      (url) => launchUrl(url, mode: LaunchMode.externalApplication),
);

/// Veritabanından gelen bağlantıyı yalnızca http(s) ise açılabilir yapar.
/// Bilet ve kaynak adresleri organizatörden ya da crawler'dan gelir; `javascript:`
/// gibi şemalar asla açılmaz.
Uri? webUri(String? raw) {
  if (raw == null) return null;
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || uri.host.isEmpty) return null;
  return uri.scheme == 'http' || uri.scheme == 'https' ? uri : null;
}

/// Haritalar uygulamasında (web'de tarayıcıda) o noktaya yol tarifi.
Uri directionsUri(double lat, double lng) => Uri.https(
  'www.google.com',
  '/maps/dir/',
  {'api': '1', 'destination': '$lat,$lng'},
);
