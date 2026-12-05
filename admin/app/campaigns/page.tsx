import { redirect } from 'next/navigation';
import { revalidatePath } from 'next/cache';
import { Card, Flash, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const finish = async (message: string) => { revalidatePath('/campaigns'); redirect(`/campaigns?notice=${encodeURIComponent(message)}`); };
const advDecision = async (fd: FormData) => { 'use server'; await finish(await run(() => post(`/admin/advertisers/${fd.get('id')}/decision`, { decision: fd.get('decision'), reason: String(fd.get('reason')) }))); };
const review = async (fd: FormData) => { 'use server'; await finish(await run(() => post(`/admin/campaign-versions/${fd.get('id')}/review`, { decision: fd.get('decision'), reason: String(fd.get('reason')) }))); };
const publish = async (fd: FormData) => { 'use server'; await finish(await run(() => post(`/admin/campaigns/${fd.get('id')}/publish`, { reason: String(fd.get('reason')) }))); };
const pause = async (fd: FormData) => { 'use server'; await finish(await run(() => post(`/admin/campaigns/${fd.get('id')}/pause`, { reason: String(fd.get('reason')) }))); };

export default async function Campaigns({ searchParams }: { searchParams: { notice?: string } }) {
  const [advs, versions] = await Promise.all([get('/admin/advertisers?status=pending'), get('/admin/campaign-versions?status=submitted')]);
  return (
    <Shell title="Advertisers & campaigns">
      <Flash msg={searchParams.notice} />
      <Card title="Advertiser verification queue">
        <Table rows={advs} />
        {advs.map((a: any) => <form key={a.id} action={advDecision as any} className="row management-row"><input type="hidden" name="id" value={a.id} /><select name="decision"><option>approved</option><option>rejected</option><option>more_information</option><option>suspended</option></select><input name="reason" placeholder="Decision reason" required minLength={3} /><button>Record decision</button></form>)}
      </Card>
      <Card title="Campaign versions awaiting review">
        <p className="muted">Review eligibility, budget and creative evidence. Your reviewer account must differ from the campaign creator.</p>
        <Table rows={versions} />
        {versions.map((v: any) => <form key={v.id} action={review as any} className="row management-row"><input type="hidden" name="id" value={v.id} /><select name="decision"><option>approved</option><option>rejected</option></select><input name="reason" placeholder="Review reason" required minLength={3} /><button>Review {v.title}</button></form>)}
      </Card>
      <Card title="Publish or pause a campaign">
        <form action={publish as any} className="row"><input name="id" placeholder="Campaign ID" required /><input name="reason" placeholder="Reason" required minLength={3} /><button>Publish · requires settled funding</button></form>
        <form action={pause as any} className="row management-row"><input name="id" placeholder="Campaign ID" required /><input name="reason" placeholder="Reason" required minLength={3} /><button>Pause campaign</button></form>
      </Card>
    </Shell>
  );
}
