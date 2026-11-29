import { revalidatePath } from 'next/cache';
import { Card, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const open = async (fd: FormData) => { 'use server'; await run(() => post('/admin/risk/cases', { subject_type: fd.get('type'), subject_id: String(fd.get('subject')), category: String(fd.get('category')), severity: fd.get('severity'), reason: String(fd.get('reason')) })); revalidatePath('/risk'); };
const hold = async (fd: FormData) => { 'use server'; await run(() => post('/admin/risk/holds', { case_id: String(fd.get('case')), subject_type: fd.get('type'), subject_id: String(fd.get('subject')), scope: fd.get('scope'), reason_code: String(fd.get('code')), review_in_days: Number(fd.get('days') || 7), reason: String(fd.get('reason')) })); revalidatePath('/risk'); };
const release = async (fd: FormData) => { 'use server'; await run(() => post(`/admin/risk/holds/${fd.get('id')}/release`, { reason: String(fd.get('reason')) })); revalidatePath('/risk'); };

export default async function Risk() {
  const cases = await get('/admin/risk/cases?state=open');
  const types = ['user', 'advertiser', 'campaign', 'payout'];
  return (
    <Shell title="Risk cases & holds">
      <p className="muted">Holds must be scoped (tasks / payout / reward / membership / funding), reason-coded, owned and given a review date — never a blanket lock.</p>
      <Table rows={cases} cols={['id', 'subject_type', 'subject_id', 'category', 'severity', 'state', 'due_at', 'reason']} />
      <Card title="Open a case"><form action={open as any} className="row"><select name="type">{types.concat('provider').map((t) => <option key={t}>{t}</option>)}</select><input name="subject" placeholder="Subject id" required /><input name="category" placeholder="Category" required /><select name="severity"><option>low</option><option>medium</option><option>high</option><option>critical</option></select><input name="reason" placeholder="Reason" required minLength={3} /><button>Open</button></form></Card>
      <Card title="Impose a scoped hold"><form action={hold as any} className="row"><input name="case" placeholder="Case id" required /><select name="type">{types.map((t) => <option key={t}>{t}</option>)}</select><input name="subject" placeholder="Subject id" required /><select name="scope">{['tasks', 'payout', 'reward', 'membership', 'funding', 'all'].map((s) => <option key={s}>{s}</option>)}</select><input name="code" placeholder="Reason code" required /><input name="days" type="number" min={1} max={30} defaultValue={7} /><input name="reason" placeholder="Reason" required minLength={3} /><button>Impose</button></form></Card>
      <Card title="Release a hold (high-severity: a different person than the imposer)"><form action={release as any} className="row"><input name="id" placeholder="Hold id" required /><input name="reason" placeholder="Outcome" required minLength={3} /><button>Release</button></form></Card>
    </Shell>
  );
}
