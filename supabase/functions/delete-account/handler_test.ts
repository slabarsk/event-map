// Çalıştırma: deno test supabase/functions
import { assertEquals } from "jsr:@std/assert@1";

import { type AccountAdmin, createHandler } from "./handler.ts";

const USER_JWT = "user-jwt";
const USER_ID = "00000000-0000-0000-0000-0000000000a1";
// Anon/publishable anahtar geçerli bir imzaya sahip olabilir ama kullanıcıya ait değildir.
const ANON_KEY = "anon-key";

/** Yalnızca USER_JWT bir kullanıcıya çözülür; silinen kimlikler kaydedilir. */
function fakeAdmin(overrides: Partial<AccountAdmin> = {}) {
  const deleted: string[] = [];
  const admin: AccountAdmin = {
    userIdFromToken: (jwt) => Promise.resolve(jwt === USER_JWT ? USER_ID : null),
    deleteUser: (id) => {
      deleted.push(id);
      return Promise.resolve();
    },
    ...overrides,
  };
  return { admin, deleted };
}

function request(init: { method?: string; auth?: string; body?: unknown } = {}): Request {
  const headers = new Headers({ "Content-Type": "application/json" });
  if (init.auth !== undefined) headers.set("Authorization", init.auth);
  return new Request("http://localhost/delete-account", {
    method: init.method ?? "POST",
    headers,
    body: init.body === undefined ? undefined : JSON.stringify(init.body),
  });
}

async function call(handler: (req: Request) => Promise<Response>, req: Request) {
  const res = await handler(req);
  const text = await res.text();
  return { status: res.status, body: text.startsWith("{") ? JSON.parse(text) : text };
}

// Silme hatalarının loglarını test çıktısından uzak tut.
function quietErrors(): () => void {
  const original = console.error;
  console.error = () => {};
  return () => (console.error = original);
}

Deno.test("Authorization başlığı yoksa 401, kimse silinmez", async () => {
  const { admin, deleted } = fakeAdmin();
  const res = await call(createHandler(admin), request());
  assertEquals(res.status, 401);
  assertEquals(res.body, { error: "unauthorized" });
  assertEquals(deleted, []);
});

Deno.test("Bearer olmayan başlık 401", async () => {
  const { admin, deleted } = fakeAdmin();
  const res = await call(createHandler(admin), request({ auth: USER_JWT }));
  assertEquals(res.status, 401);
  assertEquals(deleted, []);
});

Deno.test("anon anahtarıyla çağrı 401", async () => {
  const { admin, deleted } = fakeAdmin();
  const res = await call(createHandler(admin), request({ auth: `Bearer ${ANON_KEY}` }));
  assertEquals(res.status, 401);
  assertEquals(res.body, { error: "unauthorized" });
  assertEquals(deleted, []);
});

Deno.test("geçersiz ya da süresi dolmuş token 401", async () => {
  const { admin, deleted } = fakeAdmin();
  const res = await call(createHandler(admin), request({ auth: "Bearer bozuk.token.imza" }));
  assertEquals(res.status, 401);
  assertEquals(deleted, []);
});

Deno.test("yalnızca POST kabul edilir", async () => {
  const { admin, deleted } = fakeAdmin();
  const res = await call(createHandler(admin), request({ method: "GET", auth: `Bearer ${USER_JWT}` }));
  assertEquals(res.status, 405);
  assertEquals(deleted, []);
});

Deno.test("CORS ön isteği yetki istemez ve silmez", async () => {
  const { admin, deleted } = fakeAdmin();
  const res = await createHandler(admin)(request({ method: "OPTIONS" }));
  await res.body?.cancel();
  assertEquals(res.status, 200);
  assertEquals(res.headers.get("Access-Control-Allow-Methods"), "POST, OPTIONS");
  assertEquals(deleted, []);
});

Deno.test("geçerli token sahibinin hesabını siler", async () => {
  const { admin, deleted } = fakeAdmin();
  const res = await call(createHandler(admin), request({ auth: `Bearer ${USER_JWT}` }));
  assertEquals(res.status, 200);
  assertEquals(res.body, { deleted: true });
  assertEquals(deleted, [USER_ID]);
});

Deno.test("gövdedeki kullanıcı kimliği yok sayılır: yalnızca token sahibi silinir", async () => {
  const { admin, deleted } = fakeAdmin();
  const res = await call(
    createHandler(admin),
    request({
      auth: `Bearer ${USER_JWT}`,
      body: { user_id: "00000000-0000-0000-0000-0000000000ff", id: "başkası" },
    }),
  );
  assertEquals(res.status, 200);
  assertEquals(deleted, [USER_ID]);
});

Deno.test("silme başarısız olursa 500", async () => {
  const restore = quietErrors();
  try {
    const { admin } = fakeAdmin({ deleteUser: () => Promise.reject(new Error("db")) });
    const res = await call(createHandler(admin), request({ auth: `Bearer ${USER_JWT}` }));
    assertEquals(res.status, 500);
    assertEquals(res.body, { error: "delete_failed" });
  } finally {
    restore();
  }
});

Deno.test("auth servisine ulaşılamazsa 503, silme denenmez", async () => {
  const restore = quietErrors();
  try {
    const { admin, deleted } = fakeAdmin({
      userIdFromToken: () => Promise.reject(new TypeError("fetch failed")),
    });
    const res = await call(createHandler(admin), request({ auth: `Bearer ${USER_JWT}` }));
    assertEquals(res.status, 503);
    assertEquals(res.body, { error: "auth_unavailable" });
    assertEquals(deleted, []);
  } finally {
    restore();
  }
});
