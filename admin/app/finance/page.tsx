import { revalidatePath } from 'next/cache';
import { Card, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const approve = async (fd: FormData) => { 'use server'; await run(() => post(`/admin/adjustments/${fd.get('id')}/approve`, { reason: String(fd.get('reason')) })); revalidatePath('/finance'); };

export default async function Finance() {
  const [tb, adj, v] = await Promise.all([get('/admin/ledger/trial-balance'), get('/admin/adjustments'), get('/admin/ledger/verify')]);
  return (
    <Shell title="Finance & ledger">
      <Card title="Ledger verification"><b className={v.ok ? 'ok' : 'err'}>{v.ok ? 'Cached balances match the journal; every journal balances.' : 'DISCREPANCIES FOUND'}</b>{!v.ok && <Table rows={v.discrepancies} />}</Card>
      <Card title="Trial balance (by account code and currency — currencies are never summed together)"><Table rows={tb} /></Card>
      <Card title="Manual adjustments (maker-checker)">
        <Table rows={adj} />
        {adj.filter((a: any) => a.state === 'proposed').map((a: any) => <form key={a.id} action={approve as any} className="row"><input type="hidden" name="id" value={a.id} /><input name="reason" placeholder="Approval reason" required minLength={3} /><button>Approve {a.reason_code}</button></form>)}
        <p className="muted">Proposals are created via <code>POST /v1/admin/adjustments</code> with balanced lines, reason code and evidence. Ledger entries are never edited; corrections are linked reversals/adjustments.</p>
      </Card>
    </Shell>
  );
}
