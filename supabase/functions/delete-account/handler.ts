// delete-account isteğinin mantığı. Supabase istemcisi dışarıdan verilir;
// böylece yetki kontrolleri ağ ve anahtar olmadan test edilir (handler_test.ts).

export interface AccountAdmin {
  /**
   * JWT'nin ait olduğu kullanıcının kimliği. Anon/publishable anahtar, süresi
   * dolmuş ya da geçersiz token ve artık var olmayan kullanıcı için null.
   */
  userIdFromToken(jwt: string): Promise<string | null>;

  /** Kullanıcıyı kalıcı olarak siler; başarısız olursa hata fırlatır. */
  deleteUser(userId: string): Promise<void>;
}

export const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

function bearerToken(req: Request): string | null {
  const match = /^Bearer\s+(\S+)\s*$/i.exec(req.headers.get("Authorization") ?? "");
  return match ? match[1] : null;
}

export function createHandler(admin: AccountAdmin): (req: Request) => Promise<Response> {
  return async (req) => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
    if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

    const token = bearerToken(req);
    if (token === null) return json({ error: "unauthorized" }, 401);

    let userId: string | null;
    try {
      userId = await admin.userIdFromToken(token);
    } catch (error) {
      console.error("delete-account: token doğrulanamadı", (error as Error).name);
      return json({ error: "auth_unavailable" }, 503);
    }
    if (userId === null) return json({ error: "unauthorized" }, 401);

    // Silinecek hesap yalnızca token'dan gelir; gövdedeki hiçbir alan okunmaz.
    try {
      await admin.deleteUser(userId);
    } catch (error) {
      // Kullanıcı kimliği ve e-posta loglanmaz.
      console.error("delete-account: silme başarısız", (error as Error).name);
      return json({ error: "delete_failed" }, 500);
    }
    return json({ deleted: true });
  };
}
