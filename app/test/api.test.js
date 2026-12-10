'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { createApp } = require('../src/app');
const { MemoryRepo } = require('../src/repo/memory');
const { MemoryStorage } = require('../src/storage/s3');
const { loadConfig } = require('../src/config');

const API_KEY = 'test-key-0123456789abcdef';
const PNG = Buffer.concat([Buffer.from('89504e470d0a1a0a0000000d49484452', 'hex'), Buffer.alloc(64)]);

async function startServer(overrides = {}) {
  const config = { ...loadConfig({}), appVersion: 'test', rateLimitPerMin: 1000, writeRateLimitPerMin: 1000, ...overrides };
  const repo = new MemoryRepo();
  const storage = new MemoryStorage();
  const state = { dbReady: true, shuttingDown: false };
  const silent = { log() {}, error() {} };
  const app = createApp({
    config, repo, storage, apiKey: API_KEY, state, logger: silent,
    meta: { instanceId: 'i-test123', az: 'test-1a', privateIp: '10.0.0.1' },
  });
  const server = await new Promise((resolve) => { const s = app.listen(0, () => resolve(s)); });
  const base = `http://127.0.0.1:${server.address().port}`;
  const call = async (path, { method = 'GET', body, key, headers = {}, raw } = {}) => {
    const h = { ...headers };
    if (key) h['x-api-key'] = key;
    let payload = raw;
    if (body !== undefined) {
      h['Content-Type'] = 'application/json';
      payload = JSON.stringify(body);
    }
    const res = await fetch(base + path, { method, headers: h, body: payload, redirect: 'manual' });
    const text = await res.text();
    let json = null;
    try { json = JSON.parse(text); } catch { /* bukan JSON */ }
    return { status: res.status, headers: res.headers, json, text };
  };
  return { server, repo, storage, state, call, close: () => new Promise((r) => server.close(r)) };
}

const ITEM = { title: 'Laptop abu-abu', type: 'found', location: 'Lab Komputer 2', contact: 'admin lab', occurredOn: '2026-12-01' };

test('health, readiness, dan meta', async (t) => {
  const s = await startServer();
  t.after(s.close);
  const h = await s.call('/health');
  assert.equal(h.status, 200);
  assert.equal(h.json.status, 'ok');
  assert.equal(h.headers.get('x-served-by'), 'i-test123');
  assert.equal((await s.call('/health/ready')).status, 200);
  const m = await s.call('/api/meta');
  assert.equal(m.json.instanceId, 'i-test123');
  // header keamanan dari helmet
  assert.ok(h.headers.get('content-security-policy'));
  assert.equal(h.headers.get('x-content-type-options'), 'nosniff');
  assert.equal(h.headers.get('x-powered-by'), null);
});

test('CRUD lengkap dengan API key', async (t) => {
  const s = await startServer();
  t.after(s.close);
  const created = await s.call('/api/items', { method: 'POST', body: ITEM, key: API_KEY });
  assert.equal(created.status, 201);
  assert.equal(created.json.status, 'open');
  assert.equal(created.json.createdBy, 'i-test123');
  const id = created.json.id;

  const list = await s.call('/api/items?type=found');
  assert.equal(list.json.total, 1);
  assert.equal((await s.call(`/api/items/${id}`)).json.title, ITEM.title);

  const patched = await s.call(`/api/items/${id}`, { method: 'PATCH', body: { status: 'claimed' }, key: API_KEY });
  assert.equal(patched.status, 200);
  assert.equal(patched.json.status, 'claimed');
  assert.equal((await s.call('/api/stats')).json.byStatus.claimed, 1);

  assert.equal((await s.call(`/api/items/${id}`, { method: 'DELETE', key: API_KEY })).status, 204);
  assert.equal((await s.call(`/api/items/${id}`)).status, 404);
});

test('operasi tulis ditolak tanpa / dengan API key salah', async (t) => {
  const s = await startServer();
  t.after(s.close);
  assert.equal((await s.call('/api/items', { method: 'POST', body: ITEM })).status, 401);
  assert.equal((await s.call('/api/items', { method: 'POST', body: ITEM, key: 'salah-salah-salah-salah' })).status, 403);
  assert.equal((await s.call('/api/items/1', { method: 'DELETE' })).status, 401);
  assert.equal((await s.call('/api/items')).json.total, 0);
});

