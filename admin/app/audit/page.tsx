import { Card, Shell, Table } from '@/components/ui';
import { get } from '@/lib/api';

export default async function Audit({ searchParams }: { searchParams: { cursor?: string } }) {
  const [a, v] = await Promise.all([get(`/admin/audit?limit=50${searchParams.cursor ? `&cursor=${searchParams.cursor}` : ''}`), get('/admin/audit/verify')]);
  return (
    <Shell title="Audit log">
      <Card title="Hash-chain integrity"><b className={v.intact ? 'ok' : 'err'}>{v.intact ? 'Intact' : 'TAMPERING DETECTED'}</b>{!v.intact && <Table rows={v.problems} />}</Card>
      <Table rows={a.events} cols={['seq', 'created_at', 'actor_role', 'actor_user_id', 'action', 'resource_type', 'resource_id', 'reason_code', 'request_id']} />
      {a.next_cursor && <a href={`?cursor=${a.next_cursor}`}>Older →</a>}
    </Shell>
  );
}
