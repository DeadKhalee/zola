import { redirect } from 'next/navigation';
import { revalidatePath } from 'next/cache';
import { Card, Flash, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const finish = async (message: string) => { revalidatePath('/roles'); redirect(`/roles?notice=${encodeURIComponent(message)}`); };
const grant = async (fd: FormData) => { 'use server'; await finish(await run(() => post('/admin/roles/grant', { user_id: String(fd.get('user')), role_code: fd.get('role'), reason: String(fd.get('reason')) }))); };
const revoke = async (fd: FormData) => { 'use server'; await finish(await run(() => post(`/admin/roles/${fd.get('id')}/revoke`, { reason: String(fd.get('reason')) }))); };

export default async function Roles({ searchParams }: { searchParams: { notice?: string } }) {
  const rows = await get('/admin/roles');
  return (
    <Shell title="Staff access · least privilege">
      <Flash msg={searchParams.notice} />
      <div className="policy-note"><b>Access governance</b><span>Grant only the role needed for the person’s duties. Super-admin access is tightly limited, cannot be self-granted, and every change is audited.</span></div>
      <Card title="Current and past staff grants"><Table rows={rows} cols={['id', 'auth_user_id', 'role_code', 'granted_by', 'granted_at', 'expires_at', 'revoked_at']} /></Card>
      <Card title="Grant access"><form action={grant as any} className="form-grid">
        <label className="form-field">Staff auth user ID<input name="user" required /></label>
        <label className="form-field">Role<select name="role">{['support_agent', 'kyc_analyst', 'campaign_reviewer', 'finance_operator', 'compliance_officer', 'market_approver', 'auditor', 'super_admin'].map((role) => <option key={role}>{role}</option>)}</select></label>
        <label className="form-field full">Business reason<input name="reason" required minLength={3} /></label><div className="form-field full"><button>Grant role</button></div>
      </form></Card>
      <Card title="Revoke a staff grant"><form action={revoke as any} className="row"><input name="id" placeholder="Role grant ID" required /><input name="reason" placeholder="Revocation reason" required minLength={3} /><button>Revoke access</button></form></Card>
    </Shell>
  );
}
