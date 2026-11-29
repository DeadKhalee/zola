import { randomUUID } from 'crypto';
import { config } from '../config';
import { hmacHex, safeEqualHex } from '../lib/crypto';
import type { NormalizedEvent, PaymentProvider, PayoutSubmitResult, VerifiedWebhook } from './types';

/**
 * Sandbox provider. Deterministic and in-memory. NEVER use for live money.
 * Wire format (also what real adapters should map onto NormalizedEvent):
 *   header  x-zola-signature: t=<unix seconds>,v1=<hex hmac_sha256(secret, `${t}.${rawBody}`)>
 *   body    { id, type, created, data }
 * Test hooks: destination tokens beginning "tok-timeout" => unknown outcome; "tok-reject" => rejected.
 */
export class MockProvider implements PaymentProvider {
  readonly code = 'mock';
  private payouts = new Map<string, { txn: string; status: 'processing' | 'paid' | 'failed'; failureCode?: string }>();
  public sendCount = new Map<string, number>();

  static sign(secret: string, body: string, t = Math.floor(Date.now() / 1000)) {
    return `t=${t},v1=${hmacHex(secret, `${t}.${body}`)}`;
  }

  verifyWebhook(raw: Buffer, headers: Record<string, string | string[] | undefined>, now = new Date()): VerifiedWebhook {
    const sig = String(headers['x-zola-signature'] ?? '');
    const m = /^t=(\d+),v1=([0-9a-f]+)$/.exec(sig);
    if (!m) return { valid: false, reason: 'MALFORMED_SIGNATURE', events: [] };
    const t = Number(m[1]);
    if (Math.abs(now.getTime() / 1000 - t) > 300) return { valid: false, reason: 'STALE_TIMESTAMP', events: [] };   // replay protection
    const expected = hmacHex(config().PROVIDER_WEBHOOK_SECRET_MOCK, `${t}.${raw.toString('utf8')}`);
    if (!safeEqualHex(expected, m[2])) return { valid: false, reason: 'BAD_SIGNATURE', events: [] };
    let body: any;
    try { body = JSON.parse(raw.toString('utf8')); } catch { return { valid: false, reason: 'BAD_JSON', events: [] }; }
    const list = Array.isArray(body) ? body : [body];
    const events: NormalizedEvent[] = list
      .filter((e) => e && typeof e.id === 'string' && typeof e.type === 'string' && e.data)
      .map((e) => ({ id: e.id, type: e.type, at: e.created, data: e.data }) as NormalizedEvent);
    return { valid: true, events };
  }

  async submitPayout(r: { idempotencyKey: string; payoutId: string; netAmountMinor: number; currency: string; destinationToken: string }): Promise<PayoutSubmitResult> {
    this.sendCount.set(r.idempotencyKey, (this.sendCount.get(r.idempotencyKey) ?? 0) + 1);
    const existing = this.payouts.get(r.idempotencyKey);
    if (existing) return { status: 'accepted', providerTxnRef: existing.txn };      // provider dedupes on the key
    if (r.destinationToken.startsWith('tok-timeout')) {
      this.payouts.set(r.idempotencyKey, { txn: 'mock_' + r.payoutId, status: 'processing' });   // it DID arrive, but we time out
      return { status: 'unknown', errorClass: 'TIMEOUT' };
    }
    if (r.destinationToken.startsWith('tok-reject')) return { status: 'rejected', errorClass: 'DESTINATION_REJECTED' };
    const txn = 'mock_' + r.payoutId;
    this.payouts.set(r.idempotencyKey, { txn, status: 'processing' });
    return { status: 'accepted', providerTxnRef: txn };
  }

  async queryPayout(key: string) {
    const p = this.payouts.get(key);
    return p ? { status: p.status, providerTxnRef: p.txn, failureCode: p.failureCode } : { status: 'not_found' as const };
  }

  // test helper to move a sandbox payout along
  setPayoutStatus(key: string, status: 'processing' | 'paid' | 'failed', failureCode?: string) {
    const p = this.payouts.get(key);
    if (p) { p.status = status; p.failureCode = failureCode; }
  }

  async createFundingSession(r: { intentRef: string }) { return { checkoutUrl: `https://sandbox.mock-pay.invalid/fund/${r.intentRef}` }; }
  async createMembershipCheckout(r: { paymentId: string }) { return { checkoutUrl: `https://sandbox.mock-pay.invalid/member/${r.paymentId}` }; }
  async createKycSession() { const caseRef = 'kyc_' + randomUUID(); return { caseRef, sessionUrl: `https://sandbox.mock-kyc.invalid/s/${caseRef}` }; }
  async registerDestination(r: { accountRef: string; legalName: string }) {
    return { token: 'tok-' + Buffer.from(r.accountRef).toString('hex').slice(0, 24), maskedLabel: '****' + r.accountRef.slice(-4), holderNameMatch: 'match' as const, verified: true };
  }
}
