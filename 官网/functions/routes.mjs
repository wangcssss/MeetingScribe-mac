// 下载门禁：兑换码即授权凭证，本站不要求登录。
// 浏览器只调用本 Function 的同源接口，数据库与存储凭证由平台注入，不进前端。
export function application({ db, storage, BackendError }) {
  const fail = (code, status) => { throw new BackendError(code, status); };
  const rows = result => { if (result.error) fail(result.error.code ?? 'db_error', result.error.status ?? 503); return result.data; };

  async function input(request) {
    if (!request.headers.get('content-type')?.startsWith('application/json')) fail('invalid_input', 400);
    const reader = request.body?.getReader(); if (!reader) fail('invalid_input', 400);
    let size = 0; const chunks = [];
    try {
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        size += value.length;
        if (size > 4096) { await reader.cancel(); fail('payload_too_large', 413); }
        chunks.push(value);
      }
    } finally { reader.releaseLock(); }
    const bytes = new Uint8Array(size); let offset = 0;
    for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
    try { return JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes)); }
    catch { fail('invalid_input', 400); }
  }

  // 发放侧的格式：MS-XXXX-XXXX，去掉易混字符（0/O、1/I）。
  const normalize = raw => typeof raw === 'string'
    ? raw.trim().toUpperCase().replace(/[\s_]+/g, '-') : '';
  const CODE_RE = /^MS-[A-Z2-9]{4}-[A-Z2-9]{4}$/;

  const DMG_PATH = 'release/MeetingScribe-1.0-arm64.dmg';
  const LINK_TTL_SECONDS = 600;

  return async ctx => {
    const request = ctx.request;
    const pathname = new URL(request.url).pathname;
    const match = pathname.match(/^\/(?:functions\/v1\/)?(?:app|app-d[0-9a-f]{32})(\/.*)?$/);
    if (!match) fail('not_found', 404);
    const path = match[1] || '/';

    if (path === '/api/health' && request.method === 'GET') return Response.json({ ok: true });

    if (path === '/api/redeem' && request.method === 'POST') {
      const body = await input(request);
      const code = normalize(body?.code);
      if (!CODE_RE.test(code)) fail('invalid_code', 400);

      // 原子 CAS：同一码并发只有一发能把它从 unused 改成 used。
      const consumed = rows(await db.from('licenses')
        .update({ status: 'used', used_at: new Date().toISOString() })
        .eq('code', code).eq('status', 'unused')
        .select('id'));
      if (!consumed?.length) {
        const seen = rows(await db.from('licenses')
          .select('status').eq('code', code).limit(1));
        fail(seen?.length ? 'code_already_used' : 'invalid_code', 409);
      }

      const signed = await storage.createSignedUrl(DMG_PATH, LINK_TTL_SECONDS);
      return Response.json({ ok: true, ...signed, expires_in: LINK_TTL_SECONDS });
    }

    fail('not_found', 404);
  };
}
