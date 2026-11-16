'use strict';
const $ = id => document.getElementById(id);
MasterPhoneInput.attach($('phone'));
const slug = decodeURIComponent(location.pathname.split('/').filter(Boolean).pop() || '');
const publicPath = `/v1/public/masters/${encodeURIComponent(slug)}`;
const storageKey = `masterapp.booking.${slug}`;
// getRandomValues also works over local Wi-Fi HTTP, unlike randomUUID.
function requestID() {
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 15) | 64; bytes[8] = (bytes[8] & 63) | 128;
  const hex = Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0,8)}-${hex.slice(8,12)}-${hex.slice(12,16)}-${hex.slice(16,20)}-${hex.slice(20)}`;
}
const pages = ['services', 'date', 'time', 'contact', 'code', 'result', 'profile'];
let profile, session, step = 'services', profileReturn = 'services', month, selectedStart, selectedDay, challenge, pending, resumeId, result;
let accessBlocked = false;
// Set when the server rejects the name: the compact verified view must show the field to correct it.
let editingName = false;
let busy = false, generation = 0, statusTimer;
const selected = new Set();
let slotLocations = {}, changedStarts = [];
const money = n => new Intl.NumberFormat('ru-KZ', { style: 'currency', currency: 'KZT', minimumFractionDigits: 0, maximumFractionDigits: 2 }).format(n / 100);
const dateText = (date, options) => new Intl.DateTimeFormat('ru-KZ', { timeZone: 'Asia/Almaty', ...options }).format(new Date(date));
const normalizedPhone = () => { let digits = $('phone').value.replace(/\D/g, ''); if (digits.length === 11 && digits[0] === '8') digits = '7' + digits.slice(1); return '+' + digits; };
const restrictedBooking = 'К сожалению данному мастеру запись ограничена.';
const node = (tag, text, className) => { const el = document.createElement(tag); if (text !== undefined) el.textContent = text; if (className) el.className = className; return el; };
function notify(message, error = false) { $('notice').textContent = message; $('notice').classList.toggle('error', error); $('notice').hidden = false; }
async function api(path, options = {}) {
  const response = await fetch(path, { credentials: 'same-origin', ...options, headers: { ...(options.body ? { 'Content-Type': 'application/json' } : {}), ...(session ? { 'X-CSRF-Token': session.csrfToken } : {}) } });
  const body = await response.json();
  if (!response.ok) {
    if (response.status === 403 && body.message === 'Доступ к странице мастера ограничен.') denyAccess();
    if (response.status === 401 && !path.includes('/auth/')) session = null;
    throw Object.assign(new Error(body.message || 'Не удалось выполнить запрос.'), { status: response.status });
  }
  return body;
}
function denyAccess() {
  accessBlocked = true; profile = null; result = null; pending = null; challenge = null;
  selected.clear(); selectedDay = null; selectedStart = null; resumeId = null; generation++;
  clearInterval(statusTimer);
  try { sessionStorage.removeItem(storageKey); } catch {}
  for (const page of pages) {
    const el = $(page + '-page'); el.hidden = true;
  }
  for (const id of ['services','slots','result-details','profile-avatar','profile-address','profile-title','specialization','contact-summary']) $(id).replaceChildren();
  for (const el of document.querySelectorAll('.selection-summary')) el.replaceChildren();
  $('master-name').textContent = 'Jazu'; $('avatar').replaceChildren();
  $('master-link').disabled = true; $('navigation').hidden = true;
  $('progress').textContent = ''; document.title = 'Jazu';
  notify('Доступ к странице мастера ограничен.', true);
}
function totals() {
  const services = (profile?.services || []).filter(s => selected.has(s.id));
  const price = services.reduce((n,s) => n+s.priceMinor,0);
  const best = bestDiscount(price, selectedDay);
  return { services, minutes: services.reduce((n,s) => n+s.minutes,0), price, off: best.off, discount: best.discount, total: price - best.off };
}
// Promotions running on a visit day ("YYYY-MM-DD"), oldest first, as the server orders them.
const promotionsOn = day => (profile?.promotions || []).filter(p => day && p.startsOn <= day && day <= p.endsOn);
// Discounts never add up: the signed-in client's own or a promotion on the day, whichever takes more off (ties keep the first).
function bestDiscount(price, day) {
  const options = [...(session && profile?.personalDiscount ? [{ ...profile.personalDiscount, source: 'personal' }] : []), ...promotionsOn(day).map(p => ({ ...p, source: 'promotion' }))];
  let best = null, bestOff = 0;
  for (const option of options) { const off = discountMinor(price, option); if (off > bestOff) { best = option; bestOff = off; } }
  return { discount: best, off: bestOff };
}
const todayPromotion = () => promotionsOn(profile?.minDay)[0] || null;
// "Персональная скидка" the master gave this signed-in customer; the server counts it the same way.
function discountMinor(price, discount) {
  if (!discount || price <= 0) return 0;
  const raw = discount.kind === 'percent' ? Math.round(price * discount.value / 100 / 100) * 100 : discount.value;
  return Math.min(price, Math.max(0, raw));
}
const discountLabel = discount => discount.kind === 'percent' ? `${discount.value}%` : money(discount.value);
/** "60 мин · 13 500 ₸" with the full price struck through when discounted. */
function priceLine(minutes, price, off, className) {
  const line = node('span', `${minutes} мин · `, className);
  if (off) { line.append(node('s', money(price), 'old-price'), ' ', node('strong', money(price - off), 'discounted')); }
  else line.append(money(price));
  return line;
}
function persist() {
  if (accessBlocked) return;
  try { sessionStorage.setItem(storageKey, JSON.stringify({ selected: [...selected], selectedDay, selectedStart, challenge, pending, resumeId,
    firstName: $('first-name').value, phone: $('phone').value, note: $('note').value })); } catch { /* Booking still works without browser storage. */ }
}
function restore() {
  try {
    const saved = JSON.parse(sessionStorage.getItem(storageKey) || '{}');
    for (const id of (Array.isArray(saved.selected) ? saved.selected : []).slice(0,20)) if (profile?.services.some(s => s.id === id)) selected.add(id);
    if (typeof saved.selectedDay === 'string' && saved.selectedDay >= profile?.minDay && saved.selectedDay <= profile?.maxDay) selectedDay = saved.selectedDay;
    if (selectedDay && typeof saved.selectedStart === 'string' && Number.isFinite(Date.parse(saved.selectedStart))) selectedStart = saved.selectedStart;
    for (const [field,key,max] of [['first-name','firstName',100],['phone','phone',32],['note','note',4000]]) if (typeof saved[key] === 'string') $(field).value = saved[key].slice(0,max);
    $('phone').value = MasterPhoneInput.format($('phone').value);
    if (saved.challenge?.challengeId && new Date(saved.challenge.expiresAt) > new Date()) challenge = saved.challenge;
    if (typeof saved.resumeId === 'string' && /^[a-f0-9-]{36}$/i.test(saved.resumeId)) resumeId=saved.resumeId;
    if (typeof saved.pending?.requestId === 'string' && typeof saved.pending?.signature === 'string') pending = saved.pending;
  } catch { /* Ignore an outdated or malformed draft. */ }
}
function show(next, replace = false) {
  if (accessBlocked) return;
  if (busy && next !== 'result') return;
  const hash = next === 'result' && result ? `#booking/${result.id}` : `#${next}`;
  if (location.hash !== hash) history[replace ? 'replaceState' : 'pushState'](null, '', hash);
  step = next; clearInterval(statusTimer);
  for (const page of pages) $(`${page}-page`).hidden = page !== next;
  $('navigation').hidden = next === 'services' || next === 'result';
  $('master-link').disabled = !profile || busy;
  $('progress').textContent = ({ date:'1 / 4 · Дата', time:'1 / 4 · Время', contact:'2 / 4 · Контакты', code:'3 / 4 · Подтверждение' })[next] || '';
  if (next === 'date') renderCalendar();
  if (next === 'contact') renderContact();
  if (next === 'code') renderCode();
  if (next === 'result' && result) statusTimer = setInterval(() => { if (!document.hidden && !busy) refreshResult(true); }, 15000);
  document.querySelector(`#${next}-page h1`)?.focus({ preventScroll: true }); window.scrollTo(0,0);
  persist();
}
function renderSummaries() {
  const { services, minutes, price, off } = totals();
  for (const el of document.querySelectorAll('.selection-summary')) el.replaceChildren(node('strong',services.map(s=>s.name).join(' + ')), priceLine(minutes, price, off));
  if (selectedStart && slotLocations[selectedStart]) for (const el of document.querySelectorAll('.selection-summary')) el.append(node('p', fullAddress(slotLocations[selectedStart])));
  $('services-next').hidden = !services.length;
  $('time-next').disabled = !selectedStart || busy;
}
function renderServices() {
  // A promotion running today: a banner, and list prices struck through with the promotion price.
  const promo = todayPromotion();
  $('promotion-banner').hidden = !promo;
  if (promo) $('promotion-banner').replaceChildren(node('strong', `−${discountLabel(promo)} на все услуги до ${dateText(promo.endsOn + 'T12:00:00+05:00', { day: 'numeric', month: 'long' })}`),
    node('span', `${promo.name} · для визитов ${dateText(promo.startsOn + 'T12:00:00+05:00', { day: 'numeric', month: 'long' })} – ${dateText(promo.endsOn + 'T12:00:00+05:00', { day: 'numeric', month: 'long' })}`));
  $('services').replaceChildren(...profile.services.map(service => {
    const button = node('button', undefined, 'service'); button.type = 'button'; button.setAttribute('aria-pressed', String(selected.has(service.id)));
    const info = node('span', undefined, 'service-info'); info.append(node('span',service.name,'service-title'),priceLine(service.minutes, service.priceMinor, promo ? discountMinor(service.priceMinor, promo) : 0, 'service-meta'));
    button.append(info,node('span', selected.has(service.id)?'✓':'+','service-action'));
    button.addEventListener('click', () => {
      if (busy) return;
      if (selected.has(service.id)) { selected.delete(service.id); selectedStart = null; pending = null; renderServices(); renderSummaries(); persist(); return; }
      const current = totals();
      if (current.services.length >= 20 || current.minutes + service.minutes > 720) { notify('Общая длительность визита — до 12 часов, не больше 20 услуг.', true); return; }
      selected.add(service.id); selectedStart = null; pending = null; resumeId = null; renderServices(); renderSummaries(); show('date');
    }); return button;
  }));
  if (!profile.services.length) $('services').append(node('p','Мастер пока не добавил услуги.'));
}
function renderCalendar() {
  month ||= (selectedDay || profile.minDay).slice(0,7);
  const first = new Date(`${month}-01T12:00:00Z`); const year = first.getUTCFullYear(), m = first.getUTCMonth();
  $('month-label').textContent = new Intl.DateTimeFormat('ru', { month:'long',year:'numeric',timeZone:'UTC' }).format(first);
  $('prev-month').disabled = month <= profile.minDay.slice(0,7); $('next-month').disabled = month >= profile.maxDay.slice(0,7);
  const nodes = Array.from({ length:(first.getUTCDay()+6)%7 },()=>node('span'));
  const count = new Date(Date.UTC(year,m+1,0)).getUTCDate();
  for (let d=1;d<=count;d++) {
    const day = `${month}-${String(d).padStart(2,'0')}`; const button = node('button',String(d)); button.type='button';
    button.disabled = day < profile.minDay || day > profile.maxDay; button.classList.toggle('today',day === profile.minDay);
    button.setAttribute('aria-label',dateText(`${day}T12:00:00+05:00`,{day:'numeric',month:'long',year:'numeric'})); button.setAttribute('aria-pressed',String(selectedDay===day));
    button.addEventListener('click',()=>{ selectedDay=day; selectedStart=null; pending=null; show('time'); loadSlots(); }); nodes.push(button);
  }
  $('calendar-days').replaceChildren(...nodes); renderSummaries();
}
async function loadSlots() {
  const current = ++generation;
  $('selected-date').textContent = dateText(`${selectedDay}T12:00:00+05:00`,{weekday:'long',day:'numeric',month:'long'});
  $('slots').replaceChildren(node('p','Ищем свободное время…')); $('time-next').disabled=true;
  try {
    const services = totals().services;
    const data = await api(`${publicPath}/availability?${new URLSearchParams({day:selectedDay,services:services.map(s=>s.id).join(',')})}`);
    if (current !== generation) return;
    slotLocations=data.locations || {}; changedStarts=data.changedStarts || [];
    if (!data.starts.includes(selectedStart)) selectedStart=null;
    $('slots').replaceChildren(...data.starts.map(start=>{
      const button=node('button',dateText(start,{hour:'2-digit',minute:'2-digit'}),'slot');button.type='button';button.setAttribute('aria-pressed',String(selectedStart===start));
      button.addEventListener('click',()=>{ if(busy)return; selectedStart=start;pending=null;for(const el of $('slots').children)el.setAttribute('aria-pressed',String(el===button));renderSummaries();persist(); });return button;
    }));
    if(!data.starts.length){$('slots').append(node('p','На эту дату свободного времени нет. Выберите другой день.'));const other=node('button','Выбрать другую дату','text-button');other.type='button';other.onclick=()=>show('date');$('slots').append(other);}
    renderSummaries();persist();
  }catch(error){ if(accessBlocked||current!==generation)return; selectedStart=null; $('slots').replaceChildren(node('p',error.message));const retry=node('button','Повторить загрузку','text-button');retry.type='button';retry.onclick=loadSlots;$('slots').append(retry); }
}
function renderContact() {
  const {services,minutes,price,off}=totals();
  $('contact-title').textContent=resumeId?'Откройте вашу запись':'Подтвердите запись';
  $('contact-summary').hidden=!!resumeId;
  $('contact-summary').replaceChildren(node('strong', services.map(s=>s.name).join(' + ')),node('p',selectedStart?dateText(selectedStart,{day:'numeric',month:'long',hour:'2-digit',minute:'2-digit'}):''),priceLine(minutes,price,off));
  const {discount}=totals();
  if(off&&discount)$('contact-summary').prepend(node('p',discount.source==='personal'?`Для вас скидка ${discountLabel(discount)}`:`Акция «${discount.name}»: −${discountLabel(discount)}`,'discount-note'));
  $('name-fields').hidden=!!resumeId;$('note-field').hidden=!!resumeId;
  $('first-name').required=!resumeId;
  if(!$('phone').value&&session)$('phone').value=MasterPhoneInput.format(session.phone);
  renderContactIdentity();
  const place = slotLocations[selectedStart];
  if (place) $('contact-summary').append(node('p', 'Место приёма: ' + fullAddress(place)));
  if (changedStarts.includes(selectedStart)) $('contact-summary').append(node('p','Изменился адрес приёма. На выбранную дату мастер принимает по адресу: ' + fullAddress(place) + '. Проверьте адрес перед визитом.','address-warning'));
  $('approval-hint').textContent=resumeId?'':profile?.autoConfirm?'После подтверждения телефона запись будет оформлена автоматически.':'После подтверждения телефона заявка поступит мастеру. Здесь вы сможете увидеть его решение.';
}
const contactStorageKey = 'masterapp.customer.contact';
function saveContact() {
  if (!session || session.phone !== normalizedPhone() || !$('first-name').value.trim()) return;
  try { localStorage.setItem(contactStorageKey, JSON.stringify({ phone: session.phone, name: $('first-name').value.trim() })); } catch {}
}
function restoreContact() {
  try {
    const saved = JSON.parse(localStorage.getItem(contactStorageKey) || '{}');
    if (session && saved.phone === session.phone && typeof saved.name === 'string' && saved.name.trim()) {
      $('first-name').value = saved.name.slice(0, 100);
      $('phone').value = MasterPhoneInput.format(session.phone);
    }
  } catch {}
}
function renderContactIdentity() {
  const verified = session?.phone === normalizedPhone();
  const compact = verified && (!!resumeId || !!$('first-name').value.trim());
  const nameField = !resumeId && (!compact || editingName);
  $('saved-contact').hidden = !compact;
  $('saved-name').textContent = nameField ? '' : $('first-name').value.trim();
  $('saved-phone').textContent = $('phone').value;
  $('phone-fields').hidden = compact;
  $('name-fields').hidden = !nameField;
  $('first-name').required = nameField;
  $('phone').required = !compact;
  $('contact-next').textContent = verified ? (resumeId ? 'Открыть запись' : 'Записаться') : 'Далее';
  renderPhoneHint();
}
$('change-phone').onclick = async () => {
  if (busy) return;
  lock(true);
  let cleared = false;
  try {
    if (session) {
      // CustomerOriginGuard accepts only JSON requests, so the logout needs a body too.
      try { await api('/v1/customer/session', { method: 'DELETE', body: '{}' }); }
      catch (error) { if (error.status !== 401) throw error; }
    }
    session = null; challenge = null; pending = null; editingName = false;
    try { localStorage.removeItem(contactStorageKey); } catch {}
    $('phone').value = ''; $('first-name').value = '';
    $('notice').hidden = true; persist(); renderContactIdentity(); cleared = true;
  } catch (error) { notify(error.message, true); }
  finally { lock(false); }
  // Inputs are disabled while locked, so focus only after unlocking.
  if (cleared) $('phone').focus();
};
function renderPhoneHint(){ const verified=session?.phone===normalizedPhone();$('phone-hint').textContent=verified?'Номер уже подтверждён в этом браузере. Повторный код не нужен.':'Отправим код для подтверждения номера. Для теста: +77000000002.'; }
async function ensureClientAccess(phone) {
  if (!/^\+[1-9]\d{6,14}$/.test(phone)) throw new Error('Введите номер в международном формате, например +77000000002.');
  // The name and comment go along so the server's profanity check runs before a code is sent.
  const text = resumeId ? {} : { name: $('first-name').value.trim(), note: $('note').value.trim() };
  try { await api(`${publicPath}/client-access`, { method: 'POST', body: JSON.stringify({ phone, ...text }) }); }
  catch (error) { if (error.message === restrictedBooking) $('phone-hint').textContent = restrictedBooking; throw error; }
}
async function requestCode() {
  const phone=normalizedPhone();
  if(!/^\+[1-9]\d{6,14}$/.test(phone))throw new Error('Введите номер в международном формате, например +77000000002.');
  const data=await api('/v1/customer/auth/request-code',{method:'POST',body:JSON.stringify({phone})});
  challenge={...data,phone,retryAt:Date.now()+data.retryAfterSeconds*1000};$('code').value='';persist();
}
function renderCode(){
  const summary=$('code-booking-summary'); summary.hidden=!!resumeId;
  summary.replaceChildren();
  if (!resumeId && selectedStart) {
    summary.append(node('strong',dateText(selectedStart,{day:'numeric',month:'long',hour:'2-digit',minute:'2-digit'})));
    if (slotLocations[selectedStart]) summary.append(node('p',fullAddress(slotLocations[selectedStart])));
  }
  $('code-destination').textContent=challenge?`Для номера ${challenge.phone}`:'Подтвердите свой номер телефона.';
  $('verify').textContent=resumeId?'Открыть запись':'Подтвердить и записаться';
  const verified = session?.phone === challenge?.phone;
  $('code-form').hidden=verified;$('retry-save').hidden=!verified;$('resend').hidden=verified;updateResend();
}
function updateResend(){const seconds=Math.max(0,Math.ceil(((challenge?.retryAt||0)-Date.now())/1000));$('resend').disabled=busy||seconds>0;$('resend').textContent=seconds?`Новый код через ${seconds} с`:'Получить новый код';}
setInterval(()=>{if(step==='code')updateResend();},1000);
function lock(value){busy=value;for(const id of ['contact-next','change-phone','verify','retry-save','cancel-yes','refresh-result','back','phone','first-name','note','code'])$(id).disabled=value;$('master-link').disabled=value||!profile;updateResend();}
async function submitBooking() {
  if (!resumeId) await ensureClientAccess(session?.phone || normalizedPhone());
  // Only after the server accepted the name, so a rejected one is never remembered;
  // the verified contact goes back to its compact view.
  editingName = false; saveContact();
  // Signed in now: the profile carries this customer's personal discount, if any.
  profile=await api(publicPath);
  if(resumeId){result=await api(`/v1/customer/bookings/${resumeId}`);resumeId=null;renderResult();show('result',true);return;}
  const {services,minutes,price,off}=totals();
  if(!selectedStart||!services.length)throw new Error('Выберите услугу и время записи.');
  const body={...(profile.workplaces ? {expectedWorkplace:slotLocations[selectedStart] || null} : {}),serviceIds:services.map(s=>s.id),start:selectedStart,name:$('first-name').value.trim(),note:$('note').value.trim(),expectedTotalMinor:price,expectedDiscountMinor:off,expectedMinutes:minutes};
  const signature=JSON.stringify({phone:session.phone,...body});
  if(!pending||pending.signature!==signature)pending={requestId:requestID(),signature};persist();
  const created=await api(`/v1/customer/masters/${encodeURIComponent(slug)}/bookings`,{method:'POST',body:JSON.stringify({...body,requestId:pending.requestId})});
  result={...created,masterName:profile.name,city:profile.city,address:profile.address,apartment:profile.apartment,floor:profile.floor,entrance:profile.entrance,additionalInfo:profile.additionalInfo,note:body.note,...(created.workplace || {}) ,id:created.id};
  pending=null;challenge=null;persist();$('notice').hidden=true;renderResult();show('result',true);
  await refreshResult(true);
}
/** "Стоимость и длительность": what the customer pays, with the full price and the discount when given. */
function costRow(item){
  const price=item.services.reduce((n,s)=>n+s.priceMinor,0),off=item.discountMinor||0,minutes=item.services.reduce((n,s)=>n+s.minutes,0);
  const group=node('div',undefined,'detail'),value=node('dd');
  if(off)value.append(node('s',money(price),'old-price'),' ',node('strong',money(price-off),'discounted'),` · ${minutes} мин`,node('span',`скидка ${money(off)}`,'discount-note'));
  else value.append(`${money(price)} · ${minutes} мин`);
  group.append(node('dt','Стоимость и длительность'),value);return group;
}
function detailsRow(label,value){const group=node('div',undefined,'detail');group.append(node('dt',label),node('dd',value));return group;}
function fullAddress(item){return [item.city,item.address,item.apartment&&`Кв./кабинет ${item.apartment}`,item.floor&&`Этаж ${item.floor}`,item.entrance&&`Подъезд ${item.entrance}`].filter(Boolean).join(', ');}
function renderResult(){
  const pendingStatus=result.status==='pending',cancelled=result.status==='cancelled';
  $('result-title').textContent=cancelled?'Запись отменена':pendingStatus?'Заявка отправлена':'Вы записаны!';
  $('result-icon').textContent=cancelled?'×':pendingStatus?'◷':'✓';
  $('result-description').textContent=cancelled?'Это время снова доступно для записи.':pendingStatus?'Ожидаем подтверждения мастера. Время зарезервировано за вами. Статус обновится на этой странице.':'Мастер ждёт вас в выбранное время. Сохраните ссылку на эту страницу.';
  const list=node('dl');list.append(detailsRow('Мастер',result.masterName),detailsRow('Дата и время',dateText(result.start,{day:'numeric',month:'long',year:'numeric',hour:'2-digit',minute:'2-digit'})+' · UTC+5'),detailsRow('Услуги',result.services.map(s=>s.name).join('\n')),costRow(result));
  if(fullAddress(result))list.append(detailsRow('Адрес',fullAddress(result)));if(result.additionalInfo)list.append(detailsRow('Как найти мастера',result.additionalInfo));if(result.note)list.append(detailsRow('Ваш комментарий',result.note));
  $('result-details').replaceChildren(list);$('cancel-result').hidden=cancelled||new Date(result.start)<=new Date();if(cancelled||new Date(result.start)<=new Date())$('cancel-confirm').hidden=true;
}
async function refreshResult(quiet=false){
  if(!result)return;
  const id=result.id;
  try{const fresh=await api(`/v1/customer/bookings/${id}`);if(result?.id!==id)return;result=fresh;renderResult();if(!quiet)notify('Статус обновлён.');}
  catch(error){if(accessBlocked)return;if(error.status===401){clearInterval(statusTimer);resumeId=id;lock(false);show('contact',true);notify('Подтвердите номер, чтобы открыть запись.');}else if(!quiet)notify(error.message,true);}
}
function renderProfile(){
  // Jazu Premium masters get a page without the Jazu header mark and footer (the legal note still names Jazu).
  const branded=profile.branding!==false;
  $('master-name').textContent=profile.name;document.title=branded?`${profile.name} · Запись · Jazu`:`${profile.name} · Запись`;
  document.querySelector('header .brand').hidden=!branded;document.querySelector('footer').hidden=!branded;
  $('avatar').replaceChildren();$('profile-avatar').replaceChildren();
  if(profile.photos.avatar){for(const id of ['avatar','profile-avatar']){const img=node('img');img.src=`${publicPath}/photos/${profile.photos.avatar.id}`;img.alt=id==='avatar'?'':profile.name;$(id).append(img);}}else $('avatar').textContent=profile.name.split(/\s+/).map(s=>s[0]).slice(0,2).join('');
  $('profile-title').textContent=profile.name;$('specialization').textContent=profile.specialization||'';
  $('profile-address').replaceChildren(node('h2','Места приёма'));
  const places=profile.workplaces || [profile];
  for(const place of places) { $('profile-address').append(node('p',fullAddress(place)||'Уточните адрес у мастера.'));if(place.additionalInfo)$('profile-address').append(node('p',place.additionalInfo)); }
}
const discountChanged='Скидка на этот визит изменилась.';
// The server's profanity message (backend/src/profanity.ts) for each field, as "name: …; note: …".
const profanityMessage='Уберите нецензурные слова.',textFields={name:['first-name','Имя'],note:['note','Комментарий']};
/** Keeps the customer on the contact step with the offending field marked; false for any other error. */
function showProfanity(error){
  if(error.status!==400||!error.message)return false;
  const fields=error.message.split('; ').map(issue=>issue.match(/^(name|note): (.*)$/));
  if(!fields.every(match=>match&&match[2]===profanityMessage))return false;
  if(step!=='contact')show('contact',true);
  for(const [id] of Object.values(textFields))$(id).removeAttribute('aria-invalid');
  for(const match of fields)$(textFields[match[1]][0]).setAttribute('aria-invalid','true');
  if(fields.some(match=>match[1]==='name')){editingName=true;renderContactIdentity();}
  notify(`${fields.map(match=>textFields[match[1]][1]).join(', ')}: ${profanityMessage}`,true);
  $(textFields[fields[0][1]][0]).focus();
  return true;
}
async function recover(error){
  if(showProfanity(error))return;
  // Only the discount moved: show the new price on the confirmation step, keep the time,
  // and send nothing until the customer confirms again (a new request id for the new price).
  if(error.status===409&&error.message?.startsWith(discountChanged)){pending=null;try{profile=await api(publicPath);renderSummaries();renderContact();show('contact',true);notify(error.message,true);}catch(e){notify(e.message,true);}persist();return;}
  if(accessBlocked)return;
  notify(error.message,true);
  if(error.status===409||error.status===400){pending=null;selectedStart=null;challenge=null;try{profile=await api(publicPath);for(const id of selected)if(!profile.services.some(s=>s.id===id))selected.delete(id);renderProfile();renderServices();renderSummaries();show(selected.size?'date':'services',true);}catch(e){notify(e.message,true);show('services',true);}persist();}
  else if(error.status===401){challenge=null;show('contact',true);}
  else if(step==='code'&&session){$('code-form').hidden=true;$('retry-save').hidden=false;}
}
$('contact-form').addEventListener('submit',async e=>{
  e.preventDefault();if(busy)return;
  if(!resumeId&&!$('first-name').value.trim()){notify('Укажите имя.',true);return;}
  lock(true);$('notice').hidden=true;
  const alreadyVerified=session?.phone===normalizedPhone();
  try{persist();if(!resumeId)await ensureClientAccess(normalizedPhone());if(alreadyVerified){await submitBooking();}else{await requestCode();lock(false);show('code');$('code').focus();}}
  catch(error){lock(false);if(alreadyVerified)await recover(error);else if(!showProfanity(error))notify(error.message,true);}finally{lock(false);}
});
$('code-form').addEventListener('submit',async e=>{
  e.preventDefault();if(busy||!challenge)return;lock(true);$('notice').hidden=true;
  let verified=false;
  try{session=await api('/v1/customer/auth/verify',{method:'POST',body:JSON.stringify({challengeId:challenge.challengeId,code:$('code').value})});verified=true;await submitBooking();}
  catch(error){
    lock(false);
    // Verification may have set the cookie even if its response was lost.
    if(!verified&&!error.status){
      try{
        const restored=await api('/v1/customer/session');
        if(restored.phone===challenge?.phone){session=restored;verified=true;lock(true);await submitBooking();return;}
      }catch(retryError){if(verified){lock(false);await recover(retryError);return;}}
    }
    if(!verified)notify(error.message,true);else await recover(error);
  }finally{lock(false);}
});
$('retry-save').onclick=async()=>{if(busy)return;lock(true);try{await submitBooking();}catch(error){lock(false);await recover(error);}finally{lock(false);}};
$('resend').onclick=async()=>{if(busy)return;lock(true);try{await requestCode();notify('Новый тестовый код появился в консоли сервера.');renderCode();}catch(error){notify(error.message,true);}finally{lock(false);}};
$('phone').addEventListener('input',()=>{renderContactIdentity();persist();});
for(const id of ['first-name','note'])$(id).addEventListener('input',()=>{$(id).removeAttribute('aria-invalid');persist();});
$('time-next').onclick=()=>{if(selectedStart){resumeId=null;show('contact');}};
$('services-next').onclick=()=>show('date');
for(const el of document.querySelectorAll('.change-services'))el.onclick=()=>show('services');
$('master-link').onclick=()=>{if(profile&&step!=='profile'){profileReturn=step;show('profile');}};
$('profile-book').onclick=()=>show('services');
$('back').onclick=()=>{const previous={date:'services',time:'date',contact:resumeId?'services':'time',code:'contact',profile:profileReturn};const next=previous[step]||'services';show(next);if(next==='time')loadSlots();};
for(const [id,direction]of [['prev-month',-1],['next-month',1]])$(id).onclick=()=>{const date=new Date(`${month}-01T12:00:00Z`);date.setUTCMonth(date.getUTCMonth()+direction);month=date.toISOString().slice(0,7);renderCalendar();};
$('refresh-result').onclick=()=>refreshResult();
$('cancel-result').onclick=()=>{$('cancel-confirm').hidden=false;$('cancel-yes').focus();};
$('cancel-no').onclick=()=>{$('cancel-confirm').hidden=true;};
$('cancel-yes').onclick=async()=>{if(busy||!result)return;lock(true);try{await api(`/v1/customer/bookings/${result.id}/cancel`,{method:'PUT',body:'{}'});await refreshResult();}catch(error){notify(error.message,true);}finally{lock(false);}};
$('book-again').onclick=()=>{$('cancel-confirm').hidden=true;if(!profile){notify('Мастер временно закрыл онлайн-запись.',true);return;}selected.clear();selectedStart=null;selectedDay=null;pending=null;challenge=null;resumeId=null;result=null;$('note').value='';$('notice').hidden=true;renderServices();renderSummaries();show('services');};
async function route(){
  if(accessBlocked)return;
  if(busy)return;
  const id=location.hash.match(/^#booking\/([a-f0-9-]{36})$/i)?.[1];
  if(id){try{result=await api(`/v1/customer/bookings/${id}`);renderResult();show('result',true);}catch(error){if(error.status===401){resumeId=id;show('contact',true);}else{notify(error.message,true);show('services',true);}}return;}
  if(!profile&&!resumeId){show('services',true);return;}
  const requested=location.hash.slice(1);
  let next=pages.includes(requested)?requested:'services';
  if(['date','time','contact','code'].includes(next)&&!selected.size&&!resumeId)next='services';
  if(['time','contact','code'].includes(next)&&!selectedDay&&!resumeId)next='date';
  if(['contact','code'].includes(next)&&!selectedStart&&!resumeId)next='time';
  if(next==='code'&&!challenge)next='contact';if(next==='result')next='services';
  if (['contact','code'].includes(next) && selectedDay && !resumeId) await loadSlots();
  show(next,true);if(next==='time')await loadSlots();
}
window.addEventListener('popstate',()=>route());
async function initialize(){
  // Restore first: this also migrates older browser cookies to the public API path.
  const [sessionResult]=await Promise.allSettled([api('/v1/customer/session')]);
  const [profileResult]=await Promise.allSettled([api(publicPath)]);
  if(accessBlocked)return;
  if(profileResult.status==='fulfilled'){profile=profileResult.value;renderProfile();}else{$('master-name').textContent='Jazu';$('services').textContent=profileResult.reason.message;$('master-link').disabled=true;}
  if(sessionResult.status==='fulfilled')session=sessionResult.value;
  restore();if(!challenge)restoreContact();if(profile){renderServices();renderSummaries();}await route();
}
initialize();

async function checkAccess() {
  if (!session || accessBlocked || document.hidden) return;
  try { await api(publicPath); } catch { /* api clears the screen on a block response. */ }
}
setInterval(checkAccess, 15000);
document.addEventListener('visibilitychange', checkAccess);
window.addEventListener('pageshow', checkAccess);
