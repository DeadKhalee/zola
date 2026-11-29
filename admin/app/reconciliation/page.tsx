import { revalidatePath } from 'next/cache';
import { Card, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const match = async (fd: FormData) => { 'use server'; await run(() => post(`/admin/reconciliation/runs/${fd.get('id')}/match`, { reason: 'run matching' })); revalidatePath('/reconciliation'); };
const resolve = async (fd: FormData) => { 'use server'; await run(() => post(`/admin/reconciliation/items/${fd.get('id')}/resolve`, { resolution_ref: String(fd.get('ref')), reason: 'investigated' })); revalidatePath('/reconciliation'); };
const close = async (fd: FormData) => { 'use server'; await run(() => post(`/admin/reconciliation/runs/${fd.get('id')}/close`, { variance_note: String(fd.get('note') || '') || undefined, reason: 'close run' })); revalidatePath('/reconciliation'); };

export default async function Recon({ searchParams }: { searchParams: { run?: string } }) {
  const runs = await get('/admin/reconciliation/runs');
  const detail = searchParams.run ? await get(`/admin/reconciliation/runs/${searchParams.run}`) : null;
  return (
    <Shell title="Reconciliation">
      <p className="muted">Statements are imported through the API (<code>POST /v1/admin/reconciliation/runs</code>) from provider files. Closing requires every exception resolved and a different approver than the importer.</p>
      <Table rows={runs} cols={['id', 'provider_code', 'currency', 'period_start', 'period_end', 'state', 'matched_count', 'exception_count', 'variance_minor']} />
      {runs.slice(0, 10).map((r: any) => <form key={r.id} action={match as any} className="row"><input type="hidden" name="id" value={r.id} /><a href={`?run=${r.id}`}>open {r.id.slice(0, 8)}</a><button>Run matching</button></form>)}
      {detail && (
        <Card title={`Run ${detail.run.id.slice(0, 8)} — exceptions`}>
          <Table rows={detail.exceptions} cols={['id', 'provider_line_ref', 'direction', 'amount_minor', 'match_state', 'due_at', 'resolution_ref']} />
          {detail.exceptions.filter((e: any) => !e.resolved_at).map((e: any) => <form key={e.id} action={resolve as any} className="row"><input type="hidden" name="id" value={e.id} /><input name="ref" placeholder="Resolution reference / evidence" required /><button>Resolve {e.provider_line_ref}</button></form>)}
          <form action={close as any} className="row"><input type="hidden" name="id" value={detail.run.id} /><input name="note" placeholder="Variance explanation (if needed)" /><button>Close run</button></form>
        </Card>
      )}
    </Shell>
  );
}
