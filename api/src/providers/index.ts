import type { PaymentProvider } from './types';
import { MockProvider } from './mock';

const registry = new Map<string, PaymentProvider>();

/** Register real adapters here (one per contracted provider). Live providers require signed contracts + approvals. */
export function getProvider(code: string): PaymentProvider | undefined {
  if (!registry.has('mock')) registry.set('mock', new MockProvider());
  return registry.get(code);
}
export function registerProvider(p: PaymentProvider) { registry.set(p.code, p); }
export function mustProvider(code: string): PaymentProvider {
  const p = getProvider(code);
  if (!p) throw new Error(`provider ${code} not configured`);
  return p;
}
