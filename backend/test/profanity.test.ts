import assert from 'node:assert/strict';
import { test } from 'node:test';
import { cleanText, containsProfanity } from '../src/profanity';
import { bookingSchema, clientSchema, customServiceSchema, profileSchema, serviceSchema } from '../src/schemas';
import { clientDiscountSchema, promotionSchema } from '../src/discounts';
import { workplaceSchema } from '../src/workplaces';

const id = 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
const service = { id, name: 'Маникюр', minutes: 60, priceMinor: 5000 };
const client = { id, name: 'Ерболат', phone: '+77011234567', note: '' };
const workplace = { id, name: 'Салон', city: 'Алматы', address: 'ул. Ребрового 12', apartment: '', floor: '', entrance: '', additionalInfo: '' };
const profile = {
  firstName: 'Ерболат', lastName: 'Сукачев', email: '', dateOfBirth: null,
  city: 'Алматы', address: '', apartment: '', floor: '', entrance: '', additionalInfo: '',
  timezone: 'Asia/Almaty', currency: 'KZT', services: [service],
  hours: { weekdays: [0], start: 600, end: 1200, breakStart: 840, breakEnd: 900 },
};
const promotion = { name: 'Скидка', kind: 'percent', value: 10, startsOn: '2026-10-27', endsOn: '2026-10-28' };
const booking = { requestId: id, client, services: [service], starts: ['2026-10-28T10:00:00+05:00'], note: '', remindClient: false };

test('detects roots, inflections, common languages and masked profanity', () => {
  for (const word of [
    'хуй', 'XYЙ', 'х.у.й', 'х-у-й', 'х_у_й', 'х у й', 'х*й', 'хуууй', 'пиzдец',
    'пизда', 'пиздой', 'ёбаный', 'ёб', 'ебёт', 'ебешь', 'ебучий', 'ебать', 'епать', 'заебал', 'уебок', 'выебал', 'еблан',
    'бляяя', 'мудила', 'мудак', 'мудок', 'пидор', 'пидар', 'гандон', 'гондон', 'шлюха',
    'сука', 'суки', 'залупа', 'манда', 'манды', 'дрочить',
    'fuck', 'FUCKING', 'f.u.c.k', 'shit', 'bitch', 'cunt', 'dick',
    'қотақ', 'котак', 'сігу', 'сікті', 'амшық',
    'xуй', 'хyй', 'пuздец', 'пизд@', 'пи3дец', 'ганд0н', '6ля',
    'Услуга хуй', 'Ербол хуй', 'Маникюр\nбля',
  ]) assert.equal(containsProfanity(word), true, word);
});

test('allows ordinary words, names, services and addresses without merging adjacent words', () => {
  for (const word of [
    'употреблять', 'оскорблять', 'истреблять', 'рубля', 'корабля', 'сабля',
    'страхуй', 'страховать', 'хлеб', 'небо', 'тебя', 'себя', 'команда', 'мандарин',
    'мандат', 'сукно', 'сукровица', 'требовать', 'психолог', 'гребень', 'ребенок',
    'ребёнок', 'колеблется', 'Ербол', 'Ерболат', 'Ебигей', 'Сукачев', 'Сукачёв',
    'Хуснутдинов', 'Хуан', 'Мандельштам', 'Бляхер', 'Дикарев', 'ЕРБОЛАТ ЕБИГЕЙ',
    'Маникюр с покрытием', 'Стрижка + укладка', 'Наращивание ресниц', 'Педикюр',
    'Коррекция бровей', 'ул. Ребрового 12', 'dickens', 'Суконный', 'страхуйте',
    'по ходу', 'корабля нет', 'х у йога', '',
  ]) assert.equal(containsProfanity(word), false, word);
});

