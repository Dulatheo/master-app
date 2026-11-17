import { BadRequestException } from '@nestjs/common';
import { X509Certificate, verify } from 'node:crypto';
import { z } from 'zod';

/**
 * Data the App Store signs: StoreKit 2 transactions and renewal info, and App Store Server Notifications V2.
 * Each is a JWS (ES256) whose `x5c` header carries Apple's chain: the signing certificate, Apple's WWDR
 * intermediate and Apple Root CA - G3. The chain must end at the root kept here, so nothing but Apple can
 * sign what grants Premium. No network call and no secret are needed.
 */

/** Apple Root CA - G3 (DER, base64), from https://www.apple.com/certificateauthority/.
 *  SHA-256 63:34:3A:BF:B8:9A:6A:03:EB:B5:7E:9B:3F:5F:A7:BE:7C:4F:5C:75:6F:30:17:B3:A8:C4:88:C3:65:3E:91:79. */
const appleRootG3 = 'MIICQzCCAcmgAwIBAgIILcX8iNLFS5UwCgYIKoZIzj0EAwMwZzEbMBkGA1UEAwwSQXBwbGUgUm9vdCBDQSAtIEczMSYwJAYDVQQL'
  + 'DB1BcHBsZSBDZXJ0aWZpY2F0aW9uIEF1dGhvcml0eTETMBEGA1UECgwKQXBwbGUgSW5jLjELMAkGA1UEBhMCVVMwHhcNMTQwNDMw'
  + 'MTgxOTA2WhcNMzkwNDMwMTgxOTA2WjBnMRswGQYDVQQDDBJBcHBsZSBSb290IENBIC0gRzMxJjAkBgNVBAsMHUFwcGxlIENlcnRp'
  + 'ZmljYXRpb24gQXV0aG9yaXR5MRMwEQYDVQQKDApBcHBsZSBJbmMuMQswCQYDVQQGEwJVUzB2MBAGByqGSM49AgEGBSuBBAAiA2IA'
  + 'BJjpLz1AcqTtkyJygRMc3RCV8cWjTnHcFBbZDuWmBSp3ZHtfTjjTuxxEtX/1H7YyYl3J6YRbTzBPEVoA/VhYDKX1DyxNB0cTddqX'
  + 'l5dvMVztK517IDvYuVTZXpmkOlEKMaNCMEAwHQYDVR0OBBYEFLuw3qFYM4iapIqZ3r6966/ayySrMA8GA1UdEwEB/wQFMAMBAf8w'
  + 'DgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMDA2gAMGUCMQCD6cHEFl4aXTQY2e3v9GwOAEZLuN+yRhHFD/3meoyhpmvOwgPUnPWT'
  + 'xnS4at+qIxUCMG1mihDK1A3UT82NQz60imOlM27jbdoXt2QfyFMm+YhidDkLF1vLUagM6BgD56KyKA==';
export const appleRootCertificates = [Buffer.from(appleRootG3, 'base64')];

/** The app's bundle and its two auto-renewable subscriptions (App Store Connect, one group). */
export const appleBundleId = 'me.jazu.app';
export const appleProductIds = ['me.jazu.app.premium.monthly', 'me.jazu.app.premium.yearly'] as const;

/** DER of the marker extensions Apple puts on its App Store signing certificate and WWDR intermediate. */
const leafMarker = Buffer.from('060a2a864886f76364060b01', 'hex'); // OID 1.2.840.113635.100.6.11.1
const intermediateMarker = Buffer.from('060a2a864886f76364060201', 'hex'); // OID 1.2.840.113635.100.6.2.1

const invalid = () => new BadRequestException('Не удалось проверить покупку в App Store.');

const millis = z.number().int().nonnegative().transform(value => new Date(value));

/** A StoreKit 2 transaction (JWSTransactionDecodedPayload), the fields Premium needs. */
export const appleTransactionSchema = z.object({
  bundleId: z.string(),
  environment: z.enum(['Production', 'Sandbox', 'Xcode', 'LocalTesting']),
  productId: z.string().max(200),
  type: z.string(),
  transactionId: z.string().min(1).max(64),
  originalTransactionId: z.string().min(1).max(64),
  purchaseDate: millis,
  originalPurchaseDate: millis,
  expiresDate: millis.optional(),
  revocationDate: millis.optional(),
  /** The app's account token: the master's id, set on purchase. */
  appAccountToken: z.string().uuid().transform(id => id.toLowerCase()).optional(),
  /** 1: an introductory offer (the free month); its kind is in offerDiscountType. */
  offerType: z.number().int().optional(),
  offerDiscountType: z.string().optional(),
  signedDate: millis,
}).passthrough();
export type AppleTransaction = z.infer<typeof appleTransactionSchema>;

