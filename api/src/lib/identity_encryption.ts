import { createCipheriv, createDecipheriv, createHmac, randomBytes } from 'crypto';
import { config } from '../config';
import { AppError } from '../errors';

export type EncryptedIdentityNumber = {
  ciphertext: string;
  iv: string;
  authTag: string;
  fingerprint: string;
  last4: string;
};

function encryptionKey(): Buffer {
  const encoded = config().KYC_DATA_ENCRYPTION_KEY.trim();
  const key = Buffer.from(encoded, 'base64');
  if (!encoded || key.length !== 32) {
    throw new AppError(
      'IDENTITY_DATA_NOT_CONFIGURED',
      503,
      'Identity review is not configured yet. Please try again later.',
      true,
    );
  }
  return key;
}

function normalizeIdentityNumber(value: string): string {
  return value.replace(/[^a-z0-9]/gi, '').toUpperCase();
}

export function encryptIdentityNumber(value: string, context: string): EncryptedIdentityNumber {
  const key = encryptionKey();
  const normalized = normalizeIdentityNumber(value);
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', key, iv);
  cipher.setAAD(Buffer.from(context, 'utf8'));
  const ciphertext = Buffer.concat([
    cipher.update(normalized, 'utf8'),
    cipher.final(),
  ]);
  const fingerprint = createHmac('sha256', key)
    .update('zola:identity-fingerprint:v1\0')
    .update(context)
    .update('\0')
    .update(normalized)
    .digest('hex');
  return {
    ciphertext: ciphertext.toString('base64'),
    iv: iv.toString('base64'),
    authTag: cipher.getAuthTag().toString('base64'),
    fingerprint,
    last4: normalized.slice(-4),
  };
}

export function decryptIdentityNumber(
  encrypted: { ciphertext: string; iv: string; auth_tag: string },
  context: string,
): string {
  try {
    const decipher = createDecipheriv(
      'aes-256-gcm',
      encryptionKey(),
      Buffer.from(encrypted.iv, 'base64'),
    );
    decipher.setAAD(Buffer.from(context, 'utf8'));
    decipher.setAuthTag(Buffer.from(encrypted.auth_tag, 'base64'));
    return Buffer.concat([
      decipher.update(Buffer.from(encrypted.ciphertext, 'base64')),
      decipher.final(),
    ]).toString('utf8');
  } catch {
    throw new AppError(
      'IDENTITY_DATA_UNAVAILABLE',
      503,
      'The submitted identity details could not be opened for review.',
      true,
    );
  }
}