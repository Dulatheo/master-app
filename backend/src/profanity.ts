import { z } from 'zod';

// Exceptions apply to a whole word only; adding another word never bypasses the filter.
const allowedWords = new Set([
  'употреблять', 'оскорблять', 'истреблять', 'рубля', 'корабля', 'сабля',
  'страхуй', 'страховать', 'хлеб', 'небо', 'тебя', 'себя', 'команда',
  'мандарин', 'мандат', 'сукно', 'сукровица', 'требовать', 'психолог',
  'гребень', 'ребенок', 'колеблется',
  'ербол', 'ерболат', 'ебигей', 'сукачев', 'сукачёв', 'хуснутдинов',
  'хуан', 'мандельштам', 'бляхер', 'дикарев',
]);

const lookalikes: Record<string, string> = {
  a: 'а', b: 'в', c: 'с', e: 'е', h: 'н', k: 'к', m: 'м', o: 'о',
  p: 'р', t: 'т', x: 'х', y: 'у', u: 'и', z: 'з',
  '3': 'з', '0': 'о', '6': 'б', '@': 'а',
};
const normalize = (word: string) => word.replace(/[abcehkmoptxyuz306@]/g, c => lookalikes[c]!);
const collapse = (word: string) => word.replace(/(\p{L})\1+/gu, '$1');

// Anchor ambiguous roots: e.g. "корабля", "колеблется", "мандарин" are ordinary words.
const prefix = '(?:(?:по|на|за|вы|у|от|об|под|раз|рас|с|до|про|пере|при|не)+)?';
const russianRoots = new RegExp(`^(?:${prefix}(?:ху[йеяи]|хй|пизд|епа|еб|бля)|муд(?:[аио]к|ил)|пид[оа]р|г[ао]ндон|шлюх|залуп|дроч)`);
const russianWholeWords = /^(?:сука|суки|манда|манды)$/;
const kazakhRoots = /^(?:қотақ|котак|амш[ыі]қ|амшык|сіг|сік|сиг|сикт)/;
// Explicit transliteration variants also accept mixed scripts. Do not globally
// transliterate Latin text: broad roots such as "sig" would reject "signal".
const kazakhLatinRoots = /^(?:[qkқк][oо0][tт][aа@][qkқк]|[aа@][mм](?:sh|ş|ш)[yıыiіи][qkқк]|[sс][iіи][gгғ](?:[uу]|[iіи][pnпн])|[sс][iіи][kк][tт])/;
const englishRoots = /^(?:fuck|shit|bitch|cunt)/;

function blockedWord(word: string): boolean {
  if (allowedWords.has(word)) return false;
  const normalized = normalize(word);
  if (allowedWords.has(normalized)) return false;
  return [word, collapse(word), normalized, collapse(normalized)].some(candidate =>
    russianRoots.test(candidate) || russianWholeWords.test(candidate) ||
    kazakhRoots.test(candidate) || kazakhLatinRoots.test(candidate) ||
    englishRoots.test(candidate) || candidate === 'dick');
}

export function containsProfanity(text: string): boolean {
  const lower = text.toLowerCase().replace(/ё/g, 'е');
  // Join only runs of individual letters separated by single spaces. Never join prose.
  const spaced = lower.replace(/(?<![\p{L}\p{N}@])[\p{L}@](?: [\p{L}@])+(?![\p{L}\p{N}@])/gu,
    run => run.replace(/ /g, ''));
  // Keep the original tokens as well as variants with masking punctuation removed.
  // Newlines, regular spaces, commas, etc. remain word boundaries.
  return [lower, spaced, spaced.replace(/(?<=[\p{L}\p{N}@])[.*_\-]+(?=[\p{L}\p{N}@])/gu, '')]
    .some(variant => (variant.match(/[\p{L}\p{N}@]+/gu) ?? []).some(blockedWord));
}

export const cleanText = (max: number) => z.string().trim().max(max)
  .refine(value => !containsProfanity(value), 'Уберите нецензурные слова.');
