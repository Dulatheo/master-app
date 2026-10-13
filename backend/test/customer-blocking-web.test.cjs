const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const vm = require('node:vm');
const { webcrypto } = require('node:crypto');

function browser(known) {
  const elements = new Map(), requests = [];
  function element() {
    return { hidden: false, value: '', textContent: '', children: [], classList: { toggle() {} },
      addEventListener() {}, setAttribute() {}, focus() {},
      append(...items) { this.children.push(...items); }, replaceChildren(...items) { this.children = items; } };
  }
  const get = id => { if (!elements.has(id)) elements.set(id, element()); return elements.get(id); };
  let blocked = known;
  const context = vm.createContext({
    document: { getElementById: get, createElement: element, querySelectorAll: () => [], querySelector: () => null, addEventListener() {}, hidden: false },
    window: { addEventListener() {}, scrollTo() {} }, location: { pathname: '/book/test', hash: '' },
    history: { pushState() {}, replaceState() {} }, sessionStorage: { getItem: () => null, setItem() {}, removeItem() {} },
    MasterPhoneInput: { attach() {}, format: value => value }, crypto: webcrypto, URLSearchParams, Intl, Date,
    setInterval: () => 1, clearInterval() {},
    fetch: async path => {
      requests.push(path);
      if (path.endsWith('/session')) return { ok: known, status: known ? 200 : 401, json: async () => ({ phone: '+77000000002' }) };
      if (path.includes('/public/masters/')) return blocked
        ? { ok: false, status: 403, json: async () => ({ message: 'Доступ к странице мастера ограничен.' }) }
        : { ok: true, status: 200, json: async () => ({ name: 'Master', services: [], photos: {}, minDay: '2026-01-01', maxDay: '2026-12-31' }) };
      throw new Error('Unexpected request: ' + path);
    }
  });
  vm.runInContext(readFileSync(require('node:path').join(__dirname, '../../web/booking.js'), 'utf8'), context);
  return { context, get, requests, block: () => { blocked = true; } };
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
