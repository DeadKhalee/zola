import { q } from '../db';

/** Versioned verification rules. Only trusted verifiers / staff can reach 'verified' (client claims are never proof). */
export async function runVerification(submissionId: string, requestId = 'worker') {
  const r = (await q(
    `select s.id, s.status, s.evidence_refs, v.task_type, v.criteria_json, v.verification_rule_version
       from task_submissions s join task_assignments a on a.id = s.assignment_id
       join campaign_versions v on v.id = a.version_id where s.id = $1`, [submissionId])).rows[0];
  if (!r || r.status !== 'verification_pending') return 'skipped';
  const decide = (d: string, code: string, reason: string) =>
    q(`select decide_submission($1,$2,$3,null,$4,$5,'system',null,$6)`, [submissionId, d, code, reason, r.verification_rule_version, requestId]);

  switch (r.task_type) {
    case 'survey_answers': {
      const expected: Record<string, string> = r.criteria_json?.answers ?? {};
      const given: Record<string, string> = r.evidence_refs?.answers ?? {};
      const keys = Object.keys(expected);
      const correct = keys.filter((k) => String(given[k] ?? '').trim().toLowerCase() === String(expected[k]).trim().toLowerCase()).length;
      const need = Number(r.criteria_json?.min_correct ?? keys.length);
      await decide(correct >= need && keys.length > 0 ? 'verified' : 'rejected', 'auto_survey', correct >= need ? 'CRITERIA_MET' : 'CRITERIA_NOT_MET');
      return 'decided';
    }
    case 'manual_review':
      await decide('needs_review', 'manual_queue', 'MANUAL_REVIEW_REQUIRED');
      return 'queued_for_review';
    case 'provider_callback':
      return 'awaiting_provider';                       // decided by the signed task.completed webhook
    default:
      return 'skipped';
  }
}
