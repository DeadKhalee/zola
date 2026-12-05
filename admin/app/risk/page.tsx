import { redirect } from 'next/navigation';
import { revalidatePath } from 'next/cache';
import { Card, Flash, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const finish = async (message: string) => { revalidatePath('/risk'); redirect(`/risk?notice=${encodeURIComponent(message)}`); };
const open = async (fd: FormData) => { 'use server'; await finish(await run(() => post('/admin/risk/cases', { subject_type: fd.get('type'), subject_id: String(fd.get('subject')), category: String(fd.get('category')), severity: fd.get('severity'), reason: String(fd.get('reason')) }))); };
const hold = async (fd: FormData) => { 'use server'; await finish(await run(() => post('/admin/risk/holds', { case_id: String(fd.get('case')), subject_type: fd.get('type'), subject_id: String(fd.get('subject')), scope: fd.get('scope'), reason_code: String(fd.get('code')), review_in_days: Number(fd.get('days') || 7), reason: String(fd.get('reason')) }))); };
const release = async (fd: FormData) => { 'use server'; await finish(await run(() => post(`/admin/risk/holds/${fd.get('id')}/release`, { reason: String(fd.get('reason')) }))); };

export default async function Risk({ searchParams }: { searchParams: { notice?: string } }) {
  const cases = await get('/admin/risk/cases?state=open');
  const types = ['user', 'advertiser', 'campaign', 'payout'];
  return (
    <Shell title="Risk cases & holds">
      <Flash msg={searchParams.notice} />
      <div className="policy-note"><b>Scope matters</b><span>Holds must be scoped to a clear action, reason-coded, owned and assigned a review date. Avoid blanket account restrictions unless a documented control requires them.</span></div>
      <Card title="Open risk cases"><Table rows={cases} cols={['id', 'subject_type', 'subject_id', 'category', 'severity', 'state', 'due_at', 'reason']} /></Card>
      <Card title="Create a risk case"><form action={open as any} className="form-grid">
        <label className="form-field">Subject type<select name="type">{types.concat('provider').map((type) => <option key={type}>{type}</option>)}</select></label>
        <label className="form-field">Subject ID<input name="subject" required /></label>
        <label className="form-field">Category<input name="category" required /></label>
        <label className="form-field">Severity<select name="severity">{['low', 'medium', 'high', 'critical'].map((level) => <option key={level}>{level}</option>)}</select></label>
        <label className="form-field full">Reason<input name="reason" required minLength={3} /></label><div className="form-field full"><button>Open case</button></div>
      </form></Card>
      <Card title="Impose a scoped hold"><form action={hold as any} className="form-grid">
        <label className="form-field">Risk case ID<input name="case" required /></label>
        <label className="form-field">Subject type<select name="type">{types.map((type) => <option key={type}>{type}</option>)}</select></label>
        <label className="form-field">Subject ID<input name="subject" required /></label>
        <label className="form-field">Scope<select name="scope">{['tasks', 'payout', 'reward', 'membership', 'funding', 'all'].map((scope) => <option key={scope}>{scope}</option>)}</select></label>
        <label className="form-field">Reason code<input name="code" required /></label>
        <label className="form-field">Review in days<input name="days" type="number" min={1} max={30} defaultValue={7} /></label>
        <label className="form-field full">Reason<input name="reason" required minLength={3} /></label><div className="form-field full"><button>Impose hold</button></div>
      </form></Card>
      <Card title="Release a hold"><p className="muted">High-severity holds require a different staff member from the person who imposed them.</p><form action={release as any} className="row"><input name="id" placeholder="Hold ID" required /><input name="reason" placeholder="Review outcome" required minLength={3} /><button>Release hold</button></form></Card>
    </Shell>
  );
}
