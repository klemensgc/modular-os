// Testy Chrome dostają tę samą stałą co serwer, również przy --root ze starszym drzewem źródeł.
// Wczytujemy wyłącznie moduł strony z zaufanego checkoutu. Bez budowy CLI ani uruchamiania usługi.
import { build } from 'esbuild';
import { join } from 'node:path';

export async function pageHtml(root) {
  const { outputFiles } = await build({
    entryPoints: [join(root, 'src/core/dock-page.ts')],
    bundle: true, write: false, format: 'esm', platform: 'node', target: 'node22',
    loader: { '.txt': 'text' },
  });
  const url = 'data:text/javascript;base64,' + Buffer.from(outputFiles[0].contents).toString('base64');
  const { DOCK_PAGE_HTML } = await import(url);
  if (typeof DOCK_PAGE_HTML !== 'string' || !DOCK_PAGE_HTML) throw new Error('Brak treści DOCK_PAGE_HTML');
  return DOCK_PAGE_HTML;
}
