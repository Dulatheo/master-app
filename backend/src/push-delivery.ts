import { connect, ClientHttp2Session, constants } from 'node:http2';
import { createPrivateKey, KeyObject, sign } from 'node:crypto';

/**
 * Delivery of push messages to Apple (APNs, token auth over HTTP/2) and Google (FCM HTTP v1).
 * Plain Node: `node:http2`, `node:crypto` and `fetch`, no SDKs. Device tokens, keys and access
 * tokens are never logged.
 */

export type ApnsEnvironment = 'sandbox' | 'production';
export type PushDevice = { platform: 'ios' | 'android'; token: string; apnsEnvironment: ApnsEnvironment | null };

/** One message, already built for both platforms (see `push.ts`). */
export type PushMessage = {
  /** The APNs JSON body: `aps` plus the custom keys. */
  apns: Record<string, unknown>;
  /** FCM `data`: string values only. */
  data: Record<string, string>;
  /**
   * The notification id, as APNs `apns-collapse-id`. FCM gets no `collapse_key`: it keeps at
   * most four different keys for an offline phone and drops the rest, and these are distinct events.
   */
  collapseId: string;
};

/**
 * `sent`: delivered to the provider. `invalid`: the token will never work again, remove it.
 * `failed`: anything else (provider outage, rate limit, our configuration); the token stays.
 * `environment` is set when an iOS token turned out to belong to the other APNs host.
 */
export type DeliveryResult = { outcome: 'sent' | 'invalid' | 'failed'; environment?: ApnsEnvironment };

export interface PushTransport {
  readonly platforms: ReadonlyArray<PushDevice['platform']>;
  send(device: PushDevice, message: PushMessage): Promise<DeliveryResult>;
  close?(): void;
}

type ApnsKey = { keyId: string; key: KeyObject };
export type ApnsConfig = { teamId: string; bundleId: string; keys: Partial<Record<ApnsEnvironment, ApnsKey>> };
export type FcmConfig = { projectId: string; clientEmail: string; key: KeyObject; tokenUri: string };

const apnsHosts: Record<ApnsEnvironment, string> = { sandbox: 'https://api.sandbox.push.apple.com', production: 'https://api.push.apple.com' };
const requestTimeoutMs = 10_000;

export function decodeBase64(name: string, value: string): string {
  const compact = value.trim();
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(compact)) throw new Error(`${name} must be base64 on one line (base64 -i file | tr -d '\\n').`);
  return Buffer.from(compact, 'base64').toString('utf8');
}

export function privateKey(name: string, pem: string): KeyObject {
  try { return createPrivateKey(pem); } catch { throw new Error(`${name} does not contain a readable private key.`); }
}

/**
 * Reads the push settings from env. Every part is optional: without APNs keys iOS pushes are off,
 * without the FCM service account Android pushes are off. A half-filled setting stops startup.
 */
export function pushConfiguration(env: NodeJS.ProcessEnv = process.env): { apns: ApnsConfig | null; fcm: FcmConfig | null } {
  const value = (name: string) => env[name]?.trim() || undefined;
  const keys: ApnsConfig['keys'] = {};
  for (const [environment, suffix] of [['production', 'PROD'], ['sandbox', 'SANDBOX']] as const) {
    const keyId = value(`APNS_KEY_ID_${suffix}`);
    const encoded = value(`APNS_PRIVATE_KEY_BASE64_${suffix}`);
    if (!keyId && !encoded) continue;
    if (!keyId || !encoded) throw new Error(`Set both APNS_KEY_ID_${suffix} and APNS_PRIVATE_KEY_BASE64_${suffix}, or neither.`);
    if (!/^[A-Z0-9]{10}$/.test(keyId)) throw new Error(`APNS_KEY_ID_${suffix} must be the 10-character Key ID from the Apple Developer portal.`);
    keys[environment] = { keyId, key: privateKey(`APNS_PRIVATE_KEY_BASE64_${suffix}`, decodeBase64(`APNS_PRIVATE_KEY_BASE64_${suffix}`, encoded)) };
  }
  let apns: ApnsConfig | null = null;
  if (keys.production || keys.sandbox) {
    const teamId = value('APNS_TEAM_ID');
    const bundleId = value('APNS_BUNDLE_ID');
    if (!teamId || !/^[A-Z0-9]{10}$/.test(teamId)) throw new Error('APNS_TEAM_ID must be the 10-character Apple Team ID.');
    if (!bundleId || !/^[A-Za-z0-9.-]+$/.test(bundleId)) throw new Error('APNS_BUNDLE_ID must be the iOS bundle id, for example me.jazu.app.');
    apns = { teamId, bundleId, keys };
  }
  let fcm: FcmConfig | null = null;
  const account = value('FCM_SERVICE_ACCOUNT_BASE64');
  if (account) {
    let json: Record<string, unknown>;
    try { json = JSON.parse(decodeBase64('FCM_SERVICE_ACCOUNT_BASE64', account)); } catch (error) {
      throw error instanceof Error && error.message.startsWith('FCM_') ? error : new Error('FCM_SERVICE_ACCOUNT_BASE64 must be the service account JSON file in base64.');
    }
    const { project_id: projectId, client_email: clientEmail, private_key: pem, token_uri: tokenUri = 'https://oauth2.googleapis.com/token' } = json;
    if (typeof projectId !== 'string' || typeof clientEmail !== 'string' || typeof pem !== 'string' || typeof tokenUri !== 'string' || !tokenUri.startsWith('https://')) {
      throw new Error('FCM_SERVICE_ACCOUNT_BASE64 is missing project_id, client_email or private_key.');
    }
    fcm = { projectId, clientEmail, key: privateKey('FCM_SERVICE_ACCOUNT_BASE64', pem), tokenUri };
  }
  return { apns, fcm };
}

