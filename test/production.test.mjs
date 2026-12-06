import { test } from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// Run separately from the source tests, after building the adapter-node output.
// A successful build alone misses runtime failures in the bundled dependencies.
test('production server renders pages and handles form actions', { timeout: 20000 }, async (t) => {
  const dataDir = await mkdtemp(join(tmpdir(), 'satoshisearch-production-test-'));
  const node = createServer((_request, response) => response.end('840000'));
  let app;
  t.after(async () => {
    for (const server of [app, node]) {
      if (!server?.listening) continue;
      server.closeAllConnections();
      await new Promise((resolve, reject) => server.close((error) => error ? reject(error) : resolve()));
    }
    await rm(dataDir, { recursive: true, force: true });
  });

  node.listen(0, '127.0.0.1');
  await once(node, 'listening');
  Object.assign(process.env, {
    NODE_ENV: 'production',
    HOST: '127.0.0.1',
    PORT: '0',
    PROTOCOL_HEADER: 'x-forwarded-proto',
    DATA_DIR: dataDir,
    MEMPOOL_API_URL: `http://127.0.0.1:${node.address().port}`,
    BITCOIN_RPC_URL: '',
    FULCRUM_HOST: '',
    SWEEP_DRY_RUN: 'true',
    RESCUE_DEST_ADDRESS: '',
    VAULT_KEY_HEX: '',
    RESCUE_WEBHOOK_URL: '',
    RESCUE_NOTIFY_CMD: ''
  });
  for (const name of ['ORIGIN', 'HOST_HEADER', 'PORT_HEADER', 'SOCKET_PATH']) {
    delete process.env[name];
  }

  ({ server: app } = await import('../build/index.js'));
  if (!app.listening) await once(app, 'listening');
  const origin = `http://127.0.0.1:${app.address().port}`;
  for (const path of ['/', '/satoshi', '/puzzles', '/keyspace', '/grinder', '/rescue', '/settings']) {
    const response = await fetch(origin + path, {
      headers: { cookie: 'session=hello%20world', 'x-forwarded-proto': 'http' },
      signal: AbortSignal.timeout(5000)
    });
    assert.equal(response.status, 200, `GET ${path}`);
    assert.match(await response.text(), /satoshi/);
  }

  const favicon = await fetch(`${origin}/favicon.svg`, { signal: AbortSignal.timeout(5000) });
  assert.equal(favicon.status, 200);
  assert.match(await favicon.text(), /<svg/);

  const postAction = (path, body = '', requestOrigin = origin) => fetch(origin + path, {
    method: 'POST',
    headers: {
      origin: requestOrigin,
      accept: 'application/json',
      'content-type': 'application/x-www-form-urlencoded',
      'x-sveltekit-action': 'true',
      'x-forwarded-proto': 'http'
    },
    body,
    signal: AbortSignal.timeout(5000)
  });
  const success = await postAction('/rescue?/verify');
  assert.equal(success.status, 200);
  assert.equal((await success.json()).type, 'success');

  const failure = await postAction('/settings?/saveRuntime', 'concurrency=0');
  assert.equal(failure.status, 400);
  const result = await failure.json();
  assert.equal(result.type, 'failure');
  assert.equal(result.status, 400);
  assert.match(result.data, /Concurrency must be a positive number/);

  const crossOrigin = await postAction('/rescue?/verify', '', 'https://untrusted.example');
  assert.equal(crossOrigin.status, 403);
  await crossOrigin.text();
});
