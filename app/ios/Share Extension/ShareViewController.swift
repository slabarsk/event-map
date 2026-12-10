// Instagram (ya da başka bir uygulama) "Paylaş → Event Map" ile metin, bağlantı
// veya görsel gönderdiğinde çalışır. receive_sharing_intent içeriği App Group'a
// yazar ve Event Map'i açar; uygulama /share ekranında onay formunu gösterir.
import receive_sharing_intent

class ShareViewController: RSIShareViewController {
  // Uzantıda ayrı bir ekran gösterme, doğrudan uygulamaya geç.
  override func shouldAutoRedirect() -> Bool {
    return true
  }
}
