import { BadRequestException, ServiceUnavailableException } from '@nestjs/common';
import { createPublicKey, KeyObject, verify } from 'node:crypto';
import { z } from 'zod';
import { decodeBase64, jwt, privateKey } from './push-delivery';

/**
 * Google Play's side of Premium. The app reports only a purchase token; the server asks the Google Play
 * Developer API what the token stands for and acknowledges it there (Google refunds a purchase left
 * unacknowledged for three days). Real-time developer notifications arrive as Pub/Sub push requests that
 * carry Google's OIDC token. Set up with a service account that has access to the app in Play Console.
 */

/** The app (Play Console) and its one subscription, with a base plan per period. */
export const googlePackageName = 'me.jazu.app';
export const googleProductId = 'premium';
export const googleBasePlans = ['monthly', 'yearly'] as const;

/** What a purchase token stands for, the fields Premium needs. */
export interface GoogleSubscription {
  /** Google's SubscriptionState without the prefix: ACTIVE, CANCELED, IN_GRACE_PERIOD, ON_HOLD, PAUSED, EXPIRED, PENDING, ... */
  state: string;
  acknowledged: boolean;
  basePlanId: string;
  /** End of the current period; null while the payment is pending. */
  expiresAt: Date | null;
  startedAt: Date | null;
  autoRenew: boolean;
  /** The current phase is the free trial offer. */
  inTrial: boolean;
  /** The token this one replaced (a plan change or a resubscription). */
  linkedPurchaseToken: string | null;
  /** The master id the app passed as the obfuscated account id. */
  accountId: string | null;
  /** The order that paid for the current period; every renewal is a new order. */
  orderId: string | null;
}

export interface GooglePlay {
  /** Throws BadRequestException when Google does not know the token or it is not this app's Premium. */
  subscription(token: string): Promise<GoogleSubscription>;
  acknowledge(token: string): Promise<void>;
  /** Whether a Pub/Sub push request carries Google's token for this subscription's audience and account. */
  verifyPush(authorization: string | undefined): Promise<boolean>;
}

export type GooglePlayConfig = {
  clientEmail: string; key: KeyObject; tokenUri: string;
  /** The push subscription's authentication: the audience and the service account Pub/Sub signs as. */
  push: { audience: string; email: string } | null;
};

/** Reads the Google Play settings; null when they are not set (local runs, tests), half-filled stops startup. */
export function googlePlayConfiguration(env: NodeJS.ProcessEnv = process.env): GooglePlayConfig | null {
  const value = (name: string) => env[name]?.trim() || undefined;
  const account = value('GOOGLE_PLAY_SERVICE_ACCOUNT_BASE64');
  const audience = value('GOOGLE_PLAY_PUSH_AUDIENCE');
  const email = value('GOOGLE_PLAY_PUSH_EMAIL');
  if (!account) {
    if (audience || email) throw new Error('GOOGLE_PLAY_PUSH_* need GOOGLE_PLAY_SERVICE_ACCOUNT_BASE64.');
    return null;
  }
  if (!audience !== !email) throw new Error('Set both GOOGLE_PLAY_PUSH_AUDIENCE and GOOGLE_PLAY_PUSH_EMAIL, or neither.');
  let json: Record<string, unknown>;
  try { json = JSON.parse(decodeBase64('GOOGLE_PLAY_SERVICE_ACCOUNT_BASE64', account)); } catch (error) {
    throw error instanceof Error && error.message.startsWith('GOOGLE_') ? error : new Error('GOOGLE_PLAY_SERVICE_ACCOUNT_BASE64 must be the service account JSON file in base64.');
  }
  const { client_email: clientEmail, private_key: pem, token_uri: tokenUri = 'https://oauth2.googleapis.com/token' } = json;
  if (typeof clientEmail !== 'string' || typeof pem !== 'string' || typeof tokenUri !== 'string' || !tokenUri.startsWith('https://')) {
    throw new Error('GOOGLE_PLAY_SERVICE_ACCOUNT_BASE64 is missing client_email or private_key.');
  }
  return { clientEmail, key: privateKey('GOOGLE_PLAY_SERVICE_ACCOUNT_BASE64', pem), tokenUri, push: audience && email ? { audience, email } : null };
}

const time = z.string().refine(value => !Number.isNaN(Date.parse(value))).transform(value => new Date(value));

