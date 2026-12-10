# Bukti Uji Fungsional API

- Waktu uji: 2026-12-10T10:09:07.778Z (UTC)
- Target: `https://d3b03vz2t1i0qe.cloudfront.net`
- Hasil: **17/17 PASS**

Menguji semua endpoint (health, CRUD, filter, foto S3, statistik) serta distribusi load balancer.

| # | Skenario | Hasil | Status HTTP | Waktu | Keterangan |
|---|---|---|---|---|---|
| 1 | GET /health (liveness) | PASS | 200 | 232 ms | instance=i-0b6fb7025fc2b58d3 az=us-east-1b |
| 2 | GET /health/ready (readiness + koneksi RDS) | PASS | 200 | 34 ms | db=up |
| 3 | GET /api/meta (info instance & dependensi) | PASS | 200 | 14 ms | version=1.0.0-de4ac20-release storage=s3 |
| 4 | GET / (frontend statis) | PASS | 200 | 39 ms | |
| 5 | POST /api/items (laporan barang hilang) | PASS | 201 | 72 ms | id=1 createdBy=i-0a7b5b379ae3dfa49 |
| 6 | POST /api/items (laporan barang ditemukan) | PASS | 201 | 39 ms | id=2 |
| 7 | GET /api/items (daftar) | PASS | 200 | 17 ms | total=2 |
| 8 | GET /api/items?type=found&q=... (filter + pencarian) | PASS | 200 | 19 ms | total=1 |
| 9 | GET /api/items/:id (detail) | PASS | 200 | 12 ms | |
| 10 | PATCH /api/items/:id (ubah status -> claimed) | PASS | 200 | 20 ms | status=claimed |
| 11 | POST /api/items/:id/photo (unggah foto ke S3) | PASS | 201 | 135 ms | key=items/1/5fa0e5fa-f61c-45fb-bcdd-603dd6100a84.png bytes=462 |
| 12 | GET /api/items/:id/photo (redirect ke presigned URL) | PASS | 302 | 43 ms | host=temubarang-photobucket-y3hhvdkjytlr.s3.us-east-1.amazonaws.com |
| 13 | Unduh foto via presigned URL S3 (isi identik) | PASS | 200 | 45 ms | sha256 cocok=true |
| 14 | GET /api/stats (statistik) | PASS | 200 | 10 ms | total=2 claimed=1 |
| 15 | DELETE /api/items/:id | PASS | 204 | 15 ms | |
| 16 | GET item yang sudah dihapus -> 404 | PASS | 404 | 9 ms | |
| 17 | 30x GET /api/meta -> dilayani >= 2 instance EC2 (load balancing) | PASS | - | - | i-0a7b5b379ae3dfa49: 16, i-0b6fb7025fc2b58d3: 14 |

## Catatan

- Distribusi 30 request ke instance: i-0a7b5b379ae3dfa49: 16, i-0b6fb7025fc2b58d3: 14
- Item uji yang dibiarkan tersimpan untuk demo: #1

## Log request / response (cuplikan)

> Skrip uji mencatat header dan body setiap request. Salinan di repo hanya memuat cuplikan representatif
> agar ringkas, disalin dari keluaran skrip. Header keamanan (CSP, HSTS, via CloudFront, dll.) yang
> identik di semua respons hanya ditampilkan pada cuplikan pertama, dan pada #11 hanya field body yang
> relevan dengan foto yang ditampilkan.

### 1. GET /health (liveness)

```http
GET https://d3b03vz2t1i0qe.cloudfront.net/health

HTTP 200
content-type: application/json; charset=utf-8
x-served-by: i-0b6fb7025fc2b58d3
x-served-az: us-east-1b
strict-transport-security: max-age=31536000; includeSubDomains
content-security-policy: default-src 'self';base-uri 'self';font-src 'self' https: data:;form-action 'self';frame-ancestors 'none';img-src 'self' data: https://temubarang-photobucket-y3hhvdkjytlr.s3.us-east-1.amazonaws.com https://temubarang-photobucket-y3hhvdkjytlr.s3.amazonaws.com;object-src 'none';script-src 'self';script-src-attr 'none';style-src 'self';connect-src 'self'
x-content-type-options: nosniff
x-frame-options: SAMEORIGIN
x-cache: Miss from cloudfront
via: 1.1 efd018339fb933da4091a352324c115e.cloudfront.net (CloudFront)

{
"status": "ok",
"instanceId": "i-0b6fb7025fc2b58d3",
"az": "us-east-1b",
"version": "1.0.0-de4ac20-release"
}
```

### 3. GET /api/meta (info instance & dependensi)

```http
GET https://d3b03vz2t1i0qe.cloudfront.net/api/meta

HTTP 200
content-type: application/json; charset=utf-8
x-served-by: i-0b6fb7025fc2b58d3
x-served-az: us-east-1b
ratelimit: limit=120, remaining=119, reset=60
ratelimit-policy: 120;w=60

{
"app": "temubarang",
"version": "1.0.0-de4ac20-release",
"instanceId": "i-0b6fb7025fc2b58d3",
"az": "us-east-1b",
"privateIp": "10.20.11.170",
"uptimeSec": 35,
"db": {
"driver": "mysql",
"ready": true
},
"storage": "s3",
"clientIp": "54.210.94.205",
"time": "2026-12-10T10:09:08.064Z"
}
```

### 5. POST /api/items (laporan barang hilang)

