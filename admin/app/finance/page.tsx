import { redirect } from 'next/navigation';
import { revalidatePath } from 'next/cache';
import { Card, Flash, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const flash = (message: string) => redirect(`/finance?notice=${encodeURIComponent(message)}`);
const asInt = (value: FormDataEntryValue | null) => {
  const n = Number(value);
  if (!Number.isSafeInteger(n)) throw new Error('Enter an amount as a whole number of minor units.');
  return n;
};
const approveAdjustment = async (fd: FormData) => {
  'use server';
  const result = await run(() => post(`/admin/adjustments/${fd.get('id')}/approve`, { reason: String(fd.get('reason')) }));
  revalidatePath('/finance'); await flash(result);
};
const proposeAdjustment = async (fd: FormData) => {
  'use server';
  const result = await run(async () => post('/admin/adjustments', {
    currency: String(fd.get('currency')).toUpperCase(), lines: JSON.parse(String(fd.get('lines_json'))),
    reason_code: String(fd.get('reason_code')), evidence_ref: String(fd.get('evidence_ref')), reason: String(fd.get('reason')),
  }));
  revalidatePath('/finance'); await flash(result);
};
const requestRefund = async (fd: FormData) => {
  'use server';
  const result = await run(() => post('/admin/refunds', {
    campaign_id: String(fd.get('campaign_id')), amount_minor: asInt(fd.get('amount_minor')),
    currency: String(fd.get('currency')).toUpperCase(), provider_code: String(fd.get('provider_code')),
    idempotency_key: String(fd.get('idempotency_key')), reason: String(fd.get('reason')),
  }));
  revalidatePath('/finance'); await flash(result);
};
const approveRefund = async (fd: FormData) => {
  'use server';
  const result = await run(() => post(`/admin/refunds/${fd.get('id')}/approve`, { reason: String(fd.get('reason')) }));
  revalidatePath('/finance'); await flash(result);
};
const settleRefund = async (fd: FormData) => {
  'use server';
  const result = await run(() => post(`/admin/refunds/${fd.get('id')}/settle`, {
    provider_txn_ref: String(fd.get('provider_txn_ref')), reason: String(fd.get('reason')),
  }));
  revalidatePath('/finance'); await flash(result);
};
const recordFx = async (fd: FormData) => {
  'use server';
  const result = await run(() => {
    const executed = new Date(String(fd.get('executed_at')));
    if (!Number.isFinite(executed.getTime())) throw new Error('Enter the provider execution date and time.');
    return post('/admin/fx-trades', {
      provider_code: String(fd.get('provider_code')), provider_trade_ref: String(fd.get('provider_trade_ref')),
      quote_ref: String(fd.get('quote_ref') || '') || undefined,
      source_amount_minor: asInt(fd.get('source_amount_minor')), source_currency: String(fd.get('source_currency')).toUpperCase(),
      target_amount_minor: asInt(fd.get('target_amount_minor')), target_currency: String(fd.get('target_currency')).toUpperCase(),
      actual_rate: String(fd.get('actual_rate')), fee_minor: asInt(fd.get('fee_minor')),
      fee_currency: String(fd.get('fee_currency') || '') || undefined,
      executed_at: executed.toISOString(), direction: String(fd.get('direction')),
      evidence_ref: String(fd.get('evidence_ref')), reason: String(fd.get('reason')),
    });
  });
  revalidatePath('/finance'); await flash(result);
};

function formatMinor(value: string | number, exponent = 0, currency = '') {
  try {
    const amount = BigInt(value);
    const negative = amount < 0n;
    const absolute = negative ? -amount : amount;
    const digits = Math.max(0, Math.min(6, Number(exponent) || 0));
    const scale = 10n ** BigInt(digits);
    const whole = (absolute / scale).toLocaleString('en');
    const fraction = digits ? `.${(absolute % scale).toString().padStart(digits, '0')}` : '';
    return `${currency} ${negative ? '-' : ''}${whole}${fraction}`.trim();
  } catch { return `${currency} ${value}`.trim(); }
}

export default async function Finance({ searchParams }: { searchParams: { notice?: string; refund_status?: string } }) {
  const state = searchParams.refund_status ?? 'all';
  const [tb, adj, verify, refunds, fx, accounts] = await Promise.all([
    get('/admin/ledger/trial-balance'), get('/admin/adjustments'), get('/admin/ledger/verify'),
    get('/admin/refunds' + (state === 'all' ? '' : `?status=${encodeURIComponent(state)}`)),
    get('/admin/fx-trades'), get('/admin/ledger/accounts'),
  ]);
  const balanceRows = tb.map((row: any) => ({ ...row, balance: formatMinor(row.balance_minor, row.minor_exponent, row.currency) }));
  const accountRows = accounts.map((row: any) => ({ ...row, balance: formatMinor(row.balance_minor, row.minor_exponent, row.currency) }));
  const fxRows = fx.map((row: any) => ({
    ...row,
    source_amount: formatMinor(row.source_amount_minor, row.source_minor_exponent, row.source_currency),
    target_amount: formatMinor(row.target_amount_minor, row.target_minor_exponent, row.target_currency),
    fee: row.fee_currency ? formatMinor(row.fee_minor, row.fee_minor_exponent, row.fee_currency) : row.fee_minor,
  }));
  const refundRows = refunds.map((row: any) => ({
    ...row, amount: formatMinor(row.amount_minor, row.minor_exponent, row.currency),
  }));
  return (
    <Shell title="Finance & ledger">
      <Flash msg={searchParams.notice} />
      <div className="policy-note"><b>Financial control</b><span>All entries use currency minor units. Never combine currencies or invent an FX rate. Provider settlements, campaign reserves, dual approval and immutable journal rules are enforced by the API.</span></div>
      <div className="grid">
        <Card title="Ledger status"><b className={verify.ok ? 'ok' : 'err'}>{verify.ok ? 'Verified' : 'Discrepancy detected'}</b><p className="muted">{verify.ok ? 'Cached balances reconcile with the journal.' : `${verify.discrepancies.length} balance discrepancy(ies) need investigation.`}</p></Card>
        <Card title="Unapproved adjustments"><b>{adj.filter((row: any) => row.state === 'proposed').length}</b><p className="muted">Require a different finance approver.</p></Card>
        <Card title="Refund requests"><b>{refunds.filter((row: any) => row.status !== 'settled').length}</b><p className="muted">Filtered view: {state.replaceAll('_', ' ')}.</p></Card>
      </div>
      {!verify.ok && <Card title="Ledger discrepancies"><Table rows={verify.discrepancies} /></Card>}
      <Card title="Trial balance by currency"><Table rows={balanceRows} cols={['code', 'account_type', 'currency', 'accounts', 'balance']} /></Card>
      <Card title="Campaign refund requests">
        <form className="filter-form row"><label htmlFor="refund_status">Status</label><select id="refund_status" name="refund_status" defaultValue={state}>{['all', 'intent', 'settled', 'failed', 'reversed'].map((s) => <option key={s}>{s}</option>)}</select><button>Apply</button></form>
        <Table rows={refundRows} cols={['id', 'advertiser', 'campaign_id', 'provider_code', 'amount', 'status', 'requested_by', 'approved_by', 'provider_txn_ref', 'created_at']} />
        {refunds.filter((row: any) => row.status !== 'settled').map((row: any) => <div className="management-row" key={row.id}>
          {!row.approved_by && <form action={approveRefund as any} className="row"><input type="hidden" name="id" value={row.id} /><input name="reason" placeholder="Independent approval reason" required minLength={3} /><button>Approve request</button></form>}
          {row.approved_by && <form action={settleRefund as any} className="row"><input type="hidden" name="id" value={row.id} /><input name="provider_txn_ref" placeholder="Confirmed provider refund reference" required minLength={3} /><input name="reason" placeholder="Settlement evidence / reason" required minLength={3} /><button>Record provider settlement</button></form>}
        </div>)}
      </Card>
      <Card title="Request a campaign refund">
        <p className="muted">Requests are limited to unused campaign funds. A separate approver is required, outstanding task reservations block settlement, and settlement must follow a real provider refund.</p>
        <form action={requestRefund as any} className="form-grid">
          <label className="form-field">Campaign ID<input name="campaign_id" required placeholder="Campaign UUID" /></label>
          <label className="form-field">Currency<input name="currency" required minLength={3} maxLength={3} placeholder="MWK" /></label>
          <label className="form-field">Amount in minor units<input name="amount_minor" type="number" min="1" step="1" required /></label>
          <label className="form-field">Provider code<input name="provider_code" required defaultValue="mock" /></label>
          <label className="form-field">Idempotency key<input name="idempotency_key" required minLength={8} /></label>
          <label className="form-field full">Reason<input name="reason" required minLength={3} /></label>
          <div className="form-field full"><button>Submit refund request</button></div>
        </form>
      </Card>
      <Card title="Manual ledger adjustments">
        <Table rows={adj} cols={['id', 'currency', 'reason_code', 'state', 'proposed_by', 'approved_by', 'journal_id', 'created_at']} />
        {adj.filter((row: any) => row.state === 'proposed').map((row: any) => <form key={row.id} action={approveAdjustment as any} className="row management-row"><input type="hidden" name="id" value={row.id} /><input name="reason" placeholder="Independent approval reason" required minLength={3} /><button>Approve {row.reason_code}</button></form>)}
        <p className="muted">A proposal must balance exactly within one currency. The API rejects unbalanced lines, missing accounts, and self approval. Ledger entries are never edited.</p>
        <h3>Ledger accounts</h3><Table rows={accountRows} cols={['id', 'code', 'account_type', 'currency', 'balance']} />
        <form action={proposeAdjustment as any} className="form-grid">
          <label className="form-field">Currency<input name="currency" required minLength={3} maxLength={3} placeholder="MWK" /></label>
          <label className="form-field">Reason code<input name="reason_code" required maxLength={60} placeholder="correction" /></label>
          <label className="form-field">Evidence reference<input name="evidence_ref" required minLength={2} maxLength={300} /></label>
          <label className="form-field full">Balanced ledger lines (JSON)<textarea name="lines_json" required rows={5} defaultValue={'[{"account_id":"LEDGER_ACCOUNT_UUID","debit":100,"credit":0},{"account_id":"LEDGER_ACCOUNT_UUID","debit":0,"credit":100}]'} /></label>
          <label className="form-field full">Reason<input name="reason" required minLength={3} /></label>
          <div className="form-field full"><button>Propose adjustment</button></div>
        </form>
      </Card>
      <Card title="Provider executed FX trades">
        <p className="muted">Record the provider’s actual completed trade and evidence. This does not quote, calculate, or create a Zola conversion rate.</p>
        <Table rows={fxRows} cols={['id', 'provider_code', 'provider_trade_ref', 'source_amount', 'target_amount', 'actual_rate_numeric', 'fee', 'executed_at', 'direction', 'status', 'evidence_ref']} />
        <form action={recordFx as any} className="form-grid">
          <label className="form-field">Provider code<input name="provider_code" required /></label>
          <label className="form-field">Provider trade reference<input name="provider_trade_ref" required /></label>
          <label className="form-field">Quote reference<input name="quote_ref" /></label>
          <label className="form-field">Direction<input name="direction" required placeholder="e.g. MWK to USD settlement" /></label>
          <label className="form-field">Source amount (minor units)<input name="source_amount_minor" type="number" min="1" step="1" required /></label>
          <label className="form-field">Source currency<input name="source_currency" required minLength={3} maxLength={3} /></label>
          <label className="form-field">Target amount (minor units)<input name="target_amount_minor" type="number" min="1" step="1" required /></label>
          <label className="form-field">Target currency<input name="target_currency" required minLength={3} maxLength={3} /></label>
          <label className="form-field">Actual provider rate<input name="actual_rate" required inputMode="decimal" /></label>
          <label className="form-field">Provider fee (minor units)<input name="fee_minor" type="number" min="0" step="1" defaultValue="0" required /></label>
          <label className="form-field">Fee currency<input name="fee_currency" minLength={3} maxLength={3} /></label>
          <label className="form-field">Executed at<input name="executed_at" type="datetime-local" required /></label>
          <label className="form-field">Evidence reference<input name="evidence_ref" required minLength={2} maxLength={300} /></label>
          <label className="form-field full">Reason<input name="reason" required minLength={3} /></label>
          <div className="form-field full"><button>Record completed provider trade</button></div>
        </form>
      </Card>
    </Shell>
  );
}
