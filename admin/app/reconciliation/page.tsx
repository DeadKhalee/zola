import { redirect } from 'next/navigation';
import { revalidatePath } from 'next/cache';
import { Card, Flash, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const safeInt = (value: FormDataEntryValue | null) => {
  const number = Number(value);
  if (!Number.isSafeInteger(number)) throw new Error('Amounts must be whole minor-unit values.');
  return number;
};
const notice = (message: string, runId?: string) => redirect(`/reconciliation${runId ? `?run=${runId}&` : '?'}notice=${encodeURIComponent(message)}`);

const importStatement = async (fd: FormData) => {
  'use server';
  const result = await run(async () => {
    const start = new Date(String(fd.get('period_start')));
    const end = new Date(String(fd.get('period_end')));
    if (!Number.isFinite(start.getTime()) || !Number.isFinite(end.getTime()) || end <= start) throw new Error('Choose a valid statement period.');
    return post('/admin/reconciliation/runs', {
      provider_code: String(fd.get('provider_code')), account_ref: String(fd.get('account_ref')),
      currency: String(fd.get('currency')).toUpperCase(), period_start: start.toISOString(), period_end: end.toISOString(),
      opening_minor: safeInt(fd.get('opening_minor')), closing_minor: safeInt(fd.get('closing_minor')),
      items: JSON.parse(String(fd.get('items_json'))), reason: String(fd.get('reason')),
    });
  });
  revalidatePath('/reconciliation'); await notice(result);
};
const matchRun = async (fd: FormData) => {
  'use server';
  const id = String(fd.get('id'));
  const result = await run(() => post(`/admin/reconciliation/runs/${id}/match`, { reason: String(fd.get('reason')) }));
  revalidatePath('/reconciliation'); await notice(result, id);
};
const resolveItem = async (fd: FormData) => {
  'use server';
  const runId = String(fd.get('run_id'));
  const result = await run(() => post(`/admin/reconciliation/items/${fd.get('id')}/resolve`, {
    resolution_ref: String(fd.get('resolution_ref')), reason: String(fd.get('reason')),
  }));
  revalidatePath('/reconciliation'); await notice(result, runId);
};
const closeRun = async (fd: FormData) => {
  'use server';
  const id = String(fd.get('id'));
  const result = await run(() => post(`/admin/reconciliation/runs/${id}/close`, {
    variance_note: String(fd.get('variance_note') || '') || undefined, reason: String(fd.get('reason')),
  }));
  revalidatePath('/reconciliation'); await notice(result, id);
};

export default async function Reconciliation({ searchParams }: { searchParams: { run?: string; notice?: string } }) {
  const runs = await get('/admin/reconciliation/runs');
  const detail = searchParams.run ? await get(`/admin/reconciliation/runs/${searchParams.run}`) : null;
  const openExceptions = detail?.exceptions?.filter((item: any) => !item.resolved_at) ?? [];
  return (
    <Shell title="Reconciliation">
      <Flash msg={searchParams.notice} />
      <div className="policy-note"><b>Control sequence</b><span>Import an authentic provider statement, match it, investigate every exception with evidence, then close it. Closing requires a separate approver from the importer.</span></div>
      <Card title="Statement runs">
        <Table rows={runs} cols={['id', 'provider_code', 'account_ref', 'currency', 'period_start', 'period_end', 'state', 'matched_count', 'exception_count', 'variance_minor']} />
        {runs.map((item: any) => <form key={item.id} action={matchRun as any} className="row management-row">
          <input type="hidden" name="id" value={item.id} /><a href={`?run=${item.id}`}>Open {item.id.slice(0, 8)}</a>
          {item.state !== 'closed' && <><input name="reason" placeholder="Reason for matching this statement" required minLength={3} /><button>Run matching</button></>}
        </form>)}
      </Card>
      {detail && <Card title={`Statement ${detail.run.id.slice(0, 8)} · exceptions`}>
        <div className="health-list">
          <div><span>Provider and account</span><b>{detail.run.provider_code} · {detail.run.account_ref}</b></div>
          <div><span>Currency and period</span><b>{detail.run.currency} · {new Date(detail.run.period_start).toLocaleDateString()} – {new Date(detail.run.period_end).toLocaleDateString()}</b></div>
          <div><span>Run state</span><b>{detail.run.state}</b></div>
          <div><span>Unresolved exceptions</span><b>{openExceptions.length}</b></div>
        </div>
        <Table rows={detail.exceptions} cols={['id', 'provider_line_ref', 'direction', 'amount_minor', 'match_state', 'exception_code', 'due_at', 'resolution_ref']} />
        {openExceptions.map((item: any) => <form key={item.id} action={resolveItem as any} className="form-grid management-row">
          <input type="hidden" name="id" value={item.id} /><input type="hidden" name="run_id" value={detail.run.id} />
          <label className="form-field">Investigation or evidence reference<input name="resolution_ref" required minLength={3} maxLength={300} /></label>
          <label className="form-field">Resolution reason<input name="reason" required minLength={3} /></label>
          <div className="form-field full"><button>Resolve {item.provider_line_ref}</button></div>
        </form>)}
        {detail.run.state !== 'closed' && <form action={closeRun as any} className="form-grid management-row">
          <input type="hidden" name="id" value={detail.run.id} />
          <label className="form-field">Variance note, if applicable<input name="variance_note" maxLength={500} placeholder="Explain any remaining statement variance" /></label>
          <label className="form-field">Reason for closing<input name="reason" required minLength={3} /></label>
          <div className="form-field full"><button disabled={openExceptions.length > 0}>Close reconciled statement</button>{openExceptions.length > 0 && <p className="muted">Resolve all {openExceptions.length} open exception(s) before closing.</p>}</div>
        </form>}
      </Card>}
      <Card title="Import a provider statement">
        <p className="muted">Use the provider’s verified statement export. Duplicate statements are rejected. Amounts are entered in currency minor units; each line must use the run currency.</p>
        <form action={importStatement as any} className="form-grid">
          <label className="form-field">Provider code<input name="provider_code" required /></label>
          <label className="form-field">Provider account reference<input name="account_ref" required /></label>
          <label className="form-field">Currency<input name="currency" required minLength={3} maxLength={3} /></label>
          <label className="form-field">Opening balance (minor units)<input name="opening_minor" type="number" step="1" required /></label>
          <label className="form-field">Closing balance (minor units)<input name="closing_minor" type="number" step="1" required /></label>
          <label className="form-field">Period start<input name="period_start" type="datetime-local" required /></label>
          <label className="form-field">Period end<input name="period_end" type="datetime-local" required /></label>
          <label className="form-field full">Statement lines (JSON)<textarea name="items_json" rows={7} required defaultValue={'[{"provider_line_ref":"statement-line-001","direction":"in","amount_minor":10000,"fee_minor":0,"currency":"MWK","settlement_at":"2026-12-03T10:00:00.000Z"}]'} /></label>
          <label className="form-field full">Import reason and source reference<input name="reason" required minLength={3} placeholder="Provider statement filename / ticket" /></label>
          <div className="form-field full"><button>Import statement securely</button></div>
        </form>
      </Card>
    </Shell>
  );
}