```http
POST https://d3b03vz2t1i0qe.cloudfront.net/api/items
x-api-key: ****F3fr
Content-Type: application/json

{"title":"Dompet kulit coklat [mxheab42]","type":"lost","location":"Perpustakaan pusat lt. 2","contact":"dharu@example.com","description":"Berisi KTM dan kartu e-money","occurredOn":"2026-12-08"}

HTTP 201
content-type: application/json; charset=utf-8
location: /api/items/1
x-served-by: i-0a7b5b379ae3dfa49
x-served-az: us-east-1a
ratelimit: limit=30, remaining=29, reset=60
ratelimit-policy: 30;w=60

{
"id": 1,
"title": "Dompet kulit coklat [mxheab42]",
"description": "Berisi KTM dan kartu e-money",
"type": "lost",
"status": "open",
"location": "Perpustakaan pusat lt. 2",
"contact": "dharu@example.com",
"occurredOn": "2026-12-08",
"createdBy": "i-0a7b5b379ae3dfa49",
"createdAt": "2026-12-10T10:09:08.150Z",
"updatedAt": "2026-12-10T10:09:08.150Z",
"hasPhoto": false,
"photoUrl": null
}
```

### 10. PATCH /api/items/:id (ubah status -> claimed)

```http
PATCH https://d3b03vz2t1i0qe.cloudfront.net/api/items/2
x-api-key: ****F3fr
Content-Type: application/json

{"status":"claimed"}

HTTP 200
content-type: application/json; charset=utf-8
x-served-by: i-0a7b5b379ae3dfa49
x-served-az: us-east-1a

{
"id": 2,
"title": "Kunci motor gantungan biru [mxheab42]",
"description": "",
"type": "found",
"status": "claimed",
"location": "Parkiran Fakultas Teknik",
"contact": "Pos satpam FT",
"occurredOn": "2026-12-09",
"createdBy": "i-0b6fb7025fc2b58d3",
"createdAt": "2026-12-10T10:09:08.203Z",
"updatedAt": "2026-12-10T10:09:08.279Z",
"hasPhoto": false,
"photoUrl": null
}
```

### 11. POST /api/items/:id/photo (unggah foto ke S3)

```http
POST https://d3b03vz2t1i0qe.cloudfront.net/api/items/1/photo
x-api-key: ****F3fr

<multipart/form-data>

HTTP 201
content-type: application/json; charset=utf-8
x-served-by: i-0a7b5b379ae3dfa49
x-served-az: us-east-1a

{
"id": 1,
"title": "Dompet kulit coklat [mxheab42]",
"hasPhoto": true,
"photoUrl": "/api/items/1/photo",
"photo": {
"key": "items/1/5fa0e5fa-f61c-45fb-bcdd-603dd6100a84.png",
"bytes": 462,
"contentType": "image/png"
}
}
```

### 12. GET /api/items/:id/photo (redirect ke presigned URL)

```http
GET https://d3b03vz2t1i0qe.cloudfront.net/api/items/1/photo

HTTP 302
content-type: text/plain; charset=utf-8
location: https://temubarang-photobucket-y3hhvdkjytlr.s3.us-east-1.amazonaws.com/items/1/5fa0e5fa-f61c-45fb-bcdd-603dd6100a84.png?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Content-Sha256=UNSIGNED-PAYLOAD&X-Amz-Credential=<disamarkan>&X-Amz-Date=20261210T100908Z&X-Amz-Expires=300&X-Amz-Security-Token=<disamarkan>&X-Amz-Signature=<disamarkan>&X-Amz-SignedHeaders=host&x-amz-checksum-mode=ENABLED&x-id=GetObject
x-served-by: i-0b6fb7025fc2b58d3
x-served-az: us-east-1b
```

### 13. Unduh foto via presigned URL S3 (isi identik)

```http
GET https://temubarang-photobucket-y3hhvdkjytlr.s3.us-east-1.amazonaws.com/items/1/5fa0e5fa-f61c-45fb-bcdd-603dd6100a84.png?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Content-Sha256=UNSIGNED-PAYLOAD&X-Amz-Credential=<disamarkan>&X-Amz-Date=20261210T100908Z&X-Amz-Expires=300&X-Amz-Security-Token=<disamarkan>&X-Amz-Signature=<disamarkan>&X-Amz-SignedHeaders=host&x-amz-checksum-mode=ENABLED&x-id=GetObject

HTTP 200
content-type: image/png

<462 byte gambar, sha256=e4059b7d72d95331...>
```

### 14. GET /api/stats (statistik)

```http
GET https://d3b03vz2t1i0qe.cloudfront.net/api/stats

HTTP 200
content-type: application/json; charset=utf-8
x-served-by: i-0a7b5b379ae3dfa49
x-served-az: us-east-1a

{
"total": 2,
"byType": {
"lost": 1,
"found": 1
},
"byStatus": {
"open": 1,
"claimed": 1,
"closed": 0
}
}
```

### 16. GET item yang sudah dihapus -> 404

```http
GET https://d3b03vz2t1i0qe.cloudfront.net/api/items/2

HTTP 404
content-type: application/json; charset=utf-8
x-served-by: i-0b6fb7025fc2b58d3
x-served-az: us-east-1b
x-cache: Error from cloudfront

{
"error": "item tidak ditemukan",
"requestId": "2324d5e6-9581-44da-bb46-efec2d966efb"
}
```
