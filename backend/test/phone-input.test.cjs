const { test } = require('node:test');
const assert = require('node:assert/strict');
const { format, attach } = require('../../web/phone-input.js');
test('pasted phone numbers are formatted without changing international codes', () => {
  for (const value of ['7771234567', '87771234567', '77771234567', '+7 (777) 123-45-67']) assert.equal(format(value), '+7 (777) 123 - 45 - 67');
  assert.equal(format('+12025550123'), '+12025550123');
  assert.equal(format(''), '');
  assert.equal(format('abc'), '');
  for (const value of ['', '+', '+7', '+7 (777', '+7 (777) 123 - 45 - 67']) assert.equal(format(format(value)), format(value));
});
test('typing, middle edits and separator deletion retain a usable cursor', () => {
  const events = {};
  const input = { value: '', selectionStart: 0, selectionEnd: 0,
    addEventListener: (name, handler) => events[name] = handler,
    setSelectionRange(start, end) { this.selectionStart = start; this.selectionEnd = end; },
    setRangeText(text, start, end) { this.value = this.value.slice(0, start) + text + this.value.slice(end); this.setSelectionRange(start + text.length, start + text.length); },
    dispatchEvent(event) { events[event.type](event); }
  };
  attach(input);
  for (const digit of '7771234567') {
    input.setRangeText(digit, input.selectionStart, input.selectionEnd);
    events.input();
  }
  assert.equal(input.value, '+7 (777) 123 - 45 - 67');
  input.setSelectionRange(14, 14);
  let prevented = false;
  events.beforeinput({ inputType: 'deleteContentBackward', preventDefault() { prevented = true; } });
  assert.equal(prevented, true);
  assert.equal(input.value.replace(/\D/g, ''), '7777124567');
  assert.ok(input.selectionStart < input.value.length);
});
