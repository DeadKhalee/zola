// Money is ALWAYS integer minor units + ISO 4217 code. Never floats.
const EXP: Record<string, number> = { MWK: 2, USD: 2, EUR: 2, GBP: 2, ZAR: 2, ZMW: 2, KES: 2, TZS: 2, UGX: 0, NGN: 2, GHS: 2, MZN: 2 };

export const exponent = (cur: string) => {
  const e = EXP[cur];
  if (e === undefined) throw new Error(`unknown currency ${cur}`);
  return e;
};

export function formatMinor(amountMinor: number, currency: string): string {
  const e = exponent(currency);
  const neg = amountMinor < 0;
  const abs = Math.abs(amountMinor);
  const base = 10 ** e;
  const whole = Math.floor(abs / base).toString().replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  const frac = e ? '.' + String(abs % base).padStart(e, '0') : '';
  return `${neg ? '-' : ''}${currency} ${whole}${frac}`;
}

export const money = (amount_minor: number, currency: string) => ({ amount_minor, currency });
