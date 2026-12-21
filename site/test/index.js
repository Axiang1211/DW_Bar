// `node --test site/test` (from the repository root) runs this file: Node's test runner treats a
// directory argument as a module path, so it lands here. It loads every *.test.js beside it.
import { readdirSync } from 'node:fs';

const here = new URL('./', import.meta.url);
for (const name of readdirSync(here).filter((n) => n.endsWith('.test.js')).sort()) {
  await import(new URL(name, here).href);
}
