import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

/**
 * Remediation P2 (audit A1): src/ had a 12-file static import cycle (cash.ts ⇄ brokerage / company-payouts / exclusive /
 * expense-classes / project-forms, payouts ⇄ company-payouts). In an ES module cycle, whichever file loads first sees the
 * other's top-level bindings uninitialised. Static `import … from` edges between src files must stay acyclic; a lazy
 * `await import()` inside a function (loaded after start-up) is allowed and is not counted. Type-only imports are erased.
 */
const SRC = resolve(dirname(fileURLToPath(import.meta.url)), '../src');

function files(dir: string): string[] {
  return readdirSync(dir).flatMap((n) => {
    const p = join(dir, n);
    return statSync(p).isDirectory() ? files(p) : p.endsWith('.ts') ? [p] : [];
  });
}

/** the static, value-carrying imports of one file (relative specifiers only) */
export function staticImports(file: string, text: string): string[] {
  const out: string[] = [];
  const re = /^\s*(?:import|export)\s+(type\s+)?(?:[^'";]*?\s+from\s+)?['"](\.[^'"]+)['"]/gm;
  for (const m of text.matchAll(re)) {
    if (m[1]) continue; // `import type …` / `export type …`
    // `import { type A, type B } from` (no default import beside the braces) carries no value either
    const clause = m[0].replace(/['"][^'"]+['"]\s*$/, '');
    const braced = /^\s*(?:import|export)\s*\{([^}]*)\}/.exec(clause)?.[1];
    if (braced && braced.split(',').map((s) => s.trim()).filter(Boolean).every((s) => s.startsWith('type '))) continue;
    out.push(resolve(dirname(file), m[2]));
  }
  return out;
}

function cycles(graph: Map<string, string[]>): string[][] {
  const found: string[][] = [];
  const state = new Map<string, 1 | 2>();
  const stack: string[] = [];
  const visit = (n: string) => {
    state.set(n, 1); stack.push(n);
    for (const m of graph.get(n) ?? []) {
      if (!graph.has(m)) continue;
      if (state.get(m) === 1) found.push([...stack.slice(stack.indexOf(m)), m]);
      else if (!state.has(m)) visit(m);
    }
    stack.pop(); state.set(n, 2);
  };
  for (const n of graph.keys()) if (!state.has(n)) visit(n);
  return found;
}

test('src/ has no static import cycle', () => {
  const all = files(SRC);
  const graph = new Map(all.map((f) => [f, staticImports(f, readFileSync(f, 'utf8'))]));
  const found = cycles(graph).map((c) => c.map((f) => relative(SRC, f)).join(' > '));
  assert.deepEqual(found, [], `static import cycles:\n${found.join('\n')}`);
});

test('the cycle detector sees a cycle and ignores lazy / type-only imports (self-check)', () => {
  const a = join(SRC, 'a.ts'), b = join(SRC, 'b.ts'), c = join(SRC, 'c.ts');
  assert.deepEqual(staticImports(a, `import { x } from './b.ts';\nconst y = await import('./c.ts');`), [b]);
  assert.deepEqual(staticImports(a, `import type { X } from './b.ts';\nimport { type Y } from './c.ts';`), []);
  assert.deepEqual(staticImports(a, `export { z } from './c.ts';`), [c]);
  assert.equal(cycles(new Map([[a, [b]], [b, [a]]])).length, 1);
  assert.equal(cycles(new Map([[a, [b]], [b, [c]], [c, []]])).length, 0);
});