/** Renewal info (JWSRenewalInfoDecodedPayload): whether the subscription renews. */
export const appleRenewalSchema = z.object({
  originalTransactionId: z.string().min(1).max(64),
  autoRenewStatus: z.number().int(),
  signedDate: millis,
}).passthrough();
export type AppleRenewal = z.infer<typeof appleRenewalSchema>;

/** App Store Server Notification V2 (responseBodyV2DecodedPayload). */
export const appleNotificationSchema = z.object({
  notificationType: z.string().max(64),
  subtype: z.string().max(64).optional(),
  notificationUUID: z.string().max(64),
  data: z.object({
    bundleId: z.string(),
    environment: z.enum(['Production', 'Sandbox', 'Xcode', 'LocalTesting']),
    signedTransactionInfo: z.string().max(16_384).optional(),
    signedRenewalInfo: z.string().max(16_384).optional(),
  }).passthrough().optional(),
  signedDate: millis,
}).passthrough();

const headerSchema = z.object({ alg: z.literal('ES256'), x5c: z.array(z.string().max(8_192)).length(3) }).passthrough();

function json(part: string): unknown {
  try { return JSON.parse(Buffer.from(part, 'base64url').toString('utf8')); } catch { throw invalid(); }
}

const signedSchema = z.object({ signedDate: z.number().int().nonnegative() }).passthrough();

/**
 * Checks a JWS the App Store signed and returns its payload: the chain leads from a certificate carrying
 * Apple's App Store marker, through Apple's WWDR intermediate, to one of [roots], and the signature is the
 * leaf's. Every certificate must be valid [at], by default when Apple signed the payload (its `signedDate`),
 * as Apple's own library checks offline: a purchase signed a year ago still counts after its certificate
 * expires. Anything else is refused.
 */
export function verifyAppleJws(jws: string, roots: Buffer[] = appleRootCertificates, at?: Date): unknown {
  const parts = jws.split('.');
  if (parts.length !== 3 || parts.some(part => !/^[A-Za-z0-9_-]+$/.test(part))) throw invalid();
  const header = headerSchema.safeParse(json(parts[0]!));
  if (!header.success) throw invalid();
  let chain: X509Certificate[];
  try { chain = header.data.x5c.map(der => new X509Certificate(Buffer.from(der, 'base64'))); } catch { throw invalid(); }
  const [leaf, intermediate, root] = chain as [X509Certificate, X509Certificate, X509Certificate];
  // The last certificate must be a root kept here, byte for byte.
  if (!roots.some(trusted => trusted.equals(root.raw))) throw invalid();
  if (!leaf.verify(intermediate.publicKey) || !intermediate.verify(root.publicKey) || !leaf.checkIssued(intermediate) || !intermediate.checkIssued(root)) throw invalid();
  if (!intermediate.ca || !leaf.raw.includes(leafMarker) || !intermediate.raw.includes(intermediateMarker)) throw invalid();
  // ES256: the signature is r‖s (IEEE P1363), over "header.payload".
  const signature = Buffer.from(parts[2]!, 'base64url');
  if (signature.length !== 64 || !verify('sha256', Buffer.from(`${parts[0]}.${parts[1]}`), { key: leaf.publicKey, dsaEncoding: 'ieee-p1363' }, signature)) throw invalid();
  const payload = signedSchema.safeParse(json(parts[1]!));
  if (!payload.success) throw invalid();
  const when = at ?? new Date(payload.data.signedDate);
  for (const certificate of chain) {
    if (new Date(certificate.validFrom) > when || new Date(certificate.validTo) < when) throw invalid();
  }
  return payload.data;
}

/**
 * Where a purchase may come from. Sandbox counts in production too: App Review and TestFlight buy there, and
 * only accounts this team creates in App Store Connect can. Xcode's local StoreKit testing is not signed by Apple.
 */
export const appleEnvironments = ['Production', 'Sandbox'];

/** A verified transaction for this app's Premium subscription; anything else is refused. */
export function appleTransaction(jws: string, roots?: Buffer[]): AppleTransaction {
  const parsed = appleTransactionSchema.safeParse(verifyAppleJws(jws, roots));
  if (!parsed.success) throw invalid();
  const transaction = parsed.data;
  if (transaction.bundleId !== appleBundleId || !appleEnvironments.includes(transaction.environment)
      || !(appleProductIds as readonly string[]).includes(transaction.productId)
      || transaction.type !== 'Auto-Renewable Subscription' || !transaction.expiresDate) throw invalid();
  return transaction;
}

export function appleRenewal(jws: string, roots?: Buffer[]): AppleRenewal {
  const parsed = appleRenewalSchema.safeParse(verifyAppleJws(jws, roots));
  if (!parsed.success) throw invalid();
  return parsed.data;
}

/** The free month is the introductory offer of type free trial. */
export const isFreeTrial = (transaction: AppleTransaction) => transaction.offerType === 1 && transaction.offerDiscountType === 'FREE_TRIAL';
