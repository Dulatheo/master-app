'use strict';
(function (root) {
  function format(value) {
    let digits = value.replace(/\D/g, '').slice(0, 15);
    if (!digits) return value.startsWith('+') ? '+' : '';
    if (!value.startsWith('+')) {
      if (digits.length === 11 && /^[78]/.test(digits)) digits = digits.slice(1);
      digits = '7' + digits.slice(0, 10);
    }
    if (!digits.startsWith('7') || digits.length > 11) return '+' + digits;
    let result = '+7';
    [...digits.slice(1)].forEach((digit, index) => {
      if (index === 0) result += ' (';
      if (index === 3) result += ') ';
      if (index === 6 || index === 8) result += ' - ';
      result += digit;
    });
    return result;
  }
  function attach(input) {
    input.addEventListener('beforeinput', event => {
      const cursor = input.selectionStart;
      if (event.inputType !== 'deleteContentBackward' || cursor !== input.selectionEnd || !cursor || /\d/.test(input.value[cursor - 1])) return;
      let start = cursor - 1;
      while (start > 0 && !/\d/.test(input.value[start])) start--;
      event.preventDefault();
      input.setRangeText('', start, cursor, 'start');
      input.dispatchEvent(new Event('input', { bubbles: true }));
    });
    input.addEventListener('input', () => {
      const original = input.value;
      const position = input.selectionStart ?? original.length;
      let count = original.slice(0, position).replace(/\D/g, '').length;
      if (!original.startsWith('+') && /\d/.test(original) && original.replace(/\D/g, '').length !== 11) count++;
      input.value = format(original);
      let cursor = Math.min(position, input.value.length);
      if (count) {
        cursor = input.value.length;
        for (let i = 0, seen = 0; i < input.value.length; i++) {
          if (/\d/.test(input.value[i]) && ++seen === count) { cursor = i + 1; break; }
        }
      }
      input.setSelectionRange(cursor, cursor);
    });
  }
  root.MasterPhoneInput = { format, attach };
  if (typeof module !== 'undefined') module.exports = root.MasterPhoneInput;
})(globalThis);
