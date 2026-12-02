// Provider adapter boundary (blueprint 7.1). Each contracted payment / KYC / FX provider is isolated behind this
// interface: authentication, error mapping, status mapping, webhook signature, statement import.
// Provider identifiers never replace internal IDs.

export type NormalizedEvent =
  | { id: string; type: 'funding.settled'; at?: string; data: { intent_ref: string; txn_ref: string; amount_minor: number; currency: string; fee_minor?: number } }
  | { id: string; type: 'refund.settled'; at?: string; data: { event_id: string; txn_ref: string } }
  | { id: string; type: 'payout.status'; at?: string; data: { payout_id: string; status: 'processing' | 'paid' | 'failed' | 'returned'; provider_txn_ref?: string; settled?: boolean; failure_code?: string } }
  | { id: string; type: 'kyc.status'; at?: string; data: { case_ref: string; status: 'approved' | 'rejected' | 'more_information' | 'expired' | 'restricted'; risk_tier?: 'low' | 'standard' | 'high'; document_type?: string; name_match?: string; liveness_result?: string; expires_at?: string; reason_safe?: string } }
  | { id: string; type: 'task.completed'; at?: string; data: { assignment_id: string; passed: boolean; ref?: string } }
  | { id: string; type: 'membership.payment.settled'; at?: string; data: { payment_id: string; txn_ref: string; amount_minor: number; currency: string; tax_minor?: number; fee_minor?: number } };

export interface VerifiedWebhook { valid: boolean; reason?: string; events: NormalizedEvent[] }

export type PayoutSubmitResult =
  | { status: 'accepted'; providerTxnRef: string }
  | { status: 'rejected'; errorClass: string }
  | { status: 'unknown'; errorClass: string };            // timeouts etc: UNKNOWN, never "failed"

export interface PaymentProvider {
  readonly code: string;
  verifyWebhook(raw: Buffer, headers: Record<string, string | string[] | undefined>, now?: Date): VerifiedWebhook;
  submitPayout(req: { idempotencyKey: string; payoutId: string; netAmountMinor: number; currency: string; destinationToken: string }): Promise<PayoutSubmitResult>;
  queryPayout(idempotencyKey: string): Promise<{ status: 'not_found' | 'processing' | 'paid' | 'failed'; providerTxnRef?: string; failureCode?: string }>;
  createFundingSession(req: { intentRef: string; amountMinor: number; currency: string; advertiserId: string }): Promise<{ checkoutUrl: string }>;
  createMembershipCheckout(req: { paymentId: string; amountMinor: number; currency: string; userId: string }): Promise<{ checkoutUrl: string }>;
  createKycSession(req: { userId: string; countryCode: string }): Promise<{ caseRef: string; sessionUrl: string }>;
  resumeKycSession?(req: { userId: string; countryCode: string; caseRef: string }): Promise<{ sessionUrl: string }>;
  registerDestination(req: { userId: string; countryCode: string; type: 'mobile_money' | 'bank_account' | 'wallet'; accountRef: string; legalName: string }):
    Promise<{ token: string; maskedLabel: string; holderNameMatch: 'match' | 'partial' | 'mismatch'; verified: boolean }>;
}
