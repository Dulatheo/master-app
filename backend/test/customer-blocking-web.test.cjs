const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const vm = require('node:vm');
const { webcrypto } = require('node:crypto');

function browser(known, accessError) {
  const elements = new Map(), requests = [], bodies = [], stored = new Map();
  function element() {
    return { hidden: false, value: '', textContent: '', children: [], classList: { toggle() {} },
      addEventListener(name, handler) { this[name] = handler; }, focus() {},
      attributes: {}, setAttribute(name, value) { this.attributes[name] = value; }, removeAttribute(name) { delete this.attributes[name]; },
      append(...items) { this.children.push(...items); }, replaceChildren(...items) { this.children = items; } };
  }
  const get = id => { if (!elements.has(id)) elements.set(id, element()); return elements.get(id); };
  let blocked = known;
  const context = vm.createContext({
    document: { getElementById: get, createElement: element, querySelectorAll: () => [], querySelector: () => null, addEventListener() {}, hidden: false },
    window: { addEventListener() {}, scrollTo() {} }, location: { pathname: '/book/test', hash: '' },
    history: { pushState() {}, replaceState() {} }, sessionStorage: { getItem: () => null, setItem() {}, removeItem() {} },
    localStorage: { getItem: key => stored.get(key) ?? null, setItem: (key, value) => stored.set(key, value), removeItem: key => stored.delete(key) },
    MasterPhoneInput: { attach() {}, format: value => value }, crypto: webcrypto, URLSearchParams, Intl, Date,
    setInterval: () => 1, clearInterval() {},
    fetch: async (path, options) => {
      requests.push(path); bodies.push(options?.body);
      if (path.endsWith('/client-access') && accessError?.()) return { ok: false, status: 400, json: async () => ({ message: accessError() }) };
      // Mirrors CustomerOriginGuard: every non-GET request must be JSON.
      if (options?.method && !['GET', 'HEAD'].includes(options.method) && options.headers?.['Content-Type'] !== 'application/json')
        return { ok: false, status: 403, json: async () => ({ message: 'Откройте страницу записи и повторите действие.' }) };
      if (path.endsWith('/session') && options?.method === 'DELETE') return { ok: true, json: async () => ({ ok: true }) };
      if (path.endsWith('/request-code')) return { ok: true, json: async () => ({ challengeId: 'test', retryAfterSeconds: 60 }) };
      if (path.endsWith('/session')) return { ok: known, status: known ? 200 : 401, json: async () => ({ phone: '+77000000002' }) };
      if (path.includes('/public/masters/')) return blocked
        ? { ok: false, status: 403, json: async () => ({ message: 'Доступ к странице мастера ограничен.' }) }
        : { ok: true, status: 200, json: async () => ({ name: 'Master', services: [], photos: {}, minDay: '2026-01-01', maxDay: '2026-12-31' }) };
      throw new Error('Unexpected request: ' + path);
    }
  });
  vm.runInContext(readFileSync(require('node:path').join(__dirname, '../../web/booking.js'), 'utf8'), context);
  return { context, get, requests, bodies, block: () => { blocked = true; } };
}
test('known blocked customer sees no master or booking pages', async () => {
  const b = browser(true);
  await new Promise(setImmediate);
  assert.equal(vm.runInContext('accessBlocked', b.context), true);
  assert.equal(b.get('master-name').textContent, 'Tolyq');
  assert.equal(b.get('services-page').hidden, true);
  assert.equal(b.get('profile-page').hidden, true);
  assert.equal(b.get('master-link').disabled, true);
});
test('anonymous browsing remains available; verification checks access before creating a booking', async () => {
  const b = browser(false);
  await new Promise(setImmediate);
  assert.equal(b.get('master-name').textContent, 'Master');
  b.block();
  vm.runInContext("session = { phone: '+77000000002', csrfToken: 'test' }", b.context);
  await assert.rejects(vm.runInContext('submitBooking()', b.context));
  assert.equal(vm.runInContext('accessBlocked', b.context), true);
  assert.equal(b.requests.some(path => path.endsWith('/bookings')), false);
  assert.equal(b.get('master-name').textContent, 'Tolyq');
  assert.equal(b.get('services').children.length, 0);
});
test('booking shows the schedule address and recent-change warning through confirmation', async () => {
  const b = browser(false);
  await new Promise(setImmediate);
  vm.runInContext(`
    profile={name:'Master',autoConfirm:false,services:[{id:'s',name:'Service',minutes:60,priceMinor:100000}],photos:{}};
    selected.clear(); selected.add('s'); selectedStart='2030-01-02T10:00:00+05:00';
    slotLocations={[selectedStart]:{city:'Алматы',address:'Адрес Б',apartment:'2'}};
    changedStarts=[selectedStart]; renderContact(); renderCode();
  `, b.context);
  const text = el => [el.textContent, ...el.children.map(text)].join(' ');
  assert.match(text(b.get('contact-summary')), /Адрес Б/);
  assert.match(text(b.get('contact-summary')), /Изменился адрес приёма/);
  assert.match(text(b.get('code-booking-summary')), /Адрес Б/);
  vm.runInContext('changedStarts=[]; renderContact()', b.context);
  assert.doesNotMatch(text(b.get('contact-summary')), /Изменился адрес приёма/);
});

