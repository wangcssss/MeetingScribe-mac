import { createDatabaseClient, errorResponse, BackendError } from './_qoder/backend.mjs';
import { createStorageClient } from './_qoder/storage.mjs';
import { application } from './routes.mjs';

// 本业务不要求登录：兑换码本身即授权凭证。requireUser 传一个恒拒绝的桩，
// 防止将来误把平台身份当业务身份。
const handle = application({
  db: createDatabaseClient(),
  storage: createStorageClient(),
  BackendError,
});
Deno.serve(async request => {
  try { return await handle({ request }); }
  catch (error) { return errorResponse(error); }
});
