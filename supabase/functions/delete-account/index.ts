// delete-account: oturumdaki kullanıcı kendi hesabını kalıcı olarak siler (KVKK).
//
// İstek:  POST, gövde yok  (Authorization: Bearer <kullanıcı JWT'si>)
// Yanıt:  200 { deleted: true } | 401 unauthorized | 500 delete_failed
//
// Hesap token'dan belirlenir; başka birinin hesabı silinemez. auth.users satırı
// silinince profil, kayıtlı etkinlikler ve hatırlatıcılar zincirleme gider;
// organizatörün yayında olmayan etkinlikleri silinir, yayındakiler sahipsiz
// kalır (bkz. supabase/migrations/20261203000000_delete_account.sql).
//
// SUPABASE_SERVICE_ROLE_KEY yalnızca bu function'ın ortamındadır (Supabase
// otomatik verir); uygulamaya hiçbir zaman girmez.

import { createClient } from "npm:@supabase/supabase-js@2.119.2";

import { createHandler } from "./handler.ts";

const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false, autoRefreshToken: false } },
);

Deno.serve(createHandler({
  async userIdFromToken(jwt) {
    // Auth sunucusu imzayı, süreyi ve kullanıcının hâlâ var olduğunu doğrular.
    // Anon anahtarında `sub` yoktur, burada hata döner.
    const { data, error } = await admin.auth.getUser(jwt);
    if (error) {
      // 4xx: geçersiz token. 5xx / ağ hatası (status 0): auth servisine
      // ulaşılamadı; handler 503 döner.
      const status = error.status ?? 0;
      if (status >= 400 && status < 500) return null;
      throw error;
    }
    return data.user?.id ?? null;
  },
  async deleteUser(userId) {
    // Kalıcı silme (soft delete değil): auth.users satırı gider.
    const { error } = await admin.auth.admin.deleteUser(userId);
    if (error) throw error;
  },
}));
