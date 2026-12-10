'use strict';

const { SecretsManagerClient, GetSecretValueCommand } = require('@aws-sdk/client-secrets-manager');
const { SSMClient, GetParameterCommand } = require('@aws-sdk/client-ssm');

/** Ambil secret JSON dari AWS Secrets Manager (kredensial via IAM instance profile). */
async function getSecretJson(secretId, region) {
  const client = new SecretsManagerClient({ region });
  const res = await client.send(new GetSecretValueCommand({ SecretId: secretId }));
  return JSON.parse(res.SecretString);
}

/** Ambil parameter SSM SecureString (didekripsi oleh KMS lewat SSM; kredensial via instance profile). */
async function getSecureParameter(name, region) {
  const client = new SSMClient({ region });
  const res = await client.send(new GetParameterCommand({ Name: name, WithDecryption: true }));
  return res.Parameter.Value;
}

/**
 * Baca instance-id dan availability zone dari Instance Metadata Service v2 (token wajib).
 * Di luar EC2 (laptop / CI) fungsi ini cepat gagal dan mengembalikan nilai "local".
 */
async function getInstanceMeta(timeoutMs = 1000) {
  const base = 'http://169.254.169.254/latest';
  try {
    const tokenRes = await fetch(`${base}/api/token`, {
      method: 'PUT',
      headers: { 'X-aws-ec2-metadata-token-ttl-seconds': '300' },
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (!tokenRes.ok) throw new Error(`IMDS token ${tokenRes.status}`);
    const token = await tokenRes.text();
    const get = async (path) => {
      const r = await fetch(`${base}/meta-data/${path}`, {
        headers: { 'X-aws-ec2-metadata-token': token },
        signal: AbortSignal.timeout(timeoutMs),
      });
      if (!r.ok) throw new Error(`IMDS ${path} ${r.status}`);
      return r.text();
    };
    const [instanceId, az, privateIp] = await Promise.all([
      get('instance-id'),
      get('placement/availability-zone'),
      get('local-ipv4'),
    ]);
    return { instanceId, az, privateIp };
  } catch {
    return { instanceId: 'local', az: 'local', privateIp: '127.0.0.1' };
  }
}

module.exports = { getSecretJson, getSecureParameter, getInstanceMeta };
