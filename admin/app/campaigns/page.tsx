import { revalidatePath } from 'next/cache';
import { Card, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const act = (path: (fd: FormData) => string, body: (fd: FormData) => object) => async (fd: FormData) => { 'use server'; await run(() => post(path(fd), body(fd))); revalidatePath('/campaigns'); };
const advDecision = async (fd: FormData) => { 'use server'; await run(() => post(`/admin/advertisers/${fd.get('id')}/decision`, { decision: fd.get('decision'), reason: String(fd.get('reason')) })); revalidatePath('/campaigns'); };
const review = async (fd: FormData) => { 'use server'; await run(() => post(`/admin/campaign-versions/${fd.get('id')}/review`, { decision: fd.get('decision'), reason: String(fd.get('reason')) })); revalidatePath('/campaigns'); };
const publish = async (fd: FormData) => { 'use server'; await run(() => post(`/admin/campaigns/${fd.get('id')}/publish`, { reason: String(fd.get('reason')) })); revalidatePath('/campaigns'); };
const pause = async (fd: FormData) => { 'use server'; await run(() => post(`/admin/campaigns/${fd.get('id')}/pause`, { reason: String(fd.get('reason')) })); revalidatePath('/campaigns'); };
void act;

export default async function Campaigns() {
  const [advs, versions, subs] = await Promise.all([get('/admin/advertisers?status=pending'), get('/admin/campaign-versions?status=submitted'), get('/admin/submissions?status=needs_review')]);
  return (
    <Shell title="Advertisers & campaigns">
      <Card title="Advertiser KYB queue">
        <Table rows={advs} />
        {advs.map((a: any) => <form key={a.id} action={advDecision as any} className="row"><input type="hidden" name="id" value={a.id} /><select name="decision"><option>approved</option><option>rejected</option><option>more_information</option><option>suspended</option></select><input name="reason" placeholder="Reason" required minLength={3} /><button>Decide {a.legal_name}</button></form>)}
      </Card>
      <Card title="Campaign versions awaiting review (reviewer must differ from creator)">
        <Table rows={versions} />
        {versions.map((v: any) => <form key={v.id} action={review as any} className="row"><input type="hidden" name="id" value={v.id} /><select name="decision"><option>approved</option><option>rejected</option></select><input name="reason" placeholder="Reason" required minLength={3} /><button>Review {v.title}</button></form>)}
      </Card>
      <Card title="Publish / pause a campaign">
        <form action={publish as any} className="row"><input name="id" placeholder="Campaign id" required /><input name="reason" placeholder="Reason" required minLength={3} /><button>Publish (needs settled funds)</button></form>
        <form action={pause as any} className="row"><input name="id" placeholder="Campaign id" required /><input name="reason" placeholder="Reason" required minLength={3} /><button>Pause</button></form>
      </Card>
      <Card title="Task submissions needing manual review"><Table rows={subs} /></Card>
    </Shell>
  );
}