test('detects explicit Kazakh Latin and mixed-script variants without transliterating ordinary Latin words', () => {
  for (const word of [
    'qotaq', 'QOTAQ', 'kotak', 'qotaqty', 'qоtақ', 'қotаq', 'kотaк',
    'q.o.t.a.q', 'q-o-t-a-q', 'q o t a q', 'qootaaq', 'q0t@q',
    'amshyq', 'amshyk', 'amşıq', 'аmшyқ', 'sigu', 'sіgу', 'sigip', 'sikti', 'sіktі',
  ]) {
    assert.equal(containsProfanity(word), true, word);
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, false, word);
    assert.equal(clientSchema.safeParse({ ...client, name: word }).success, false, word);
    assert.equal(clientSchema.safeParse({ ...client, note: word }).success, true, word);
    assert.equal(bookingSchema.safeParse({ ...booking, note: word }).success, true, word);
  }
  for (const word of ['Qanat', 'Qairat', 'Qasym', 'Qostanai', 'Aqmaral', 'Almaty', 'signal', 'signature', 'sigma', 'classic']) {
    assert.equal(containsProfanity(word), false, word);
  }
});

test('detects English roots with Cyrillic lookalikes, including masking and repeats', () => {
  for (const word of [
    'fuсk', 'shіt', 'FUСK', 'SHІT', 'fuсking', 'ѕһіt', 'bіtсh', 'вitch', 'сunt', 'dісk', 'ԁick',
    'f.u.с.k', 's-h-і-t', 'f u с k', 'fuuссk', 'shііt', 'shіt услуга',
  ]) {
    assert.equal(containsProfanity(word), true, word);
    const result = serviceSchema.safeParse({ ...service, name: word });
    assert.equal(result.success, false, word);
    if (!result.success) {
      assert.deepEqual(result.error.issues[0]!.path, ['name']);
      assert.equal(result.error.issues[0]!.message, 'Уберите нецензурные слова.');
    }
    assert.equal(clientSchema.safeParse({ ...client, name: word }).success, false, word);
    assert.equal(clientSchema.safeParse({ ...client, note: word }).success, true, word);
    assert.equal(bookingSchema.safeParse({ ...booking, note: word }).success, true, word);
  }
  for (const word of ['dісkens', 'shіne', 'bіtcoin', 'сustom', 'сuticle', 'Маникюр', 'Ерболат', 'Дикарев']) {
    assert.equal(containsProfanity(word), false, word);
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, true, word);
  }
});

test('review regressions: legitimate words survive root and repeated-letter checks', () => {
  for (const word of [
    'shiitake', 'Shiitake', 'SHIITAKE', 'shііtake', 'Маска Shiitake',
    'сигнал', 'сигнала', 'сигнальный', 'сигнализация', 'сигарета', 'сигареты', 'сигаретный',
    'бляха', 'Бляха', 'бляхи', 'бляхе', 'бляху', 'бляхой', 'бляхою', 'бляхам', 'бляхами', 'бляхах',
  ]) {
    assert.equal(containsProfanity(word), false, word);
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, true, word);
    assert.equal(profileSchema.safeParse({ ...profile, additionalInfo: word }).success, true, word);
  }
  // An exception only allows that word, never another word or arbitrary suffixes.
  for (const word of ['shiitake fuck', 'бляха хуй', 'бляяя', 'shiiit', 'shiitakefuck', 'сигу', 'сигип', 'сигемин']) {
    assert.equal(containsProfanity(word), true, word);
  }
});

test('review regressions: whitespace and invisible separators cannot conceal profanity', () => {
  const masked = [
    'х  у  й', 'х\tу\tй', 'х\nу\nй', 'х\u00a0у\u00a0й', 'х\u2003у\u2003й',
    'f  u\tс\nk', 'q\to\tt\ta\tq',
    ...['\u200b', '\u200c', '\u200d', '\u2060', '\ufeff'].flatMap(separator => [
      `х${separator}уй`, `х${separator}у${separator}й`, `sh${separator}іt`,
    ]),
  ];
  for (const word of masked) {
    assert.equal(containsProfanity(word), true, JSON.stringify(word));
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, false, JSON.stringify(word));
    assert.equal(clientSchema.safeParse({ ...client, note: word }).success, true, JSON.stringify(word));
    assert.equal(bookingSchema.safeParse({ ...booking, note: word }).success, true, JSON.stringify(word));
  }
  for (const word of ['Маникюр  с  покрытием', 'Стрижка\tи\tукладка', 'х  у  йога', 'signal\nнет', 'Shiіtake\u200b']) {
    assert.equal(containsProfanity(word), false, JSON.stringify(word));
  }
});

