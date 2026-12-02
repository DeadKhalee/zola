import Link from 'next/link';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { Card, Flash, Shell } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const labels: Record<string, string> = {
  submitted: 'Submitted',
  verification_pending: 'Verification pending',
  needs_review: 'Needs review',
  verified: 'Verified',
  rejected: 'Rejected',
};
const money = (minor: string | number, currency: string, exponent: number) => {
  const amount = BigInt(minor);
  const scale = 10n ** BigInt(exponent);
  const whole = (amount / scale).toString().replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  return currency + ' ' + whole + (exponent ? '.' + (amount % scale).toString().padStart(exponent, '0') : '');
};

async function decideSubmission(formData: FormData) {
  'use server';
  const id = String(formData.get('id') ?? '');
  const decision = String(formData.get('decision') ?? '');
  const reason = String(formData.get('reason') ?? '');
  const message = await run(() => post('/admin/submissions/' + id + '/decision', { decision, reason }));
  revalidatePath('/submissions');
  revalidatePath('/submissions/' + id);
  redirect('/submissions/' + id + '?notice=' + encodeURIComponent(message));
}

export default async function SubmissionDetail({ params, searchParams }: { params: { id: string }; searchParams: { notice?: string } }) {
  const submission = await get('/admin/submissions/' + params.id);
  const canDecide = submission.status === 'needs_review' && submission.task_type === 'manual_review' && submission.verifier_code === 'manual_queue' && submission.reason_code === 'MANUAL_REVIEW_REQUIRED';

  return (
    <Shell title="Submission review">
      <p><Link className="text-link" href="/submissions">← Back to submissions</Link></p>
      <Flash msg={searchParams.notice} />
      <div className="review-heading">
        <div>
          <span className={'status-tag status-' + submission.status}>{labels[submission.status] ?? submission.status}</span>
          <h2>{submission.title}</h2>
          <p className="muted">{submission.advertiser} · {submission.country_code} · {submission.task_type.replaceAll('_', ' ')}</p>
        </div>
        <div className="review-reward"><span className="muted">Reward if verified</span><b>{money(submission.reward_amount_minor, submission.reward_currency, submission.reward_currency_exponent)}</b></div>
      </div>
      <div className="detail-grid">
        <Card title="Task instructions"><div className="prose">{submission.instructions}</div></Card>
        <Card title="Review context">
          <dl className="meta-list">
            <dt>Submission ID</dt><dd>{submission.id}</dd>
            <dt>Participant ID</dt><dd>{submission.user_id}</dd>
            <dt>Assignment</dt><dd>{submission.assignment_status}</dd>
            <dt>Submitted</dt><dd>{new Date(submission.submitted_at).toLocaleString()}</dd>
            <dt>Evidence hash</dt><dd className="mono">{submission.evidence_hash}</dd>
            {submission.reason_code && <><dt>System reason</dt><dd>{submission.reason_code}</dd></>}
            {submission.verification_rule_version && <><dt>Rule version</dt><dd>{submission.verification_rule_version}</dd></>}
          </dl>
        </Card>
      </div>
      <Card title="Submitted evidence">
        <p className="muted">This evidence is private participant data. Access is recorded in the audit log.</p>
        <pre className="evidence">{JSON.stringify(submission.evidence_refs, null, 2)}</pre>
      </Card>
      <Card title="Review criteria">
        <pre className="evidence">{JSON.stringify(submission.criteria_json, null, 2)}</pre>
      </Card>
      {canDecide ? (
        <Card title="Record your decision">
          <p className="muted">A verified decision posts the funded reward through the existing ledger workflow. Give a clear reason for either outcome.</p>
          <form action={decideSubmission} className="decision-form">
            <input type="hidden" name="id" value={submission.id} />
            <label htmlFor="decision-reason">Decision reason</label>
            <textarea id="decision-reason" name="reason" required minLength={3} maxLength={500} rows={3} placeholder="Explain what you checked and why this outcome is appropriate." />
            <div className="decision-buttons">
              <button name="decision" value="verified">Verify and release reward</button>
              <button name="decision" value="rejected" className="button-danger">Reject submission</button>
            </div>
          </form>
        </Card>
      ) : (
        <Card title={['verified', 'rejected'].includes(submission.status) ? 'Decision recorded' : 'Waiting for review'}>
          <p>{['verified', 'rejected'].includes(submission.status)
            ? 'This submission is ' + (labels[submission.status]?.toLowerCase() ?? submission.status) + '. Decisions cannot be changed from this screen.'
            : submission.status === 'needs_review'
              ? 'This submission was held by a risk or account control. Resolve that review before deciding it here.'
              : 'This task is still waiting for its trusted verification process. Manual decisions are disabled.'}</p>
        </Card>
      )}
    </Shell>
  );
}