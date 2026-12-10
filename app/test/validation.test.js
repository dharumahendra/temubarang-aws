'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { validateItem, parseId, parseListQuery, sniffImage } = require('../src/validation');

const valid = { title: 'Dompet coklat', type: 'lost', location: 'Perpustakaan pusat', contact: 'Pos satpam' };

test('validateItem menerima payload valid dan mengisi status default', () => {
  const { errors, value } = validateItem(valid);
  assert.deepEqual(errors, []);
  assert.equal(value.status, 'open');
  assert.equal(value.title, 'Dompet coklat');
});

test('validateItem menolak field wajib yang kosong dan field asing', () => {
  const { errors } = validateItem({ title: 'ab', role: 'admin' });
  assert.ok(errors.includes('field tidak dikenal: role'));
  assert.ok(errors.some((e) => e.startsWith('title harus')));
  assert.ok(errors.some((e) => e.startsWith('type wajib')));
  assert.ok(errors.includes('location wajib diisi'));
});

test('validateItem menolak tipe data salah, enum salah, dan tanggal masa depan', () => {
  const { errors } = validateItem({ ...valid, title: 123, type: 'stolen', status: 'x', occurredOn: '2999-01-01' });
  assert.ok(errors.includes('title harus berupa string'));
  assert.ok(errors.some((e) => e.startsWith('type harus')));
  assert.ok(errors.some((e) => e.startsWith('status harus')));
  assert.ok(errors.includes('occurredOn tidak boleh di masa depan'));
});

test('validateItem partial (PATCH) butuh minimal satu field', () => {
  assert.deepEqual(validateItem({}, { partial: true }).errors, ['tidak ada field yang diubah']);
  assert.deepEqual(validateItem({ status: 'claimed' }, { partial: true }).value, { status: 'claimed' });
});

test('validateItem menolak body non-objek', () => {
  assert.deepEqual(validateItem([1, 2]).errors, ['body harus berupa objek JSON']);
  assert.deepEqual(validateItem(null).errors, ['body harus berupa objek JSON']);
});

test('parseId hanya menerima bilangan bulat positif', () => {
  assert.equal(parseId('42'), 42);
  for (const bad of ['0', '-1', '1.5', '1 OR 1=1', '01', 'abc', '99999999999']) assert.equal(parseId(bad), null, bad);
});

test('parseListQuery memvalidasi filter dan paging', () => {
  assert.deepEqual(parseListQuery({ type: 'found', limit: '10' }).value, { type: 'found', limit: 10, offset: 0 });
  assert.equal(parseListQuery({ limit: '1000' }).errors.length, 1);
  assert.equal(parseListQuery({ status: 'deleted' }).errors.length, 1);
});

test('sniffImage mengenali magic bytes, bukan ekstensi', () => {
  const png = Buffer.from('89504e470d0a1a0a0000000d49484452', 'hex');
  const jpg = Buffer.from('ffd8ffe000104a4649460001', 'hex');
  const webp = Buffer.concat([Buffer.from('RIFF'), Buffer.alloc(4), Buffer.from('WEBPVP8 ')]);
  assert.equal(sniffImage(png).mime, 'image/png');
  assert.equal(sniffImage(jpg).mime, 'image/jpeg');
  assert.equal(sniffImage(webp).mime, 'image/webp');
  assert.equal(sniffImage(Buffer.from('<?php echo "hi"; ?>')), null);
});