test('allows бляшка and its case forms as exact exceptions only', () => {
  for (const word of [
    'бляшка', 'бляшки', 'бляшке', 'бляшку', 'бляшкой', 'бляшкою', 'бляшек', 'бляшкам', 'бляшками', 'бляшках',
    'Бляшка', 'БЛЯШКА', 'Металлическая бляшка', 'Работа с бляшками',
  ]) {
    assert.equal(containsProfanity(word), false, word);
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, true, word);
    assert.equal(profileSchema.safeParse({ ...profile, additionalInfo: word }).success, true, word);
  }
  for (const word of ['бля', 'бляяя', 'блядь', 'бляшка хуй', 'бляшки fuck', 'бляшкахуй']) {
    assert.equal(containsProfanity(word), true, word);
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, false, word);
  }
});

test('cleanText preserves the input except trimming and keeps maximum length validation', () => {
  assert.equal(cleanText(20).parse('  Ерболат  '), 'Ерболат');
  assert.equal(cleanText(2).safeParse('abc').success, false);
  const result = cleanText(20).safeParse('хуй');
  assert.equal(result.success, false);
  if (!result.success) assert.equal(result.error.issues[0]!.message, 'Уберите нецензурные слова.');
});

test('slash, backslash and pipe masking is checked without joining words across spaces', () => {
  for (const word of ['х/у/й', 'f/u/c/k', 'х\\у\\й', 'f\\u\\c\\k', 'х|у|й', 'f|u|c|k', 'q/o/t/a/q', 'х/.*_у|\\й', 'х/у/йня']) {
    assert.equal(containsProfanity(word), true, word);
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, false, word);
    assert.equal(clientSchema.safeParse({ ...client, note: word }).success, true, word);
    assert.equal(bookingSchema.safeParse({ ...booking, note: word }).success, true, word);
  }
  for (const word of ['Маникюр/педикюр', 'Стрижка | укладка', 'ул. Абая 12/3', 'по / ходу', 'х / у / йога']) {
    assert.equal(containsProfanity(word), false, word);
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, true, word);
  }
});

test('Unicode compatibility normalization is used for comparison only', () => {
  for (const word of ['ｆｕｃｋ', 'ＦＵＣＫ', '𝐟𝐮𝐜𝐤', 'ⓕⓤⓒⓚ', 'ｆuсk', 'ｓｈｉｔ', 'ｑｏｔａｑ', 'ｆ／ｕ／ｃ／ｋ']) {
    assert.equal(containsProfanity(word), true, word);
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, false, word);
    assert.equal(clientSchema.parse({ ...client, note: word }).note, word);
    assert.equal(bookingSchema.parse({ ...booking, note: word }).note, word);
  }
  for (const word of ['Ｍａｎｉｃｕｒｅ', 'ⓜⓐⓢⓢⓐⓖⓔ', 'Ｓｈｉｉｔａｋｅ', 'Студия ①', 'ａｓｓｉｓｔａｎｔ']) {
    assert.equal(containsProfanity(word), false, word);
    assert.equal(cleanText(100).parse(`  ${word}  `), word);
    assert.equal(serviceSchema.parse({ ...service, name: word }).name, word);
  }
});

test('English insult additions preserve ordinary words containing ass', () => {
  for (const word of [
    'ass', 'ASS', 'asses', 'aaassss', 'a.s.s', 'аѕѕ', 'asshole', 'assholes', 'aasshhoollee',
    'аsshоle', 'bastard', 'bastards', 'BАSTАRD', 'bastaaard',
  ]) {
    assert.equal(containsProfanity(word), true, word);
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, false, word);
    assert.equal(clientSchema.safeParse({ ...client, name: word }).success, false, word);
    assert.equal(clientSchema.safeParse({ ...client, note: word }).success, true, word);
  }
  for (const word of [
    'as', 'assistant', 'assistance', 'assignment', 'assessment', 'assembly', 'assassin', 'asset',
    'Assam', 'class', 'classic', 'massage', 'mass', 'password', 'bastion',
  ]) {
    assert.equal(containsProfanity(word), false, word);
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, true, word);
  }
});

