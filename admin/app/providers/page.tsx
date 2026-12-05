import { redirect } from 'next/navigation';
import { revalidatePath } from 'next/cache';
import { Card, Flash, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const createProvider = async (fd: FormData) => {
  'use server';
  const result = await run(() => post('/admin/provider-configs', {
    provider_code: String(fd.get('provider_code')).trim(), country_code: String(fd.get('country_code')).toUpperCase(),
    currency: String(fd.get('currency')).toUpperCase(), payout_min_minor: Number(fd.get('payout_min_minor')),
    payout_fee_flat_minor: Number(fd.get('payout_fee_flat_minor') || 0), payout_fee_bps: Number(fd.get('payout_fee_bps') || 0),
    payout_timing_text: String(fd.get('payout_timing_text')), settle_on_webhook: String(fd.get('settle_on_webhook')) === 'true',
    evidence_ref: String(fd.get('evidence_ref')), reason: String(fd.get('reason')),
  }));
  revalidatePath('/providers');
  redirect(`/providers?notice=${encodeURIComponent(result)}`);
};
const amount = (minor: string | number, exponent: number, currency: string) => {
  try {
    const value = BigInt(minor); const digits = Math.max(0, Math.min(6, Number(exponent) || 0)); const scale = 10n ** BigInt(digits);
    return `${currency} ${(value / scale).toLocaleString('en')}${digits ? `.${(value % scale).toString().padStart(digits, '0')}` : ''}`;
  } catch { return `${currency} ${minor}`; }
};

export default async function Providers({ searchParams }: { searchParams: { notice?: string } }) {
  const configs = await get('/admin/provider-configs');
  const rows = configs.map((item: any) => ({
    ...item,
    payout_minimum: amount(item.payout_min_minor, item.minor_exponent, item.currency),
    flat_fee: amount(item.payout_fee_flat_minor, item.minor_exponent, item.currency),
    fee_rate: `${(Number(item.payout_fee_bps) / 100).toFixed(2)}%`,
  }));
  return (
    <Shell title="Payment partners">
      <Flash msg={searchParams.notice} />
      <div className="policy-note"><b>Partner setup</b><span>All listed connections are non-secret routing and payout terms. Provider credentials belong in the backend secret manager. This form creates an active route immediately, so submit only after legal/provider approval and operational readiness are documented.</span></div>
      <Card title="Configured payout routes">
        <Table rows={rows} cols={['provider_code', 'country_code', 'currency', 'status', 'payout_minimum', 'flat_fee', 'fee_rate', 'payout_timing_text', 'settle_on_webhook', 'disclosure_version', 'evidence_ref']} />
        {!configs.length && <p className="empty-state">No provider payout routes are configured.</p>}
      </Card>
      <Card title="Add an approved payout route">
        <p className="muted">Only configure licensed or otherwise approved payment partners. Keep access keys, API tokens, private keys and webhook secrets outside the admin database and this portal.</p>
        <form action={createProvider as any} className="form-grid">
          <label className="form-field">Provider code<input name="provider_code" required minLength={2} maxLength={40} placeholder="approved_provider" /></label>
          <label className="form-field">Country code<input name="country_code" required minLength={2} maxLength={2} placeholder="MW" /></label>
          <label className="form-field">Payout currency<input name="currency" required minLength={3} maxLength={3} placeholder="MWK" /></label>
          <label className="form-field">Minimum payout (minor units)<input name="payout_min_minor" type="number" min="0" step="1" required /></label>
          <label className="form-field">Flat payout fee (minor units)<input name="payout_fee_flat_minor" type="number" min="0" step="1" defaultValue="0" required /></label>
          <label className="form-field">Percentage fee (basis points)<input name="payout_fee_bps" type="number" min="0" max="10000" step="1" defaultValue="0" required /><small>100 basis points = 1%.</small></label>
          <label className="form-field">Published payout timing<input name="payout_timing_text" required minLength={3} maxLength={200} placeholder="e.g. Usually within 2 business days" /></label>
          <label className="form-field">Webhook confirmation<select name="settle_on_webhook" defaultValue="false"><option value="false">Do not settle by webhook</option><option value="true">Settle after signed webhook</option></select></label>
          <label className="form-field full">Approval / contract / provider evidence reference<input name="evidence_ref" required minLength={2} maxLength={300} /></label>
          <label className="form-field full">Reason for enabling this payout route<input name="reason" required minLength={3} /></label>
          <div className="form-field full"><button>Add approved route</button></div>
        </form>
      </Card>
    </Shell>
  );
}
