# Bukti Unit Test

- Waktu: 2026-12-10T10:09:07Z (UTC)
- Perintah: `cd app; npm test`

```text

> temubarang@1.0.0 test
> node --test "test/**/*.test.js"

TAP version 13
# Subtest: health, readiness, dan meta
ok 1 - health, readiness, dan meta
---
duration_ms: 152.440542
type: 'test'
...
# Subtest: CRUD lengkap dengan API key
ok 2 - CRUD lengkap dengan API key
---
duration_ms: 96.965351
type: 'test'
...
# Subtest: operasi tulis ditolak tanpa / dengan API key salah
ok 3 - operasi tulis ditolak tanpa / dengan API key salah
---
duration_ms: 23.546078
type: 'test'
...
# Subtest: validasi input, id aneh, JSON rusak, dan payload besar
ok 4 - validasi input, id aneh, JSON rusak, dan payload besar
---
duration_ms: 22.743343
type: 'test'
...
# Subtest: payload SQL injection / XSS disimpan sebagai teks biasa
ok 5 - payload SQL injection / XSS disimpan sebagai teks biasa
---
duration_ms: 17.464828
type: 'test'
...
# Subtest: upload foto: validasi magic bytes, ukuran, dan presigned redirect
ok 6 - upload foto: validasi magic bytes, ukuran, dan presigned redirect
---
duration_ms: 57.855629
type: 'test'
...
# Subtest: rate limiting mengembalikan 429
ok 7 - rate limiting mengembalikan 429
---
duration_ms: 28.989798
type: 'test'
...
# Subtest: database mati -> API 503 tetapi liveness tetap 200, lalu pulih
ok 8 - database mati -> API 503 tetapi liveness tetap 200, lalu pulih
---
duration_ms: 13.780395
type: 'test'
...
# Subtest: saat shutdown, liveness 503 agar ALB berhenti mengirim trafik
ok 9 - saat shutdown, liveness 503 agar ALB berhenti mengirim trafik
---
duration_ms: 8.291669
type: 'test'
...
# Subtest: validateItem menerima payload valid dan mengisi status default
ok 10 - validateItem menerima payload valid dan mengisi status default
---
duration_ms: 4.474816
type: 'test'
...
# Subtest: validateItem menolak field wajib yang kosong dan field asing
ok 11 - validateItem menolak field wajib yang kosong dan field asing
---
duration_ms: 0.51132
type: 'test'
...
# Subtest: validateItem menolak tipe data salah, enum salah, dan tanggal masa depan
ok 12 - validateItem menolak tipe data salah, enum salah, dan tanggal masa depan
---
duration_ms: 3.878333
type: 'test'
...
# Subtest: validateItem partial (PATCH) butuh minimal satu field
ok 13 - validateItem partial (PATCH) butuh minimal satu field
---
duration_ms: 0.457642
type: 'test'
...
# Subtest: validateItem menolak body non-objek
ok 14 - validateItem menolak body non-objek
---
duration_ms: 0.244785
type: 'test'
...
# Subtest: parseId hanya menerima bilangan bulat positif
ok 15 - parseId hanya menerima bilangan bulat positif
---
duration_ms: 0.361889
type: 'test'
...
# Subtest: parseListQuery memvalidasi filter dan paging
ok 16 - parseListQuery memvalidasi filter dan paging
---
duration_ms: 0.4501
type: 'test'
...
# Subtest: sniffImage mengenali magic bytes, bukan ekstensi
ok 17 - sniffImage mengenali magic bytes, bukan ekstensi
---
duration_ms: 1.154815
type: 'test'
...
1..17
# tests 17
# suites 0
# pass 17
# fail 0
# cancelled 0
# skipped 0
# todo 0
# duration_ms 1137.554997
```
