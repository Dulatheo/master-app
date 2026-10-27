import { z } from 'zod';

// Exceptions apply to a whole word only; adding another word never bypasses the filter.
const allowedWords = new Set([
  'употреблять', 'оскорблять', 'истреблять', 'рубля', 'корабля', 'сабля',
  'страхуй', 'страховать', 'хлеб', 'небо', 'тебя', 'себя', 'команда',
  'мандарин', 'мандат', 'сукно', 'сукровица', 'требовать', 'психолог',
  'гребень', 'ребенок', 'колеблется',
  'ербол', 'ерболат', 'ебигей', 'сукачев', 'сукачёв', 'хуснутдинов',
  'хуан', 'мандельштам', 'бляхер', 'дикарев',
  'shiitake',
  'бляха', 'бляхи', 'бляхе', 'бляху', 'бляхой', 'бляхою', 'бляхам', 'бляхами', 'бляхах',
  'бляшка', 'бляшки', 'бляшке', 'бляшку', 'бляшкой', 'бляшкою', 'бляшек', 'бляшкам', 'бляшками', 'бляшках',
]);

const lookalikes: Record<string, string> = {
  a: 'а', b: 'в', c: 'с', e: 'е', h: 'н', k: 'к', m: 'м', o: 'о',
  p: 'р', t: 'т', x: 'х', y: 'у', u: 'и', z: 'з',
  '3': 'з', '0': 'о', '6': 'б', '@': 'а',
};
const normalize = (word: string) => word.replace(/[abcehkmoptxyuz306@]/g, c => lookalikes[c]!);
// English roots need the opposite direction, including Cyrillic і (U+0456).
// Use these variants only for the English dictionary, not Russian/Kazakh roots.
const englishLookalikes: Record<string, string> = {
  а: 'a', в: 'b', с: 'c', ԁ: 'd', е: 'e', һ: 'h', н: 'h', і: 'i',
  ј: 'j', к: 'k', м: 'm', о: 'o', р: 'p', ѕ: 's', т: 't', х: 'x', у: 'y',
};
const normalizeEnglish = (word: string) => word.replace(/[авсԁеһніјкморѕтху]/g, c => englishLookalikes[c]!);
const collapse = (word: string) => word.replace(/(\p{L})\1+/gu, '$1');

// Anchor ambiguous roots: e.g. "корабля", "колеблется", "мандарин" are ordinary words.
const prefix = '(?:(?:по|на|за|вы|у|от|об|под|раз|рас|с|до|про|пере|при|не)+)?';
const russianRoots = new RegExp(`^(?:${prefix}(?:ху[йеяи]|хй|пизд|епа|еб|бля)|муд(?:[аио]к|ил)|пид[оа]р|г[ао]ндон|шлюх|залуп|дроч)`);
const russianWholeWords = /^(?:сука|суки|манда|манды)$/;
// The ambiguous Russian spelling "сиг" requires a known Kazakh suffix (or
// a whole-word match), so "сигнал", "сигарета" and their inflections remain valid.
const kazakhRoots = /^(?:боқ|қотақ|котак|амш[ыі]қ|амшык|сіг|сік|сиг(?=$|у|[иі][пн]|е[мсдт])|сикт)/;
// Explicit transliteration variants also accept mixed scripts. Do not globally
// transliterate Latin text: broad roots such as "sig" would reject "signal".
// For боқ use q/қ, not a broad bok/бок prefix that would block ordinary words.
const kazakhLatinRoots = /^(?:[bб][oо0][qқ]|[qkқк][oо0][tт][aа@][qkқк]|[aа@][mм](?:sh|ş|ш)[yıыiіи][qkқк]|[sс][iіи][gгғ](?:[uу]|[iіи][pnпн])|[sс][iіи][kк][tт])/;
// Common explicit insults; ambiguous ass/dick are checked as whole words below.
// Keep the doubled s optional after repeat collapsing (asshole -> ashole).
const englishRoots = /^(?:fuck|shit|bitch|cunt|as+hole|bastard)/;
const englishWholeWords = /^(?:dick|a+s{2,}(?:e+s+)?)$/;

function blockedWord(word: string): boolean {
  if (allowedWords.has(word)) return false;
  const normalized = normalize(word);
  if (allowedWords.has(normalized)) return false;
  const english = normalizeEnglish(word);
  // Check exact exceptions before collapsing repeats: shiitake is not shitake.
  if (allowedWords.has(english)) return false;
  return [english, collapse(english)].some(candidate => englishRoots.test(candidate) || englishWholeWords.test(candidate)) ||
    [word, collapse(word), normalized, collapse(normalized)].some(candidate =>
      russianRoots.test(candidate) || russianWholeWords.test(candidate) ||
      kazakhRoots.test(candidate) || kazakhLatinRoots.test(candidate));
}

export function containsProfanity(text: string): boolean {
  // Compatibility glyphs and invisible controls must not bypass token matching.
  // Normalize a comparison copy only; cleanText still returns the trimmed input.
  const lower = text.normalize('NFKC').toLowerCase().replace(/ё/g, 'е').replace(/\p{Cf}/gu, '');
  // Join only runs of individual letters, allowing repeated spaces, tabs,
  // newlines and Unicode whitespace. Never join ordinary adjacent words.
  const spaced = lower.replace(/(?<![\p{L}\p{N}@])[\p{L}@](?:\s+[\p{L}@])+(?![\p{L}\p{N}@])/gu,
    run => run.replace(/\s+/g, ''));
  // Keep the original tokens as well as variants with masking punctuation removed.
  // Recognized masking separators: . * _ - / \ |. Never consume whitespace or commas.
  return [lower, spaced, spaced.replace(/(?<=[\p{L}\p{N}@])[.*_\/\\|\-]+(?=[\p{L}\p{N}@])/gu, '')]
    .some(variant => (variant.match(/[\p{L}\p{N}@]+/gu) ?? []).some(blockedWord));
}

export const cleanText = (max: number) => z.string().trim().max(max)
  .refine(value => !containsProfanity(value), 'Уберите нецензурные слова.');
