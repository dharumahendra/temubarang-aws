'use strict';

const { S3Client, PutObjectCommand, GetObjectCommand, DeleteObjectCommand } = require('@aws-sdk/client-s3');
const { getSignedUrl } = require('@aws-sdk/s3-request-presigner');

/**
 * Penyimpanan foto di S3. Bucket bersifat privat (Block Public Access aktif),
 * jadi foto hanya bisa diakses lewat presigned URL berumur pendek.
 * Kredensial berasal dari IAM instance profile (LabInstanceProfile), bukan access key.
 */
class S3Storage {
  constructor({ bucket, region }) {
    this.bucket = bucket;
    this.kind = 's3';
    this.client = new S3Client({ region });
  }

  async put(key, body, contentType) {
    await this.client.send(new PutObjectCommand({
      Bucket: this.bucket,
      Key: key,
      Body: body,
      ContentType: contentType,
      ServerSideEncryption: 'AES256',
      CacheControl: 'private, max-age=300',
    }));
  }

  async signedUrl(key, expiresIn = 300) {
    return getSignedUrl(this.client, new GetObjectCommand({ Bucket: this.bucket, Key: key }), { expiresIn });
  }

  async remove(key) {
    await this.client.send(new DeleteObjectCommand({ Bucket: this.bucket, Key: key }));
  }
}

/** Implementasi in-memory untuk unit test / dev lokal. */
class MemoryStorage {
  constructor() {
    this.kind = 'memory';
    this.objects = new Map();
  }

  async put(key, body, contentType) {
    this.objects.set(key, { body, contentType });
  }

  async signedUrl(key) {
    return `https://example.invalid/${encodeURIComponent(key)}?signed=1`;
  }

  async remove(key) {
    this.objects.delete(key);
  }
}

module.exports = { S3Storage, MemoryStorage };