/** SubscriptionPurchaseV2, the fields Premium needs. */
const purchaseSchema = z.object({
  subscriptionState: z.string().max(64),
  acknowledgementState: z.string().max(64).optional(),
  startTime: time.optional(),
  linkedPurchaseToken: z.string().max(4096).optional(),
  externalAccountIdentifiers: z.object({ obfuscatedExternalAccountId: z.string().max(64).optional() }).passthrough().optional(),
  lineItems: z.array(z.object({
    productId: z.string().max(200),
    expiryTime: time.optional(),
    latestSuccessfulOrderId: z.string().max(200).optional(),
    autoRenewingPlan: z.object({ autoRenewEnabled: z.boolean().optional() }).passthrough().optional(),
    offerDetails: z.object({ basePlanId: z.string().max(200).optional(), offerId: z.string().max(200).optional() }).passthrough().optional(),
    offerPhase: z.object({ freeTrial: z.object({}).passthrough().optional() }).passthrough().optional(),
  }).passthrough()).max(20).default([]),
}).passthrough();

const invalid = () => new BadRequestException('Не удалось проверить покупку в Google Play.');
const unavailable = () => new ServiceUnavailableException('Google Play не отвечает. Попробуйте позже.');

/** Reads Google's answer into a [GoogleSubscription]; anything but this app's Premium is refused. */
export function googleSubscription(answer: unknown): GoogleSubscription {
  const parsed = purchaseSchema.safeParse(answer);
  if (!parsed.success) throw invalid();
  const purchase = parsed.data;
  const item = purchase.lineItems.find(line => line.productId === googleProductId);
  const basePlanId = item?.offerDetails?.basePlanId;
  if (!item || !basePlanId || !(googleBasePlans as readonly string[]).includes(basePlanId)) throw invalid();
  const account = purchase.externalAccountIdentifiers?.obfuscatedExternalAccountId?.toLowerCase();
  return {
    state: purchase.subscriptionState.replace(/^SUBSCRIPTION_STATE_/, ''),
    acknowledged: purchase.acknowledgementState === 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED',
    basePlanId,
    expiresAt: item.expiryTime ?? null,
    startedAt: purchase.startTime ?? null,
    autoRenew: item.autoRenewingPlan?.autoRenewEnabled === true,
    inTrial: item.offerPhase?.freeTrial !== undefined,
    linkedPurchaseToken: purchase.linkedPurchaseToken ?? null,
    accountId: account && z.string().uuid().safeParse(account).success ? account : null,
    orderId: item.latestSuccessfulOrderId || null,
  };
}

const requestTimeoutMs = 10_000;
const api = 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications';
/** Google's OpenID Connect signing keys (JWKS), which sign Pub/Sub's push tokens. */
const googleCerts = 'https://www.googleapis.com/oauth2/v3/certs';
const issuers = ['accounts.google.com', 'https://accounts.google.com'];

const jwkSchema = z.object({ keys: z.array(z.object({ kid: z.string(), kty: z.literal('RSA'), n: z.string(), e: z.string() }).passthrough()).max(20) });
const pushClaimsSchema = z.object({
  iss: z.string(), aud: z.string(), email: z.string(), email_verified: z.boolean(), exp: z.number(), iat: z.number(),
}).passthrough();

/** The Google Play Developer API with a service account, and Pub/Sub push tokens checked against Google's keys. */
export class GooglePlayApi implements GooglePlay {
  private accessToken: { value: string; expiresAt: number } | null = null;
  private certs: { keys: Map<string, KeyObject>; until: number; fetchedAt: number } | null = null;

  constructor(private readonly config: GooglePlayConfig, private readonly http: typeof fetch = fetch, private readonly now: () => number = Date.now) {}

  async subscription(token: string): Promise<GoogleSubscription> {
    const response = await this.call(`${api}/${googlePackageName}/purchases/subscriptionsv2/tokens/${encodeURIComponent(token)}`, 'GET');
    // Google answers 400 for a malformed token and 404/410 for an unknown or long-expired one.
    if ([400, 404, 410].includes(response.status)) throw invalid();
    if (!response.ok) throw this.failed('subscription', response.status);
    return googleSubscription(await response.json().catch(() => null));
  }

