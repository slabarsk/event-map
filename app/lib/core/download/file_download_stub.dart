/// Web dışı platformlar: indirme yok.
Future<bool> downloadFile(
  List<int> bytes, {
  required String fileName,
  required String mimeType,
}) async => false;