test('validasi input, id aneh, JSON rusak, dan payload besar', async (t) => {
  const s = await startServer();
  t.after(s.close);
  const bad = await s.call('/api/items', { method: 'POST', body: { title: 'x' }, key: API_KEY });
  assert.equal(bad.status, 400);
  assert.ok(Array.isArray(bad.json.details));
  assert.equal((await s.call('/api/items/1%20OR%201=1')).status, 400);
  const broken = await s.call('/api/items', {
    method: 'POST', raw: '{"title": ', key: API_KEY, headers: { 'Content-Type': 'application/json' },
  });
  assert.equal(broken.status, 400);
  const big = await s.call('/api/items', { method: 'POST', body: { ...ITEM, description: 'a'.repeat(20000) }, key: API_KEY });
  assert.equal(big.status, 413);
});

test('payload SQL injection / XSS disimpan sebagai teks biasa', async (t) => {
  const s = await startServer();
  t.after(s.close);
  const evil = { ...ITEM, title: "'; DROP TABLE items; --", description: '<img src=x onerror=alert(1)>' };
  const r = await s.call('/api/items', { method: 'POST', body: evil, key: API_KEY });
  assert.equal(r.status, 201);
  assert.equal(r.json.title, evil.title);
  assert.equal((await s.call('/api/items?q=DROP')).json.total, 1);
});

test('upload foto: validasi magic bytes, ukuran, dan presigned redirect', async (t) => {
  const s = await startServer({ photoMaxBytes: 1024 });
  t.after(s.close);
  const { json: item } = await s.call('/api/items', { method: 'POST', body: ITEM, key: API_KEY });
  const send = (buf, name, type) => {
    const fd = new FormData();
    fd.append('photo', new Blob([buf], { type }), name);
    return s.call(`/api/items/${item.id}/photo`, { method: 'POST', raw: fd, key: API_KEY });
  };
  const ok = await send(PNG, 'a.png', 'image/png');
  assert.equal(ok.status, 201);
  assert.equal(ok.json.hasPhoto, true);
  assert.match(ok.json.photo.key, /^items\/\d+\/[0-9a-f-]+\.png$/);
  assert.equal(s.storage.objects.size, 1);

  // file HTML yang mengaku image/png ditolak berdasarkan isi (bukan dari ekstensi / Content-Type)
  assert.equal((await send(Buffer.from('<html><body>bukan gambar</body></html>'), 'x.png', 'image/png')).status, 415);
  assert.equal((await send(Buffer.alloc(4096, 1), 'big.png', 'image/png')).status, 413);

  const photo = await s.call(`/api/items/${item.id}/photo`);
  assert.equal(photo.status, 302);
  assert.match(photo.headers.get('location'), /signed=1/);

  // tanpa API key upload ditolak sebelum file diproses
  const fd = new FormData();
  fd.append('photo', new Blob([PNG], { type: 'image/png' }), 'a.png');
  assert.equal((await s.call(`/api/items/${item.id}/photo`, { method: 'POST', raw: fd })).status, 401);
});

test('rate limiting mengembalikan 429', async (t) => {
  const s = await startServer({ rateLimitPerMin: 5 });
  t.after(s.close);
  const codes = [];
  for (let i = 0; i < 8; i += 1) codes.push((await s.call('/api/items')).status);
  assert.deepEqual(codes.slice(0, 5), [200, 200, 200, 200, 200]);
  assert.ok(codes.slice(5).every((c) => c === 429));
});

test('database mati -> API 503 tetapi liveness tetap 200, lalu pulih', async (t) => {
  const s = await startServer();
  t.after(s.close);
  s.repo.failing = true;
  assert.equal((await s.call('/health')).status, 200);
  assert.equal((await s.call('/health/ready')).status, 503);
  const r = await s.call('/api/items');
  assert.equal(r.status, 503);
  assert.equal(r.headers.get('retry-after'), '5');
  s.repo.failing = false;
  assert.equal((await s.call('/api/items')).status, 200);
});

test('saat shutdown, liveness 503 agar ALB berhenti mengirim trafik', async (t) => {
  const s = await startServer();
  t.after(s.close);
  s.state.shuttingDown = true;
  assert.equal((await s.call('/health')).status, 503);
});
