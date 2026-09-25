import 'dotenv/config';
import { hostname, networkInterfaces } from 'node:os';
// Explicit, per-run opt-in. Does not change .env or the normal loopback launch.
process.env.HOST = '0.0.0.0';
process.env.DEV_ALLOW_LAN = 'true';
const { configuration, isPrivateIPv4 } = await import('../dist/src/config.js');
configuration(); // Production and disabled test-auth configurations must still fail.
const addresses = Object.values(networkInterfaces()).flat().filter(item => item && !item.internal && isPrivateIPv4(item.address)).map(item => item.address);
if (!addresses.length) throw new Error('No private Wi-Fi/LAN address found. Connect your Mac and iPhone to the same Wi-Fi.');
const port = configuration().port;
const localName = hostname().replace(/\.local$/i, '') + '.local';
console.log(`Device testing on your trusted local network. Test codes are in the separate npm run auth:start terminal.`);
console.log(`MASTERAPP_API_URL=http://${localName}:${port}/v1`);
for (const address of new Set(addresses)) console.log(`Wi-Fi IP alternative: http://${address}:${port}/v1`);
console.log(`On iPhone Safari, open http://${localName}:${port}/v1/health first.`);
await import('../dist/src/main.js');
