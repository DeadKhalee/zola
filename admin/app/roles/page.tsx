import { revalidatePath } from 'next/cache';
import { Card, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const grant = async (fd: FormData) => { 'use server'; await run(() => post('/admin/roles/grant', { user_id: String(fd.get('user')), role_code: fd.get('role'), reason: String(fd.get('reason')) })); revalidatePath('/roles'); };
const revoke = async (fd: FormData) => { 'use server'; await run(() => post(`/admin/roles/${fd.get('id')}/revoke`, { reason: String(fd.get('reason')) })); revalidatePath('/roles'); };

export default async function Roles() {
  const rows = await get('/admin/roles');
  return (
    <Shell title="Staff roles (least privilege)">
      <Table rows={rows} />
      <Card title="Grant (super admin; never to yourself)"><form action={grant as any} className="row"><input name="user" placeholder="Auth user id" required /><select name="role">{['support_agent', 'kyc_analyst', 'campaign_reviewer', 'finance_operator', 'compliance_officer', 'market_approver', 'auditor', 'super_admin'].map((r) => <option key={r}>{r}</option>)}</select><input name="reason" placeholder="Reason" required minLength={3} /><button>Grant</button></form></Card>
      <Card title="Revoke"><form action={revoke as any} className="row"><input name="id" placeholder="Grant id" required /><input name="reason" placeholder="Reason" required minLength={3} /><button>Revoke</button></form></Card>
    </Shell>
  );
}
