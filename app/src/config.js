'use strict';

function int(value, fallback) {
  const n = Number.parseInt(value, 10);
  return Number.isFinite(n) ? n : fallback;
}

/**
 * Semua konfigurasi dibaca dari environment variable.
 * Di EC2, nilainya ditulis oleh user data ke /etc/temubarang.env (hanya ARN/nama, BUKAN rahasia).
 * Rahasia (password DB dan API key) diambil saat runtime dari AWS Secrets Manager, atau dari
 * SSM Parameter Store (SecureString, KMS) di lab yang tidak mengizinkan Secrets Manager.
 */
function loadConfig(env = process.env) {
  return {
    port: int(env.PORT, 3000),
    appVersion: env.APP_VERSION || 'dev',
    region: env.AWS_REGION || env.AWS_DEFAULT_REGION || 'us-east-1',

    // 'mysql' (produksi, RDS) atau 'memory' (dev lokal / unit test)
    dbDriver: env.DB_DRIVER || 'mysql',
    dbHost: env.DB_HOST,
    dbPort: int(env.DB_PORT, 3306),
    dbName: env.DB_NAME || 'temubarang',
    dbSecretArn: env.DB_SECRET_ARN,
    dbUser: env.DB_USER,
    dbPassword: env.DB_PASSWORD,
    // Alternatif Secrets Manager: nama parameter SSM SecureString berisi password DB
    dbPasswordParam: env.DB_PASSWORD_PARAM,
    // 'verify' (default, CA Amazon RDS) | 'insecure' (dev lokal: TLS tanpa verifikasi) | 'false'
    dbSsl: env.DB_SSL || 'verify',

    apiKeySecretArn: env.API_KEY_SECRET_ARN,
    apiKey: env.API_KEY,
    apiKeyParam: env.API_KEY_PARAM,

    photoBucket: env.PHOTO_BUCKET,
    photoMaxBytes: int(env.PHOTO_MAX_BYTES, 2 * 1024 * 1024),

    // Jumlah proxy tepercaya di depan aplikasi (CloudFront + ALB = 2, ALB saja = 1)
    trustProxy: int(env.TRUST_PROXY, 0),
    rateLimitPerMin: int(env.RATE_LIMIT_PER_MIN, 120),
    writeRateLimitPerMin: int(env.WRITE_RATE_LIMIT_PER_MIN, 30),
  };
}

module.exports = { loadConfig };
