import Link from 'next/link';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { Card, Flash, Shell } from '@/components/ui';
import { get, post, run } from '@/lib/api';

async function reply(formData: FormData) {
  'use server';
  const id = String(formData.get('id') ?? '');
  const message = String(formData.get('message') ?? '');
  const result = await run(() => post('/admin/support/cases/' + id + '/messages', { message, reason: 'support_reply' }));
  revalidatePath('/support');
  revalidatePath('/support/' + id);
  redirect('/support/' + id + '?notice=' + encodeURIComponent(result));
}

async function updateState(formData: FormData) {
  'use server';
  const id = String(formData.get('id') ?? '');
  const result = await run(() => post('/admin/support/cases/' + id + '/update', {
    state: String(formData.get('state') ?? ''),
    reason: String(formData.get('reason') ?? ''),
  }));
  revalidatePath('/support');
  revalidatePath('/support/' + id);
  redirect('/support/' + id + '?notice=' + encodeURIComponent(result));
}

const label = (value: string) => value.replaceAll('_', ' ');

export default async function SupportCaseDetail({ params, searchParams }: { params: { id: string }; searchParams: { notice?: string } }) {
  const data = await get('/admin/support/cases/' + params.id);
  const supportCase = data.case;
  const messages = data.messages as any[];

  return (
    <Shell title="Support case">
      <p><Link className="text-link" href={'/support?state=' + supportCase.state}>← Back to {label(supportCase.state)} cases</Link></p>
      <Flash msg={searchParams.notice} />
      <div className="review-heading">
        <div>
          <span className={'status-tag case-' + supportCase.state}>{label(supportCase.state)}</span>
          <h2>{supportCase.subject}</h2>
          <p className="muted">{label(supportCase.category)} · {label(supportCase.priority)} priority</p>
        </div>
      </div>
      <div className="detail-grid">
        <Card title="Participant conversation">
          <div className="conversation-list">
            {messages.map((message: any) => (
              <article className={'conversation-message message-' + message.sender_type} key={message.id}>
                <div className="message-meta"><b>{message.sender_type === 'staff' ? 'Zola support' : message.sender_type === 'system' ? 'System update' : 'Participant'}</b><time>{new Date(message.created_at).toLocaleString()}</time></div>
                <p className="prose">{message.body}</p>
              </article>
            ))}
          </div>
          {supportCase.state !== 'closed' ? (
            <form action={reply} className="decision-form support-reply-form">
              <input type="hidden" name="id" value={supportCase.id} />
              <label htmlFor="support-reply">Reply to participant</label>
              <textarea id="support-reply" name="message" required minLength={1} maxLength={4000} rows={5} placeholder="Write a clear, respectful response. Do not request passwords or full payment details." />
              <button>Send reply</button>
            </form>
          ) : <p className="muted">This case is closed. It is read-only.</p>}
        </Card>
        <div>
          <Card title="Case details">
            <dl className="meta-list">
              <dt>Case ID</dt><dd className="mono">{supportCase.id}</dd>
              <dt>Participant ID</dt><dd className="mono">{supportCase.user_id}</dd>
              <dt>Category</dt><dd>{label(supportCase.category)}</dd>
              <dt>State</dt><dd>{label(supportCase.state)}</dd>
              <dt>Opened</dt><dd>{new Date(supportCase.opened_at).toLocaleString()}</dd>
              <dt>Response due</dt><dd>{new Date(supportCase.due_at).toLocaleString()}</dd>
              {supportCase.resolved_at && <><dt>Resolved</dt><dd>{new Date(supportCase.resolved_at).toLocaleString()}</dd></>}
            </dl>
          </Card>
          {supportCase.state !== 'closed' && (
            <Card title="Update case state">
              <form action={updateState} className="decision-form">
                <input type="hidden" name="id" value={supportCase.id} />
                <label htmlFor="case-state">New state</label>
                <select id="case-state" name="state" defaultValue={supportCase.state === 'open' ? 'in_progress' : supportCase.state}>
                  {['in_progress', 'waiting_user', 'resolved', 'closed'].map((state) => <option key={state} value={state}>{label(state)}</option>)}
                </select>
                <label htmlFor="case-reason">Internal reason for the change</label>
                <textarea id="case-reason" name="reason" required minLength={3} maxLength={500} rows={3} placeholder="Briefly record why you changed the state." />
                <button>Save state</button>
              </form>
            </Card>
          )}
        </div>
      </div>
    </Shell>
  );
}