  async acknowledge(token: string): Promise<void> {
    const response = await this.call(`${api}/${googlePackageName}/purchases/subscriptions/${googleProductId}/tokens/${encodeURIComponent(token)}:acknowledge`, 'POST', '{}');
    if (!response.ok) throw this.failed('acknowledge', response.status);
  }

  async verifyPush(authorization: string | undefined): Promise<boolean> {
    const push = this.config.push;
    const match = /^Bearer ([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]+)$/.exec(authorization ?? '');
    if (!push || !match) return false;
    const [, head, body, signature] = match as unknown as [string, string, string, string];
    const json = (part: string) => { try { return JSON.parse(Buffer.from(part, 'base64url').toString('utf8')) as unknown; } catch { return null; } };
    const header = z.object({ alg: z.literal('RS256'), kid: z.string().max(200) }).passthrough().safeParse(json(head));
    if (!header.success) return false;
    const key = await this.signingKey(header.data.kid);
    if (!key || !verify('sha256', Buffer.from(`${head}.${body}`), key, Buffer.from(signature, 'base64url'))) return false;
    const claims = pushClaimsSchema.safeParse(json(body));
    if (!claims.success) return false;
    const { iss, aud, email, email_verified: verified, exp, iat } = claims.data;
    const now = this.now() / 1000;
    return issuers.includes(iss) && aud === push.audience && email === push.email && verified && exp > now && iat <= now + 300;
  }

  /** Google's key [kid]; the keys are fetched again when they expire, or once a minute at most for an unknown kid (rotation). */
  private async signingKey(kid: string): Promise<KeyObject | undefined> {
    const now = this.now();
    const known = this.certs?.keys.get(kid);
    if (known && this.certs!.until > now) return known;
    if (this.certs && this.certs.until > now && now - this.certs.fetchedAt < 60_000) return undefined;
    const response = await this.http(googleCerts, { signal: AbortSignal.timeout(requestTimeoutMs) });
    if (!response.ok) throw this.failed('certs', response.status);
    const parsed = jwkSchema.safeParse(await response.json().catch(() => null));
    if (!parsed.success) throw this.failed('certs', response.status);
    const keys = new Map(parsed.data.keys.map(jwk => [jwk.kid, createPublicKey({ key: { kty: 'RSA', n: jwk.n, e: jwk.e }, format: 'jwk' })]));
    const maxAge = Number(/max-age=(\d+)/.exec(response.headers.get('cache-control') ?? '')?.[1] ?? 3600);
    this.certs = { keys, until: now + Math.min(maxAge, 86_400) * 1000, fetchedAt: now };
    return keys.get(kid);
  }

  private async call(url: string, method: 'GET' | 'POST', body?: string) {
    const send = async () => this.http(url, {
      method, body, signal: AbortSignal.timeout(requestTimeoutMs),
      headers: { Authorization: `Bearer ${await this.token()}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
    });
    let response = await send();
    // An access token Google no longer accepts is replaced once.
    if (response.status === 401) { this.accessToken = null; response = await send(); }
    return response;
  }

  private async token() {
    const now = Math.floor(this.now() / 1000);
    if (this.accessToken && this.accessToken.expiresAt - 60 > now) return this.accessToken.value;
    const assertion = jwt({ alg: 'RS256', typ: 'JWT' }, {
      iss: this.config.clientEmail, scope: 'https://www.googleapis.com/auth/androidpublisher',
      aud: this.config.tokenUri, iat: now, exp: now + 3600,
    }, this.config.key, 'RS256');
    const response = await this.http(this.config.tokenUri, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }).toString(),
      signal: AbortSignal.timeout(requestTimeoutMs),
    });
    if (!response.ok) throw this.failed('token', response.status);
    const json = await response.json().catch(() => ({})) as { access_token?: unknown; expires_in?: unknown };
    if (typeof json.access_token !== 'string') throw this.failed('token', response.status);
    this.accessToken = { value: json.access_token, expiresAt: now + (typeof json.expires_in === 'number' ? json.expires_in : 3600) };
    return json.access_token;
  }

  /** Logs the step and status only: Google's bodies may echo the purchase token. */
  private failed(step: string, status: number) {
    console.warn(`Google Play ${step} failed: ${status}`);
    return unavailable();
  }
}

/** The Google Play client the env configures; null when it is not set up. */
export function googlePlayFromEnv(): GooglePlay | null {
  const config = googlePlayConfiguration();
  return config ? new GooglePlayApi(config) : null;
}
