import type { NextFunction, Request, Response } from 'express';
import { ZodError } from 'zod';

export class AppError extends Error {
  constructor(
    public code: string,
    public status = 400,
    message?: string,
    public retryable = false,
  ) {
    super(message ?? code);
  }
}

// Stable, safe, user-facing messages for business error codes raised by SQL functions or the API.
const CATALOG: Record<string, [number, string, boolean?]> = {
  // gates
  PROFILE_INCOMPLETE: [403, 'Please complete your profile first.'],
  EMAIL_UNVERIFIED: [403, 'Please verify your email address first.'],
  ACCOUNT_RESTRICTED: [403, 'Your account is currently restricted. Please contact support.'],
  AGE_NOT_ELIGIBLE: [403, 'You do not meet the age requirement for this action.'],
  KYC_REQUIRED: [403, 'Identity verification is required before you can do this.'],
  IDENTITY_PROVIDER_UNAVAILABLE: [503, 'Identity verification is not ready for this market. Please try again once an approved provider is connected.'],
  RESTRICTED_BY_HOLD: [403, 'We need to complete a routine check before this action can proceed.'],
  MARKET_REGISTRATION_DISABLED: [403, 'Registration is not currently available for this country.'],
  MARKET_TASKS_DISABLED: [403, 'Tasks are not currently available for this country.'],
  MARKET_PAYOUT_DISABLED: [403, 'Payouts are not currently available for this country.'],
  MARKET_MEMBERSHIP_DISABLED: [403, 'Memberships are not currently available for this country.'],
  MARKET_REWARD_POSTING_DISABLED: [403, 'Rewards cannot be posted for this country right now.'],
  MARKET_FUNDING_DISABLED: [403, 'Campaign funding is not currently available for this market.'],
  FX_NOT_ENABLED: [403, 'Cross-currency funding is not enabled for this market.'],
  COUNTRY_MISMATCH: [403, 'This item is not available in your country.'],
  // tasks
  CAMPAIGN_NOT_AVAILABLE: [409, 'This campaign is not available.'],
  ADVERTISER_NOT_APPROVED: [409, 'This advertiser is not approved.'],
  BUDGET_EXHAUSTED: [409, 'This campaign has no remaining budget.'],
  CAMPAIGN_CAP_REACHED: [409, 'This campaign has reached its limit.'],
  TASK_ALREADY_ASSIGNED: [409, 'You already have or have completed this task.'],
  DAILY_TASK_LIMIT_REACHED: [429, 'You have reached today’s task limit. Your allowance resets at midnight UTC.'],
  RATE_LIMITED: [429, 'Too many tasks requested. Please try again later.', true],
  ASSIGNMENT_EXPIRED: [409, 'This task has expired.'],
  ASSIGNMENT_NOT_OPEN: [409, 'This task is no longer open for submission.'],
  SUBMISSION_EXISTS: [409, 'A different submission already exists for this task.'],
  RESERVATION_NOT_OPEN: [409, 'The task funding reservation is no longer open.'],
  DECISION_CONFLICT: [409, 'This submission already has a different decision.'],
  // payouts
  BELOW_PAYOUT_MINIMUM: [422, 'The amount is below the minimum payout.'],
  INSUFFICIENT_BALANCE: [422, 'Your available balance is too low for this amount.'],
  FEE_EXCEEDS_AMOUNT: [422, 'The fee would exceed the payout amount.'],
  DESTINATION_INVALID: [422, 'This payout destination is not valid.'],
  DESTINATION_NOT_VERIFIED: [422, 'This payout destination is not verified.'],
  QUOTE_CONSUMED: [409, 'This quote has already been used.'],
  QUOTE_EXPIRED: [409, 'This quote has expired. Please request a new one.'],
  INVALID_PAYOUT_TRANSITION: [409, 'This payout can no longer be changed.'],
  PAYOUT_NOT_PAID: [409, 'The payout has not been confirmed as paid.'],
  // finance / admin
  DUAL_CONTROL_REQUIRED: [409, 'A different authorised person must approve this.'],
  REQUEST_NOT_PENDING: [409, 'This request is no longer pending.'],
  APPROVAL_REQUIRED: [409, 'Approval is required first.'],
  CONFIRMATIONS_REQUIRED: [409, 'Compliance and finance confirmations are required first.'],
  REASON_REQUIRED: [422, 'A reason is required.'],
  EVIDENCE_REQUIRED: [422, 'Evidence is required.'],
  RESERVATIONS_OPEN: [409, 'Open task reservations must be resolved first.'],
  INSUFFICIENT_CAMPAIGN_FUNDS: [409, 'The campaign does not have enough unused funds.'],
  EXCEPTIONS_OPEN: [409, 'Reconciliation exceptions must be resolved first.'],
  VARIANCE_UNEXPLAINED: [409, 'A variance explanation is required to close this run.'],
  RUN_NOT_MATCHED: [409, 'Run the matching step before closing.'],
  RUN_CLOSED: [409, 'This reconciliation run is closed.'],
  LEDGER_UNBALANCED: [422, 'The entries do not balance.'],
  LEDGER_NEGATIVE_BALANCE: [409, 'This would overdraw the account.'],
  AMOUNT_MISMATCH: [409, 'The amount does not match.'],
  PRODUCT_NOT_AVAILABLE: [404, 'This product is not available.'],
  MEMBERSHIP_ALREADY_ACTIVE: [409, 'You already have an active membership. Select a higher rank to request an upgrade.'],
  MEMBERSHIP_CHECKOUT_PENDING: [409, 'A membership payment is already pending. Complete it or contact support before starting another.'],
  MEMBERSHIP_UPGRADE_NOT_AVAILABLE: [409, 'This rank is no longer available to upgrade. Refresh your membership page and try again.'],
  MEMBERSHIP_UPGRADE_NOT_ELIGIBLE: [409, 'Choose a higher rank with a larger daily task allowance.'],
  MEMBERSHIP_UPGRADE_PENDING: [409, 'You already have a membership upgrade payment pending. Complete it or contact support before starting another.'],
  MEMBERSHIP_PAYMENT_NOT_SETTLED: [409, 'The payment must be confirmed before an admin can approve this rank.'],
  MEMBERSHIP_APPROVAL_NOT_PENDING: [409, 'This paid rank selection is no longer awaiting approval. Refresh the membership page.'],
  MEMBERSHIP_APPROVAL_NOT_ALLOWED: [403, 'A user cannot approve their own membership.'],
  MEMBERSHIP_APPROVAL_PENDING: [409, 'Your payment is confirmed and the selected rank is waiting for admin approval.'],
  NOT_FOUND: [404, 'Not found.'],
  IMMUTABLE_RECORD: [409, 'This record cannot be changed.'],
};

