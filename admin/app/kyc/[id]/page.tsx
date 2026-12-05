import Link from 'next/link';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { Card, Flash, Shell } from '@/components/ui';
import { get, post, run } from '@/lib/api';

async function decide(formData: FormData) {
  'use server';
  const id = String(formData.get('id') ?? '');
  const result = await run(() => post('/admin/kyc/cases/' + id + '/decision', {
    decision: String(formData.get('decision') ?? ''),
    decision_code: String(formData.get('decision_code') || 'MANUAL'),
    safe_reason: String(formData.get('safe_reason') ?? '').trim() || undefined,
    valid_months: Number(formData.get('valid_months') || 24),
    reason: String(formData.get('reason') ?? ''),
  }));
  revalidatePath('/kyc');
  revalidatePath('/kyc/' + id);
  redirect('/kyc/' + id + '?notice=' + encodeURIComponent(result));
}

const label = (value: string) => value.replaceAll('_', ' ');

export default async function KycCase({ params, searchParams }: { params: { id: string }; searchParams: { notice?: string } }) {
  const data = await get('/admin/kyc/cases/' + params.id);
  const item = data.case;
  const documents = data.documents as any[];
  const terminal = ['approved', 'rejected', 'restricted'].includes(item.status);
  const participant = data.participant ?? {};
  const identity = data.identity_submission;

  return (
    <Shell title="Identity case review">
      <p><Link className="text-link" href={'/kyc?status=' + item.status}>← Back to {label(item.status)} cases</Link></p>
      <Flash msg={searchParams.notice} />
      <div className="review-heading"><div>
        <span className={'status-tag status-' + item.status}>{label(item.status)}</span>
        <h2>{item.country_code} · {label(item.risk_tier ?? 'standard')} risk</h2>
        <p className="muted">{item.provider_code === 'manual_review' ? 'Manual form review · access is audited' : 'Provider-led review · decisions are recorded in the audit trail'}</p>
      </div></div>
      <div className="detail-grid">
        <Card title="Case and provider details">
          <dl className="meta-list">
            <dt>Case ID</dt><dd className="mono">{item.id}</dd>
            <dt>Participant ID</dt><dd className="mono">{item.user_id}</dd>
            <dt>Country</dt><dd>{item.country_code}</dd>
            <dt>Review source</dt><dd>{item.provider_code === 'manual_review' ? 'Manual form' : item.provider_code}</dd>
            <dt>Case reference</dt><dd className="mono">{item.provider_case_ref}</dd>
            <dt>Document type</dt><dd>{item.document_type ?? 'Not provided'}</dd>
            <dt>Name match</dt><dd>{item.name_match ?? 'Not reported'}</dd>
            <dt>Liveness</dt><dd>{item.liveness_result ?? 'Not reported'}</dd>
            <dt>Opened</dt><dd>{new Date(item.opened_at).toLocaleString()}</dd>
            <dt>{item.status === 'approved' ? 'Valid until' : 'Review target (estimate)'}</dt><dd>{item.status === 'approved' ? (item.expires_at ? new Date(item.expires_at).toLocaleString() : '—') : (['pending', 'more_information', 'escalated'].includes(item.status) && item.next_review_at ? new Date(item.next_review_at).toLocaleString() : '—')}</dd>
            <dt>Expires</dt><dd>{item.expires_at ? new Date(item.expires_at).toLocaleDateString() : '—'}</dd>
            <dt>User-safe explanation</dt><dd>{item.decision_reason_safe ?? '—'}</dd>
          </dl>
        </Card>
        <Card title="Participant details">
          <dl className="meta-list">
            <dt>Legal name</dt><dd>{[participant.legal_first_name, participant.legal_last_name].filter(Boolean).join(' ') || 'Not provided'}</dd>
            <dt>Date of birth</dt><dd>{participant.date_of_birth ? new Date(participant.date_of_birth).toLocaleDateString() : 'Not provided'}</dd>
            <dt>Phone</dt><dd>{participant.phone_e164 ?? 'Not provided'}</dd>
          </dl>
        </Card>
        {identity && <Card title="Manual intake details">
          <dl className="meta-list">
            <dt>Address</dt><dd>{[identity.address_line1, identity.address_line2, identity.city, identity.region, identity.postal_code].filter(Boolean).join(', ')}</dd>
            <dt>Country</dt><dd>{identity.country_code}</dd>
            <dt>Phone</dt><dd>{identity.phone_e164}</dd>
            <dt>ID type</dt><dd>{identity.document_type === 'national_id' ? 'National ID' : 'Passport'}</dd>
            <dt>ID number</dt><dd className="mono">{identity.document_number ?? 'Sensitive value was cleared after the decision'}</dd>
            <dt>Submitted</dt><dd>{new Date(identity.submitted_at).toLocaleString()}</dd>
          </dl>
          <p className="muted small-note">The participant supplied these details without uploading an ID image. The entered number is not independently validated by this form.</p>
        </Card>}
        <Card title={item.provider_code === 'manual_review' ? 'Submission and files' : 'Provider document metadata'}>
          {documents.length ? <div className="scroll"><table><thead><tr><th>Document</th><th>Issuing country</th><th>Expiry</th><th>Received</th></tr></thead><tbody>
            {documents.map((doc: any) => <tr key={doc.id}><td>{doc.document_type}</td><td>{doc.issuing_country}</td><td>{doc.expires_at ? new Date(doc.expires_at).toLocaleDateString() : '—'}</td><td>{new Date(doc.uploaded_at).toLocaleString()}</td></tr>)}
          </tbody></table></div> : <p className="empty-state">{item.provider_code === 'manual_review' ? 'No document images were requested or uploaded.' : 'The provider has not reported document metadata for this case.'}</p>}
          <p className="muted small-note">{item.provider_code === 'manual_review' ? 'No identity image is collected in this flow. Confirm the submitted details through the approved review procedure.' : 'Identity images are not displayed here. Use the linked provider review process.'}</p>
        </Card>
      </div>
      {terminal ? <Card title="Decision complete"><p>This case is {label(item.status)} and cannot be changed from this page.</p></Card> : (
        <Card title="Record identity decision">
          <p className="muted">Review the submitted details using your approved process. Do not put document numbers or sensitive details in the user-safe explanation.</p>
          <form action={decide} className="decision-form">
            <input type="hidden" name="id" value={item.id} />
            <label htmlFor="kyc-decision">Decision</label>
            <select id="kyc-decision" name="decision" defaultValue="more_information"><option value="approved">Approve</option><option value="rejected">Reject</option><option value="more_information">Request more information</option><option value="restricted">Restrict and escalate</option></select>
            <label htmlFor="kyc-safe-reason">Message for the participant (optional)</label>
            <textarea id="kyc-safe-reason" name="safe_reason" rows={3} maxLength={300} placeholder="Safe, concise explanation. No identity numbers." />
            <label htmlFor="kyc-validity">Approval validity in months</label>
            <input id="kyc-validity" name="valid_months" type="number" min={1} max={60} defaultValue={24} />
            <label htmlFor="kyc-reason">Internal review reason</label>
            <textarea id="kyc-reason" name="reason" rows={3} minLength={3} maxLength={500} required placeholder="Record the control basis for this decision." />
            <button>Record decision</button>
          </form>
          {item.risk_tier === 'high' && <p className="muted small-note">High-risk approval is a two-person process. The first approval records the reviewer and escalates the case; a different authorised reviewer must complete it.</p>}
        </Card>
      )}
    </Shell>
  );
}
