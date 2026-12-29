const test = require('node:test');
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const WebSocket = require('ws');

test('Bridge Server routes GET/POST from iOS to Android WebSocket and returns response', async () => {
  const PORT = 18787;
  const TOKEN = 'test-token-123';

  const srv = spawn('node', ['dist/index.js'], {
    env: { ...process.env, PORT: String(PORT), BRIDGE_TOKEN: TOKEN },
    stdio: ['ignore', 'pipe', 'pipe'],
  });

  await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('Server start timeout')), 5000);
    srv.stdout.on('data', (chunk) => {
      if (chunk.toString().includes('Listening on')) {
        clearTimeout(timer);
        resolve();
      }
    });
  });

  try {
    // 1. Connect mock Android LSPosed WebSocket
    const ws = new WebSocket(`ws://127.0.0.1:${PORT}/ws/android`, {
      headers: { 'x-bridge-token': TOKEN },
    });

    await new Promise((resolve) => ws.on('open', resolve));

    ws.on('message', (raw) => {
      const req = JSON.parse(raw.toString());
      ws.send(
        JSON.stringify({
          requestId: req.requestId,
          statusCode: 200,
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({ echoedUrl: req.url, method: req.method }),
          error: null,
        })
      );
    });

    // 2. Send HTTP request simulating iOS Client
    const res = await fetch(`http://127.0.0.1:${PORT}/api/request`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${TOKEN}`,
      },
      body: JSON.stringify({
        method: 'GET',
        url: 'https://api.wibuku.app/v1/anime',
      }),
    });

    assert.equal(res.status, 200);
    const json = await res.json();
    assert.equal(json.statusCode, 200);
    assert.deepEqual(JSON.parse(json.body), {
      echoedUrl: 'https://api.wibuku.app/v1/anime',
      method: 'GET',
    });

    ws.close();
  } finally {
    srv.kill();
  }
});