test('Kazakh боқ root covers Cyrillic, Latin and mixed-script inflections', () => {
  for (const word of [
    'боқ', 'БОҚ', 'боқтық', 'боқты', 'боқтан', 'боқтай',
    'boq', 'BOQ', 'boqtyq', 'boqty', 'boqtan', 'boqtai', 'бoq', 'bоq', 'boқ', 'бoқтық',
    'b0q', 'b.o.q', 'б о қ', 'boooқ',
  ]) {
    assert.equal(containsProfanity(word), true, word);
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, false, word);
    assert.equal(profileSchema.safeParse({ ...profile, additionalInfo: word }).success, false, word);
    assert.equal(bookingSchema.safeParse({ ...booking, note: word }).success, true, word);
  }
  for (const word of ['бок', 'боковой', 'бокс', 'бокал', 'book', 'books', 'booking', 'bouquet', 'Ботагоз']) {
    assert.equal(containsProfanity(word), false, word);
    assert.equal(serviceSchema.safeParse({ ...service, name: word }).success, true, word);
  }
});

test('service and custom service names reject profanity and still require nonempty names', () => {
  for (const name of ['хуй', '']) {
    assert.equal(serviceSchema.safeParse({ ...service, name }).success, false);
    assert.equal(customServiceSchema.safeParse({ requestId: id, name }).success, false);
  }
  assert.equal(serviceSchema.safeParse(service).success, true);
  assert.equal(customServiceSchema.safeParse({ requestId: id, name: 'Маникюр с покрытием' }).success, true);
});

test('promotion names reject profanity', () => {
  assert.equal(promotionSchema(100).safeParse(promotion).success, true);
  assert.equal(promotionSchema(100).safeParse({ ...promotion, name: 'хуй' }).success, false);
  assert.equal(promotionSchema(100).safeParse({ ...promotion, name: '' }).success, false);
});

test('every specified public profile and workplace field rejects profanity with a field path', () => {
  assert.equal(profileSchema.safeParse(profile).success, true);
  assert.equal(workplaceSchema.safeParse(workplace).success, true);
  for (const [schema, base, fields] of [
    [profileSchema, profile, ['firstName', 'lastName', 'specialization', 'city', 'address', 'additionalInfo']],
    [workplaceSchema, workplace, ['name', 'city', 'address', 'additionalInfo']],
  ] as const) {
    for (const field of fields) {
      const result = schema.safeParse({ ...base, [field]: 'хуй' });
      assert.equal(result.success, false, field);
      if (!result.success) assert.deepEqual(result.error.issues[0]!.path, [field]);
    }
  }
  assert.equal(profileSchema.parse(profile).specialization, null);
  assert.equal(profileSchema.parse(profile).region, '');
  assert.equal(workplaceSchema.parse(workplace).region, '');
  assert.equal(profileSchema.safeParse({ ...profile, firstName: '' }).success, false);
  assert.equal(workplaceSchema.safeParse({ ...workplace, city: '' }).success, false);
  assert.equal(workplaceSchema.safeParse({ ...workplace, address: '' }).success, false);
  // Fields outside the requested scope retain their previous validation.
  assert.equal(profileSchema.safeParse({ ...profile, region: 'хуй', email: 'хуй' }).success, true);
  assert.equal(workplaceSchema.safeParse({ ...workplace, region: 'хуй', apartment: 'хуй' }).success, true);
});

test('master-entered client names are checked, private client and booking notes are accepted', () => {
  assert.equal(clientSchema.safeParse({ ...client, name: 'хуй' }).success, false);
  assert.equal(clientSchema.safeParse({ ...client, note: 'хуй' }).success, true);
  assert.equal(bookingSchema.safeParse({ ...booking, client: { ...client, name: 'хуй' } }).success, false);
  assert.equal(bookingSchema.safeParse({ ...booking, note: 'хуй', client: { ...client, note: 'хуй' } }).success, true);
  assert.equal(clientDiscountSchema(100).safeParse({ kind: 'percent', value: 10, note: 'хуй' }).success, true);
});
