# Uji Pemulihan E - Foto S3 terhapus tidak sengaja

- Waktu uji: 2026-12-10T11:02:38Z (UTC)
- Bucket: `temubarang-photobucket-y3hhvdkjytlr` (versioning aktif)

**Skenario:** objek foto dihapus langsung dari S3 (simulasi salah hapus / bug). **Harapan:** karena versioning aktif, penghapusan hanya membuat *delete marker*; versi asli bisa dipulihkan dan isinya identik (sha256 sama).

| Langkah | Aksi | Hasil |
|---|---|---|
| 1 | Kondisi awal: unduh foto laporan #8 | HTTP 200, sha256 2a5a6052e599b9d0... (cocok dgn asli: True) |
| 2 | KEGAGALAN: objek `items/8/c47b3238-4cf6-484a-9e71-02ac76af3671.png` terhapus (`aws s3api delete-object`) | DeleteMarker=True, VersionId marker=LKVHFQGiR.n898kIpNItii1lGlTb4iM8 |
| 3 | Unduh foto setelah terhapus | HTTP 404 (Response status code does not indicate success: 404 (Not Found)) |
| 4 | Daftar versi objek (`list-object-versions`) | versi F4kfLpa5LZNa1GvHftaau9CBiYV4VeS9 (IsLatest=False, 618 byte)<br>delete-marker LKVHFQGiR.n898kIpNItii1lGlTb4iM8 (IsLatest=True) |
| 5 | PEMULIHAN: hapus delete marker LKVHFQGiR.n898kIpNItii1lGlTb4iM8 | versi asli kembali menjadi versi terbaru |
| 6 | Unduh foto setelah pemulihan | HTTP 200, sha256 2a5a6052e599b9d0... (cocok dgn asli: True) |