const base64url = (value: Buffer | string) => Buffer.from(value).toString('base64url');

export function jwt(header: Record<string, unknown>, claims: Record<string, unknown>, key: KeyObject, algorithm: 'ES256' | 'RS256') {
  const input = `${base64url(JSON.stringify(header))}.${base64url(JSON.stringify(claims))}`;
  const signature = algorithm === 'ES256'
    ? sign('sha256', Buffer.from(input), { key, dsaEncoding: 'ieee-p1363' })
    : sign('sha256', Buffer.from(input), key);
  return `${input}.${base64url(signature)}`;
}

/** APNs with a .p8 key. One HTTP/2 connection per host, reopened when it closes. */
export class ApnsTransport implements PushTransport {
  readonly platforms = ['ios'] as const;
  private readonly sessions = new Map<ApnsEnvironment, ClientHttp2Session>();
  // Apple accepts a provider token for an hour and refuses one refreshed more often than every 20 minutes.
  private readonly tokens = new Map<ApnsEnvironment, { value: string; issuedAt: number }>();

  constructor(private readonly config: ApnsConfig) {}

  async send(device: PushDevice, message: PushMessage): Promise<DeliveryResult> {
    const first = device.apnsEnvironment ?? 'production';
    const result = await this.attempt(first, device.token, message);
    if (result !== 'bad-token') return { outcome: result };
    // A Release build run from Xcode gets a sandbox token, TestFlight a production one: try the other host once.
    const other: ApnsEnvironment = first === 'production' ? 'sandbox' : 'production';
    if (!this.config.keys[other]) return { outcome: 'invalid' };
    const retry = await this.attempt(other, device.token, message);
    if (retry === 'sent') return { outcome: 'sent', environment: other };
    return { outcome: retry === 'bad-token' ? 'invalid' : retry };
  }

  close() { for (const session of this.sessions.values()) session.close(); this.sessions.clear(); }

  private providerToken(environment: ApnsEnvironment, key: ApnsKey) {
    const now = Math.floor(Date.now() / 1000);
    const cached = this.tokens.get(environment);
    if (cached && now - cached.issuedAt < 40 * 60) return cached.value;
    const value = jwt({ alg: 'ES256', kid: key.keyId }, { iss: this.config.teamId, iat: now }, key.key, 'ES256');
    this.tokens.set(environment, { value, issuedAt: now });
    return value;
  }

  private session(environment: ApnsEnvironment) {
    const existing = this.sessions.get(environment);
    if (existing && !existing.closed && !existing.destroyed) return existing;
    const session = connect(apnsHosts[environment]);
    session.on('error', () => this.sessions.delete(environment));
    session.on('goaway', () => this.sessions.delete(environment));
    session.on('close', () => this.sessions.delete(environment));
    session.unref();
    this.sessions.set(environment, session);
    return session;
  }

