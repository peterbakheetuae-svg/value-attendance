/**
 * A unit's floor is free text («الأرضي», «ارضي», «اول», «أول علوي», «التاني», «ثالث» …). Its place in the building and one
 * name for every spelling, so the units are listed from the ground up and filtered by floor (owner 2026-12-25).
 */
const NAMES = ['الأرضي', 'الأول', 'التاني', 'التالت', 'الرابع', 'الخامس', 'السادس', 'السابع', 'التامن', 'التاسع', 'العاشر'];
const WORDS: Record<string, number> = {
  ارضي: 0, ارض: 0, ground: 0, g: 0,
  اول: 1, اولي: 1, تاني: 2, ثاني: 2, ثان: 2, تانيه: 2, تالت: 3, ثالث: 3, ثالت: 3, رابع: 4, خامس: 5, سادس: 6, سابع: 7,
  تامن: 8, ثامن: 8, تاسع: 9, عاشر: 10,
};
const OTHER: Record<string, [number, string]> = {
  بدروم: [-1, 'بدروم'], basement: [-1, 'بدروم'], ميزانين: [0.5, 'ميزانين'], mezzanine: [0.5, 'ميزانين'],
  روف: [500, 'روف'], roof: [500, 'روف'], سطح: [500, 'روف'],
};
/** no floor written: after every floor */
export const NO_FLOOR = 1000;

export function floorOf(v: unknown): { rank: number; name: string } {
  const raw = String(v ?? '').trim();
  if (!raw) return { rank: NO_FLOOR, name: 'من غير دور' };
  const key = raw.toLowerCase().replace(/[٠-٩]/g, (c) => String('٠١٢٣٤٥٦٧٨٩'.indexOf(c))).replace(/ـ|[ً-ْ]/g, '')
    .replace(/[أإآٱ]/g, 'ا').replace(/ى/g, 'ي').replace(/ة/g, 'ه')
    .split(/\s+/).map((w) => w.replace(/^ال(?=.{2,})/, '')).filter((w) => w !== 'دور' && w !== 'علوي' && w !== 'floor').join(' ');
  if (Object.hasOwn(OTHER, key)) return { rank: OTHER[key][0], name: OTHER[key][1] };
  const n = Object.hasOwn(WORDS, key) ? WORDS[key] : /^\d{1,2}$/.test(key) ? Number(key) : null;
  // a floor written in a way not known here keeps its own words, after the known ones
  return n === null ? { rank: 900, name: raw } : { rank: n, name: NAMES[n] ?? `الدور ${n}` };
}

const byText = new Intl.Collator('ar', { numeric: true, sensitivity: 'base' });
/** from the ground up; inside a floor by the unit's number (F-2 before F-10) */
export function byFloor(a: { floor: unknown; unit_no: unknown }, b: { floor: unknown; unit_no: unknown }): number {
  const x = floorOf(a.floor), y = floorOf(b.floor);
  return x.rank - y.rank || byText.compare(x.name, y.name) || byText.compare(String(a.unit_no ?? ''), String(b.unit_no ?? ''));
}
