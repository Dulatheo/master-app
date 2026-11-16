import { Injectable } from '@nestjs/common';
import { z } from 'zod';
import { Database } from './database';

// Compare numeric components, never decimal numbers or lexicographic strings.
export const appVersion = z.string().max(20).regex(/^(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})$/);
export function compareAppVersions(left: string, right: string): number {
  const a = appVersion.parse(left).split('.').map(Number);
  const b = appVersion.parse(right).split('.').map(Number);
  for (let i = 0; i < 3; i++) if (a[i] !== b[i]) return Math.sign(a[i]! - b[i]!);
  return 0;
}

const copy = z.object({
  title: z.string().trim().min(1).max(160),
  message: z.string().trim().min(1).max(2000),
  update: z.string().trim().min(1).max(80),
  skip: z.string().trim().min(1).max(80),
}).strict();
const translations = z.object({ ru: copy, kk: copy, en: copy }).strict();
export const updatePlatform = z.enum(['ios', 'android']);
type UpdatePlatform = z.infer<typeof updatePlatform>;
export const updatePolicySchema = z.object({
  platform: updatePlatform,
  enabled: z.boolean(),
  minimumVersion: appVersion,
  latestVersion: appVersion,
  storeUrl: z.string().url().max(500),
  required: translations,
  optional: translations,
}).strict().superRefine((policy, context) => {
  if (compareAppVersions(policy.minimumVersion, policy.latestVersion) > 0) {
    context.addIssue({ code: 'custom', path: ['minimumVersion'], message: 'Minimum version must not exceed latest version.' });
  }
  const url = new URL(policy.storeUrl);
  const validStore = policy.platform === 'ios'
    ? url.hostname === 'apps.apple.com' && /\/id\d+$/.test(url.pathname)
    : url.hostname === 'play.google.com' && url.pathname === '/store/apps/details' && /^[a-zA-Z][\w]*(\.[\w]+)+$/.test(url.searchParams.get('id') ?? '');
  if (url.protocol !== 'https:' || url.username || url.password || url.port || url.hash || !validStore) {
    context.addIssue({ code: 'custom', path: ['storeUrl'], message: 'Use an HTTPS app page on the platform store.' });
  }
});
export type UpdatePolicy = z.infer<typeof updatePolicySchema>;
// Unknown query parameters are dropped, not rejected, so newer clients keep working against this server.
const requestSchema = z.object({ platform: updatePlatform, version: appVersion });
/** Every launch and resume asks; a short cache keeps that off the database. Policy changes apply within this time. */
export const POLICY_CACHE_MS = 30_000;

export function updateForVersion(policy: UpdatePolicy, version: string) {
  if (!policy.enabled || compareAppVersions(version, policy.latestVersion) >= 0) return { update: null };
  const mode = compareAppVersions(version, policy.minimumVersion) < 0 ? 'required' : 'optional';
  return { update: { mode, targetVersion: policy.latestVersion, storeUrl: policy.storeUrl, texts: policy[mode] } };
}

/** Public installation policy; contains no account or session data. */
@Injectable()
export class AppUpdatesService {
  private readonly cache = new Map<UpdatePlatform, { expires: number; policy: Promise<UpdatePolicy | null> }>();
  /** Tests replace the clock. */
  now: () => number = Date.now;
  constructor(private readonly db: Database) {}

  async configuration(input: unknown) {
    const { platform, version } = requestSchema.parse(input);
    const policy = await this.policy(platform);
    return policy ? updateForVersion(policy, version) : { update: null };
  }

  private policy(platform: UpdatePlatform): Promise<UpdatePolicy | null> {
    const cached = this.cache.get(platform);
    if (cached && cached.expires > this.now()) return cached.policy;
    const policy = this.load(platform);
    this.cache.set(platform, { expires: this.now() + POLICY_CACHE_MS, policy });
    // A failed read is not cached: the next request tries the database again.
    policy.catch(() => { if (this.cache.get(platform)?.policy === policy) this.cache.delete(platform); });
    return policy;
  }

  private async load(platform: UpdatePlatform): Promise<UpdatePolicy | null> {
    const result = await this.db.pool.query('SELECT policy FROM app_update_policies WHERE platform = $1', [platform]);
    if (!result.rows.length) return null;
    const policy = updatePolicySchema.parse(result.rows[0].policy);
    if (policy.platform !== platform) throw new Error('Update policy platform mismatch.');
    return policy;
  }
}