  private attempt(environment: ApnsEnvironment, token: string, message: PushMessage): Promise<'sent' | 'invalid' | 'failed' | 'bad-token'> {
    const key = this.config.keys[environment];
    if (!key) return Promise.resolve('failed');
    const body = JSON.stringify(message.apns);
    return new Promise(resolve => {
      let request;
      try {
        request = this.session(environment).request({
          [constants.HTTP2_HEADER_METHOD]: 'POST',
          [constants.HTTP2_HEADER_PATH]: `/3/device/${token}`,
          authorization: `bearer ${this.providerToken(environment, key)}`,
          'apns-topic': this.config.bundleId,
          'apns-push-type': 'alert',
          'apns-priority': '10',
          'apns-expiration': String(Math.floor(Date.now() / 1000) + 24 * 60 * 60),
          'apns-collapse-id': message.collapseId,
          'content-type': 'application/json',
        });
      } catch { resolve('failed'); return; }
      let status = 0;
      let text = '';
      request.setEncoding('utf8');
      request.setTimeout(requestTimeoutMs, () => { request.close(); resolve('failed'); });
      request.on('response', headers => { status = Number(headers[constants.HTTP2_HEADER_STATUS]); });
      request.on('data', chunk => { text += chunk; });
      request.on('error', () => resolve('failed'));
      request.on('end', () => {
        if (status === 200) { resolve('sent'); return; }
        let reason = '';
        // Apple's reason names (BadDeviceToken, TooManyRequests, ...); anything else in the body is never logged.
        try { const value = JSON.parse(text).reason; if (typeof value === 'string' && /^[A-Za-z]{1,40}$/.test(value)) reason = value; } catch { /* no body */ }
        if (status === 410 || reason === 'Unregistered' || reason === 'DeviceTokenNotForTopic') { resolve('invalid'); return; }
        if (reason === 'BadDeviceToken') { resolve('bad-token'); return; }
        if (reason === 'ExpiredProviderToken' || reason === 'InvalidProviderToken') this.tokens.delete(environment);
        console.warn(`APNs push failed: ${status} ${reason || 'no reason'}`);
        resolve('failed');
      });
      request.end(body);
    });
  }
}

/** FCM HTTP v1, authorized by an OAuth token signed with the service account key. */
export class FcmTransport implements PushTransport {
  readonly platforms = ['android'] as const;
  private accessToken: { value: string; expiresAt: number } | null = null;

  constructor(private readonly config: FcmConfig, private readonly http: typeof fetch = fetch) {}

  async send(device: PushDevice, message: PushMessage): Promise<DeliveryResult> {
    let token: string;
    try { token = await this.token(); } catch {
      console.warn('FCM push failed: could not get an access token');
      return { outcome: 'failed' };
    }
    let response: Response;
    try {
      response = await this.http(`https://fcm.googleapis.com/v1/projects/${encodeURIComponent(this.config.projectId)}/messages:send`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ message: { token: device.token, data: message.data,
          android: { priority: 'HIGH', ttl: '86400s' } } }),
        signal: AbortSignal.timeout(requestTimeoutMs),
      });
    } catch { return { outcome: 'failed' }; }
    if (response.ok) return { outcome: 'sent' };
    const body = await response.json().catch(() => ({})) as { error?: { status?: string; details?: Array<{ errorCode?: string }> } };
    // Google's error enums (UNREGISTERED, QUOTA_EXCEEDED, ...); anything else in the body is never logged.
    const reasons = [body.error?.status, ...(body.error?.details ?? []).map(detail => detail.errorCode)]
      .filter((reason): reason is string => typeof reason === 'string' && /^[A-Z_]{1,40}$/.test(reason));
    if (response.status === 404 || reasons.includes('UNREGISTERED') || reasons.includes('SENDER_ID_MISMATCH')) return { outcome: 'invalid' };
    if (response.status === 401) this.accessToken = null;
    console.warn(`FCM push failed: ${response.status} ${reasons.join(',') || 'no reason'}`);
    return { outcome: 'failed' };
  }

  private async token() {
    const now = Math.floor(Date.now() / 1000);
    if (this.accessToken && this.accessToken.expiresAt - 60 > now) return this.accessToken.value;
    const assertion = jwt({ alg: 'RS256', typ: 'JWT' }, {
      iss: this.config.clientEmail, scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: this.config.tokenUri, iat: now, exp: now + 3600,
    }, this.config.key, 'RS256');
    const response = await this.http(this.config.tokenUri, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }).toString(),
      signal: AbortSignal.timeout(requestTimeoutMs),
    });
    if (!response.ok) throw new Error(`token ${response.status}`);
    const json = await response.json() as { access_token?: string; expires_in?: number };
    if (!json.access_token) throw new Error('token missing');
    this.accessToken = { value: json.access_token, expiresAt: now + (json.expires_in ?? 3600) };
    return json.access_token;
  }
}

/** The transports the env configures; empty when push is not set up (local runs, tests). */
export function transportsFromEnv(): PushTransport[] {
  const { apns, fcm } = pushConfiguration();
  return [...(apns ? [new ApnsTransport(apns)] : []), ...(fcm ? [new FcmTransport(fcm)] : [])];
}