export function fromDbError(err: any): AppError | undefined {
  if (!err || typeof err.code !== 'string') return undefined;
  if (err.code === 'P0001') {
    const code = String(err.message).split(/[:\s]/)[0];
    const hit = CATALOG[code];
    if (hit) return new AppError(code, hit[0], hit[1], hit[2] ?? false);
    return new AppError('REQUEST_REJECTED', 409, 'The request could not be completed.');
  }
  if (err.code === '23505') return new AppError('DUPLICATE', 409, 'This record already exists.');
  if (err.code === '23503') return new AppError('REFERENCE_INVALID', 422, 'A referenced record does not exist.');
  if (err.code === '23514' || err.code === '23502') return new AppError('VALIDATION_FAILED', 422, 'The request failed validation.');
  if (err.code === '57014') return new AppError('SERVICE_BUSY', 503, 'The service took too long to respond. Please retry.', true);
  if (/^(ECONNREFUSED|ETIMEDOUT|EHOSTUNREACH|57P01|08000|08003|08006)$/.test(err.code)) {
    return new AppError('SERVICE_UNAVAILABLE', 503, 'A required service is temporarily unavailable. Please retry shortly.', true);
  }
  if (err.code === '40001' || err.code === '40P01') return new AppError('TRY_AGAIN', 503, 'Please retry.', true);
  return undefined;
}

export function errorHandler(err: any, req: Request, res: Response, _next: NextFunction) {
  let e: AppError | undefined;
  if (err instanceof AppError) e = err;
  else if (err instanceof ZodError) {
    e = new AppError('VALIDATION_FAILED', 422, err.issues.map((i) => `${i.path.join('.') || 'body'}: ${i.message}`).join('; '));
  } else if (err?.type === 'entity.too.large') e = new AppError('PAYLOAD_TOO_LARGE', 413, 'Request body is too large.');
  else if (err?.type === 'entity.parse.failed') e = new AppError('INVALID_JSON', 400, 'Invalid JSON body.');
  else e = fromDbError(err);
  if (!e) {
    // Never leak internals (database errors, stack traces)
    console.error(JSON.stringify({ level: 'error', request_id: req.id, msg: String(err?.message ?? err), code: err?.code }));
    e = new AppError('INTERNAL', 500, 'Something went wrong.', true);
  }
  res.status(e.status).json({ error: { code: e.code, message: e.message, retryable: e.retryable, request_id: req.id } });
}