test('saved name and verified phone render compactly; another number requires a new code', async () => {
  const b = browser(false);
  await new Promise(setImmediate);
  vm.runInContext(`
    session={phone:'+77000000002',csrfToken:'token'};
    $('first-name').value='Алия'; $('phone').value=session.phone;
    saveContact(); $('first-name').value=''; restoreContact(); renderContactIdentity();
  `, b.context);
  assert.equal(b.get('saved-name').textContent, 'Алия');
  assert.equal(b.get('saved-phone').textContent, '+77000000002');
  assert.equal(b.get('saved-contact').hidden, false);
  assert.equal(b.get('name-fields').hidden, true);
  assert.equal(b.get('phone-fields').hidden, true);
  assert.equal(b.get('contact-next').textContent, 'Записаться');
  await b.get('change-phone').onclick();
  assert.equal(vm.runInContext('session', b.context), null);
  assert.equal(b.get('saved-contact').hidden, true);
  assert.equal(b.get('name-fields').hidden, false);
  assert.equal(b.get('phone-fields').hidden, false);
  assert.equal(b.get('contact-next').textContent, 'Далее');
  // Even entering the old phone again must not reuse its former session.
  b.get('first-name').value = 'Алия'; b.get('phone').value = '+77000000002';
  await b.get('contact-form').submit({ preventDefault() {} });
  assert.ok(b.requests.includes('/v1/customer/auth/request-code'));
  assert.equal(b.get('code-form').hidden, false);
});

test('saved contact is not restored for another authenticated phone', async () => {
  const b = browser(false);
  await new Promise(setImmediate);
  vm.runInContext(`
    session={phone:'+77000000002'}; $('phone').value=session.phone; $('first-name').value='Алия'; saveContact();
    session={phone:'+77000000003'}; $('first-name').value=''; restoreContact();
  `, b.context);
  assert.equal(b.get('first-name').value, '');
});

test('profanity in the name or comment is reported on the contact step before any code is sent', async () => {
  const b = browser(false, () => 'name: Уберите нецензурные слова.; note: Уберите нецензурные слова.');
  await new Promise(setImmediate);
  b.get('first-name').value = 'Имя'; b.get('note').value = 'Комментарий'; b.get('phone').value = '+77000000002';
  await b.get('contact-form').submit({ preventDefault() {} });
  const sent = JSON.parse(b.bodies[b.requests.findIndex(path => path.endsWith('/client-access'))]);
  assert.deepEqual(sent, { phone: '+77000000002', name: 'Имя', note: 'Комментарий' });
  assert.equal(b.requests.includes('/v1/customer/auth/request-code'), false);
  assert.equal(b.get('notice').textContent, 'Имя, Комментарий: Уберите нецензурные слова.');
  assert.equal(b.get('first-name').attributes['aria-invalid'], 'true');
  assert.equal(b.get('note').attributes['aria-invalid'], 'true');
  b.get('note').input();
  assert.equal(b.get('note').attributes['aria-invalid'], undefined);
  // A verified customer's booking refused for profanity keeps the chosen time and stays on the contact step.
  vm.runInContext("selectedStart='2030-01-02T10:00:00+05:00'; step='code'", b.context);
  await vm.runInContext("recover(Object.assign(new Error('note: Уберите нецензурные слова.'), { status: 400 }))", b.context);
  assert.equal(vm.runInContext('step', b.context), 'contact');
  assert.equal(vm.runInContext('selectedStart', b.context), '2030-01-02T10:00:00+05:00');
  assert.equal(b.get('notice').textContent, 'Комментарий: Уберите нецензурные слова.');
});

test('a verified customer whose saved name is rejected can edit it without changing the phone', async () => {
  let rejected = 'name: Уберите нецензурные слова.';
  const b = browser(false, () => rejected);
  await new Promise(setImmediate);
  vm.runInContext(`
    session={phone:'+77000000002',csrfToken:'token'}; $('first-name').value='Сука'; $('phone').value=session.phone;
    renderContactIdentity();
  `, b.context);
  assert.equal(b.get('name-fields').hidden, true);
  await b.get('contact-form').submit({ preventDefault() {} });
  assert.equal(b.get('name-fields').hidden, false);
  assert.equal(b.get('first-name').attributes['aria-invalid'], 'true');
  assert.equal(b.get('phone-fields').hidden, true);
  assert.notEqual(vm.runInContext('session', b.context), null);
  assert.equal(b.get('contact-next').textContent, 'Записаться');
  // Once the server accepts the corrected name, the verified contact is compact again.
  rejected = null; b.get('first-name').value = 'Алия';
  await b.get('contact-form').submit({ preventDefault() {} });
  assert.equal(vm.runInContext('editingName', b.context), false);
  vm.runInContext('renderContactIdentity()', b.context);
  assert.equal(b.get('name-fields').hidden, true);
  assert.equal(b.get('saved-name').textContent, 'Алия');
});
