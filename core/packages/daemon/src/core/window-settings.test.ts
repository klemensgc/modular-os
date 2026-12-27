/** Ustawienia pełnego okna (WP-OKNO-2.md, punkt 3): przeżywają restart, zły plik i starszą albo nowszą wersję. */
import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { WindowSettings } from "./window-settings";

const example = JSON.parse(readFileSync(join(process.env.MC_DAEMON_ROOT!, "testing/window/settings.json"), "utf8"));
const NONE = { today: null, yesterday: null, earlier: null, people: null };

function rig(t: { after(fn: () => void): void }, text?: string) {
  const dir = mkdtempSync(join(tmpdir(), "okno-ustawienia-")), file = join(dir, "window.json");
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  if (text !== undefined) writeFileSync(file, text);
  return { file, open: () => new WindowSettings(file) };
}

test("ustawienia: domyślne, jedna zmiana, zwinięcia i „Reset to defaults” jak w przykładach; przeżywają restart", async (t) => {
  const s = rig(t);
  assert.deepEqual(await s.open().get(), example.default);
  assert.deepEqual(await s.open().change(example.save.body), example.save.reply.settings);
  assert.equal(statSync(s.file).mode & 0o777, 0o600);
  assert.deepEqual(await s.open().get(), example.save.reply.settings, "po restarcie");
  assert.deepEqual((await s.open().change(example.fold.body))!.fold, example.fold.reply.settings.fold);
  assert.deepEqual(await s.open().change(example.reset.body), example.reset.reply.settings, "zwinięcia zostają");
  assert.deepEqual(await s.open().get(), example.reset.reply.settings);
});

test("ustawienia: nieznane pole albo wartość niczego nie zapisuje, także reszty tej samej prośby", async (t) => {
  const s = rig(t), w = s.open();
  for (const bad of [{}, { by: "color" }, { by: "folder", color: "red" }, { by: "folder", back: 14 }, { back: "7" }, { logo: 1 }, { logo: null }, { fold: null }, { fold: [] }, { fold: { today: null } }, { fold: { week: true } },
    { by: "folder", fold: { today: "yes" } }, { reset: false }, { reset: true, by: "folder" }, { reset: true, fold: { today: true } }, { __proto__x: 1 }, { constructor: "both" }, JSON.parse('{"__proto__":{"by":"folder"}}')]) {
    assert.equal(await w.change(bad), null, JSON.stringify(bad));
  }
  assert.throws(() => statSync(s.file), "żaden plik nie powstał");
  assert.deepEqual(await w.get(), example.default);
});

test("ustawienia: szybkie kliknięcia nie gubią się nawzajem", async (t) => {
  const s = rig(t), w = s.open();
  await Promise.all([w.change({ by: "folder" }), w.change({ logo: false }), w.change({ fold: { today: true } }), w.change({ fold: { people: false } }), w.change({ back: 30 })]);
  const want = { ...example.default, by: "folder", logo: false, back: 30, fold: { ...NONE, today: true, people: false } };
  assert.deepEqual([await w.get(), await s.open().get()], [want, want]);
});

test("ustawienia: uszkodzony plik, starszy bez nowych pól i nowszy z obcymi", async (t) => {
  for (const broken of ["", "{", "null", "[]", "7", '"x"']) assert.deepEqual(await rig(t, broken).open().get(), example.default, broken);
  assert.deepEqual(await rig(t, '{"by":"folder"}').open().get(), { ...example.default, by: "folder" });
  const s = rig(t, '{"by":"rainbow","back":1,"density":"tight","fold":{"today":true,"yesterday":"half","week":true}}');
  assert.deepEqual(await s.open().get(), { ...example.default, back: 1, fold: { ...NONE, today: true } }, "nieznana wartość = domyślna");
  await s.open().change({ logo: false });
  const kept = JSON.parse(readFileSync(s.file, "utf8"));
  assert.deepEqual([kept.density, kept.fold.week, kept.logo], ["tight", true, false], "pola nowszej wersji zostają");
});
