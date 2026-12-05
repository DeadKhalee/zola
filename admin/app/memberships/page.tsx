import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { Card, Flash, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const MEMBERSHIP_STATES = ['all', 'active', 'pending', 'cancelled', 'expired', 'failed'] as const;
const PAYMENT_STATES = ['pending', 'settled', 'failed', 'refunded'] as const;
const label = (value: string) => value.replaceAll('_', ' ');
const countFor = (rows: any[], state: string) => Number(rows.find((row) => row.state === state)?.count ?? 0);

const approveSelection = async (fd: FormData) => {
  'use server';
  const paymentId = String(fd.get('payment_id'));
  const notice = await run(() => post(`/admin/memberships/approvals/${paymentId}/approve`, { reason: String(fd.get('reason')) }));
  revalidatePath('/memberships');
  redirect(`/memberships?notice=${encodeURIComponent(notice)}`);
};

const confirmSettlement = async (fd: FormData) => {
  'use server';
  const paymentId = String(fd.get('payment_id'));
  const notice = await run(() => post('/admin/memberships/payments/' + paymentId + '/confirm-settlement', {
    provider_ref: String(fd.get('provider_ref')),
    confirmed_received: fd.get('confirmed_received') === 'on',
    reason: String(fd.get('reason')),
  }));
  revalidatePath('/memberships');
  redirect('/memberships?payment_state=settled&notice=' + encodeURIComponent(notice));
};
function money(minor: string | number, currency: string, exponent: number) {
  const amount = BigInt(minor);
  const scale = 10n ** BigInt(exponent);
  const whole = (amount / scale).toString().replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  const fraction = exponent ? '.' + (amount % scale).toString().padStart(exponent, '0') : '';
  return currency + ' ' + whole + fraction;
}

function Metric({ title, value, note }: { title: string; value: string | number; note: string }) {
  return <div className="metric-card"><span className="metric-label">{title}</span><strong>{value}</strong><span className="metric-note">{note}</span></div>;
}

export default async function Memberships({ searchParams }: { searchParams: { state?: string; payment_state?: string; notice?: string } }) {
  const memberState = MEMBERSHIP_STATES.includes(searchParams.state as any) ? searchParams.state! : 'active';
  const paymentState = PAYMENT_STATES.includes(searchParams.payment_state as any) ? searchParams.payment_state! : 'pending';
  const memberQuery = memberState === 'all' ? '' : '?state=' + encodeURIComponent(memberState);
  const [products, members, payments, summary, upgrades, approvals] = await Promise.all([
    get('/admin/memberships/products'),
    get('/admin/memberships/instances' + memberQuery),
    get('/admin/memberships/payments?state=' + encodeURIComponent(paymentState)),
    get('/admin/memberships/summary'),
    get('/admin/memberships/upgrades'),
    get('/admin/memberships/approvals'),
  ]);
  const active = countFor(summary.memberships, 'active');
  const pending = countFor(summary.memberships, 'pending');
  const pendingPayments = summary.payments.filter((row: any) => row.state === 'pending').reduce((sum: number, row: any) => sum + Number(row.count), 0);
  const memberRows = members.map((row: any) => ({
    id: row.id,
    user_id: row.user_id,
    plan: row.display_name,
    country: row.country_code,
    state: row.state,
    approval: row.approval_state ?? '—',
    payment: row.latest_payment_state ?? '—',
    starts: row.starts_at,
    ends: row.ends_at,
    created: row.created_at,
  }));

  return (
    <Shell title="Memberships">
      <Flash msg={searchParams.notice} />
      <p className="page-intro">Review paid rank selections before activating participant task limits. A rank never guarantees or funds a participant reward.</p>
      <div className="grid">
        <Metric title="Active memberships" value={active} note="Paid term currently in effect" />
        <Metric title="Pending checkouts" value={pendingPayments} note="Waiting for provider settlement" />
        <Metric title="Pending memberships" value={pending} note="Payment or approval still pending" />
        <Metric title="Paid selections to review" value={approvals.length} note="Only settled payments appear here" />
        <Metric title="Available plans" value={summary.active_products} note="Published for a current term" />
      </div>
      <div className="policy-note"><b>Approval rule</b><span>A selected rank appears in this queue only after its payment settles. Approval activates the paid rank and its task allowance. Membership payments remain separate from advertiser-funded rewards.</span></div>
      <Card title={`Paid rank selections awaiting approval (${approvals.length})`}>
        {approvals.length ? <div className="product-grid">{approvals.map((row: any) => <article className="product-card" key={row.payment_id}>
          <div className="product-card-top"><span className="status-tag status-pending">Payment settled · review needed</span><span className="product-country">{row.country_code}</span></div>
          <h3>{row.selected_rank}</h3>
          {row.request_type === 'rank_upgrade' && <p>Upgrade from {row.from_rank}</p>}
          <div className="identity-confirmation">
            <b>Confirm this member</b>
            <dl className="meta-list">
              <dt>Legal name</dt><dd>{[row.legal_first_name, row.legal_last_name].filter(Boolean).join(' ') || 'Not provided'}</dd>
              <dt>Display name</dt><dd>{row.display_name || 'Not set'}</dd>
              <dt>Email</dt><dd>{row.member_email || 'Not available'} · {row.email_verified ? 'verified' : 'not verified'}</dd>
              <dt>Phone</dt><dd>{row.phone_e164 || 'Not provided'}</dd>
              <dt>Member country</dt><dd>{row.member_country_code || 'Not set'}</dd>
              <dt>Identity check</dt><dd>{row.identity_status ? label(row.identity_status) : 'Not submitted'}</dd>
              <dt>Member ID</dt><dd><code>{row.user_id}</code></dd>
            </dl>
          </div>
          <div className="product-price">{money(row.amount_minor, row.currency, row.minor_exponent)}</div>
          <p>Payment confirmed {row.settled_at ? new Date(row.settled_at).toLocaleString() : '—'}</p>
          <form action={approveSelection as any} className="management-row">
            <input type="hidden" name="payment_id" value={row.payment_id} />
            <label>Approval reason<input name="reason" placeholder="Review completed" minLength={3} required /></label>
            <button>Approve and activate rank</button>
          </form>
        </article>)}</div> : <p className="empty-state">No paid rank selections are waiting for review.</p>}
      </Card>
      <Card title="Published membership plans">
        {products.length ? <div className="product-grid">{products.map((product: any) => {
          const features = product.feature_entitlements ?? {};
          const limit = features.daily_task_limit;
          return <article className="product-card" key={product.id}>
            <div className="product-card-top"><span className={'status-tag status-' + product.publication_state}>{label(product.publication_state)}</span><span className="product-country">{product.country_code}</span></div>
            <h3>{product.display_name}</h3>
            <div className="product-price">{money(product.price_minor, product.currency, product.minor_exponent)}</div>
            <p>{features.summary ?? (limit ? 'Allows up to ' + limit + ' accepted tasks per day when approved campaigns are available.' : 'No task limit entitlement is configured.')}</p>
            <div className="product-meta"><span>Version {product.version}</span><span>{product.term_days} days · {label(product.billing_period)}</span></div>
          </article>;
        })}</div> : <p className="empty-state">No membership plans are configured.</p>}
        <p className="muted small-note">Published plan terms are versioned and immutable. Use the approved product migration process for changes.</p>
      </Card>
      <Card title="Member accounts">
        <form className="row filter-form">
          <label htmlFor="membership-state">Membership state</label>
          <select id="membership-state" name="state" defaultValue={memberState}>{MEMBERSHIP_STATES.map((state) => <option key={state} value={state}>{label(state)}</option>)}</select>
          <input type="hidden" name="payment_state" value={paymentState} />
          <button>Apply filter</button>
        </form>
        <Table rows={memberRows} cols={['user_id', 'plan', 'country', 'state', 'approval', 'payment', 'starts', 'ends']} />
      </Card>
      <Card title="Membership payment activity">
        <form className="row filter-form">
          <label htmlFor="payment-state">Payment state</label>
          <select id="payment-state" name="payment_state" defaultValue={paymentState}>{PAYMENT_STATES.map((state) => <option key={state} value={state}>{label(state)}</option>)}</select>
          <input type="hidden" name="state" value={memberState} />
          <button>Apply filter</button>
        </form>
        <div className="scroll"><table>
          <thead><tr><th>Payment</th><th>Member</th><th>Plan</th><th>Payment type</th><th>Country</th><th>Amount</th><th>State</th><th>Provider</th><th>Settled</th><th>Created</th><th>Review & action</th></tr></thead>
          <tbody>{payments.map((row: any) => {
            const approval = approvals.find((item: any) => item.payment_id === row.id);
            const legalName = [row.legal_first_name, row.legal_last_name].filter(Boolean).join(' ') || 'Not provided';
            const memberName = row.member_display_name || row.display_name || legalName;
            return <tr key={row.id}>
              <td><code title={row.id}>{row.id}</code></td>
              <td><b>{memberName}</b><br /><small>{row.member_email || 'Email unavailable'}</small></td>
              <td>{row.display_name}</td>
              <td>{row.payment_type === 'rank_upgrade' ? row.from_rank + ' → ' + row.to_rank : 'Initial purchase'}</td>
              <td>{row.country_code}</td>
              <td>{money(row.amount_minor, row.currency, row.minor_exponent)}</td>
              <td><span className={'status-tag status-' + row.state}>{row.state}</span></td>
              <td>{row.provider_code}{row.provider_ref ? <><br /><small>Ref: {row.provider_ref}</small></> : null}</td>
              <td>{row.paid_at ? new Date(row.paid_at).toLocaleString() : '—'}</td>
              <td>{new Date(row.created_at).toLocaleString()}</td>
              <td>
                <details className="member-review">
                  <summary>Confirm member</summary>
                  <div className="identity-confirmation">
                    <dl className="meta-list">
                      <dt>Legal name</dt><dd>{legalName}</dd>
                      <dt>Display name</dt><dd>{row.member_display_name || 'Not set'}</dd>
                      <dt>Email</dt><dd>{row.member_email || 'Not available'} · {row.email_verified ? 'verified' : 'not verified'}</dd>
                      <dt>Phone</dt><dd>{row.phone_e164 || 'Not provided'}</dd>
                      <dt>Member country</dt><dd>{row.member_country_code || 'Not set'}</dd>
              <dt>Identity check</dt><dd>{row.identity_status ? label(row.identity_status) : 'Not submitted'}</dd>
                      <dt>Member ID</dt><dd><code>{row.user_id}</code></dd>
                      <dt>Account created</dt><dd>{row.member_created_at ? new Date(row.member_created_at).toLocaleString() : 'Not available'}</dd>
                      <dt>Payment reference</dt><dd>{row.provider_ref || 'Not supplied'}</dd>
                    </dl>
                  </div>
                </details>
                {approval ? <form action={approveSelection as any} className="membership-approve-form">
                  <input type="hidden" name="payment_id" value={row.id} />
                  <label>Approval reason<input name="reason" placeholder="Member and settled payment verified" minLength={3} required /></label>
                  <button type="submit">Approve and activate</button>
                </form> : row.state === 'pending'
                  ? <form action={confirmSettlement as any} className="membership-approve-form settlement-form">
                    <input type="hidden" name="payment_id" value={row.id} />
                    <label>Provider transaction reference<input name="provider_ref" placeholder="Reference from provider statement" minLength={3} maxLength={200} required /></label>
                    <label className="settlement-confirm"><input type="checkbox" name="confirmed_received" required /> I verified the exact payment was received.</label>
                    <label>Confirmation reason<input name="reason" placeholder="Provider statement checked" minLength={3} required /></label>
                    <button type="submit">Confirm settlement</button>
                    <small>This records the payment in the ledger. After confirmation, approve the paid rank separately.</small>
                  </form>
                  : row.state === 'settled' ? <span className="muted">No approval pending</span> : <span className="muted">Payment is not eligible for approval</span>}
              </td>
            </tr>;
          })}</tbody>
        </table></div>
        <p className="muted small-note">For payments verified outside the automatic callback, confirm receipt with the provider reference first. The settlement is posted to the ledger and audited; then approve the paid rank.</p>
      </Card>
      <Card title="Membership rank upgrades">
        <Table rows={upgrades.map((row: any) => ({ ...row, difference_paid: money(row.amount_minor, row.currency, row.minor_exponent) }))} cols={['id', 'user_id', 'from_rank', 'to_rank', 'difference_paid', 'state', 'created_at', 'settled_at']} />
        <p className="muted small-note">A confirmed payment is required before approval. Every activation is recorded in the admin audit trail.</p>
      </Card>
    </Shell>
  );
}
