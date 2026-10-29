function examples(phone: string, user: any, error: any, rows: any[]) {
  // ruleid: masterapp-log-sensitive-value
  console.log(phone);
  // ruleid: masterapp-log-sensitive-value
  console.warn('Sign-in for', user.phone);
  // ruleid: masterapp-log-sensitive-value
  console.error(`Code ${user.code} sent`);
  // ruleid: masterapp-log-sensitive-value
  console.log('session', user.sessionToken);
  // ok: masterapp-log-sensitive-value
  console.log('Loaded phone rows:', rows.length);
  // ok: masterapp-log-sensitive-value
  console.error('Request failed:', error.code);
  // ok: masterapp-log-sensitive-value
  console.log(`Sent a code to ${rows.length} numbers`);
}
