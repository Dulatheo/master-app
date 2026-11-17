import { execFileSync } from 'node:child_process';
import { createPrivateKey, KeyObject, sign } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

/**
 * Signs App Store data the way Apple does, with a throwaway chain made by the `openssl` command: a root, an
 * intermediate and a signing certificate carrying Apple's marker extensions. Tests trust [root] in place of
 * Apple Root CA - G3. [markers] false leaves the markers out, as any other certificate would.
 */
export function testAppleSigner(markers = true) {
  const dir = mkdtempSync(join(tmpdir(), 'app-store-'));
  const file = (name: string) => join(dir, name);
  const openssl = (...args: string[]) => execFileSync('openssl', args, { stdio: 'pipe' });
  try {
    for (const name of ['root', 'intermediate', 'leaf']) openssl('ecparam', '-name', 'prime256v1', '-genkey', '-noout', '-out', file(`${name}.key`));
    openssl('req', '-x509', '-new', '-key', file('root.key'), '-subj', '/CN=Test Root', '-days', '2', '-out', file('root.pem'),
      '-addext', 'basicConstraints=critical,CA:true', '-addext', 'keyUsage=critical,keyCertSign,cRLSign');
    const issue = (name: string, issuer: string, extensions: string) => {
      openssl('req', '-new', '-key', file(`${name}.key`), '-subj', `/CN=Test ${name}`, '-out', file(`${name}.csr`));
      writeFileSync(file(`${name}.ext`), extensions);
      openssl('x509', '-req', '-in', file(`${name}.csr`), '-CA', file(`${issuer}.pem`), '-CAkey', file(`${issuer}.key`), '-CAcreateserial',
        '-days', '1', '-extfile', file(`${name}.ext`), '-out', file(`${name}.pem`));
    };
    issue('intermediate', 'root', `basicConstraints=critical,CA:true\nkeyUsage=critical,keyCertSign,cRLSign\n${markers ? '1.2.840.113635.100.6.2.1=DER:05:00\n' : ''}`);
    issue('leaf', 'intermediate', `basicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\n${markers ? '1.2.840.113635.100.6.11.1=DER:05:00\n' : ''}`);
    const der = (name: string) => openssl('x509', '-in', file(`${name}.pem`), '-outform', 'DER');
    const root = der('root');
    const x5c = [der('leaf'), der('intermediate'), root].map(cert => cert.toString('base64'));
    const key: KeyObject = createPrivateKey(readFileSync(file('leaf.key')));
    /** A JWS of [payload]; [chain] replaces the certificates sent in the header. */
    const signJws = (payload: object, chain: string[] = x5c) => {
      const head = Buffer.from(JSON.stringify({ alg: 'ES256', x5c: chain })).toString('base64url');
      const body = Buffer.from(JSON.stringify(payload)).toString('base64url');
      const signature = sign('sha256', Buffer.from(`${head}.${body}`), { key, dsaEncoding: 'ieee-p1363' }).toString('base64url');
      return `${head}.${body}.${signature}`;
    };
    return { root, x5c, sign: signJws };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}
