const ZONE = 'Africa/Blantyre';
const OPEN_MINUTE = 8 * 60;
const CLOSE_MINUTE = 16 * 60;

function localParts(at: Date) {
  const parts = new Intl.DateTimeFormat('en-GB', {
    timeZone: ZONE,
    weekday: 'short',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
  }).formatToParts(at);
  const get = (type: Intl.DateTimeFormatPartTypes) => parts.find((part) => part.type === type)?.value ?? '';
  return {
    weekday: get('weekday'),
    year: Number(get('year')),
    month: Number(get('month')),
    day: Number(get('day')),
    minuteOfDay: Number(get('hour')) * 60 + Number(get('minute')),
  };
}

const isWeekday = (day: string) => day !== 'Sat' && day !== 'Sun';

/** Returns null while provider payout submission is open; otherwise the next local 08:00. */
export function nextPayoutProcessingStart(at = new Date()): Date | null {
  const local = localParts(at);
  if (isWeekday(local.weekday) && local.minuteOfDay >= OPEN_MINUTE && local.minuteOfDay < CLOSE_MINUTE) return null;

  const date = new Date(Date.UTC(local.year, local.month - 1, local.day));
  if (!isWeekday(local.weekday)) {
    date.setUTCDate(date.getUTCDate() + (local.weekday === 'Sat' ? 2 : 1));
  } else if (local.minuteOfDay >= CLOSE_MINUTE) {
    date.setUTCDate(date.getUTCDate() + 1);
  }
  while ([0, 6].includes(date.getUTCDay())) date.setUTCDate(date.getUTCDate() + 1);

  const y = date.getUTCFullYear();
  const m = String(date.getUTCMonth() + 1).padStart(2, '0');
  const d = String(date.getUTCDate()).padStart(2, '0');
  // Malawi uses CAT (UTC+02:00); the named zone above determines which local date is next.
  return new Date(`${y}-${m}-${d}T08:00:00+02:00`);
}
