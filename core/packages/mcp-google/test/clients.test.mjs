// Próba bez konta Google. Esbuild rozwiązuje te same importy co w paczce dla wtyczki.
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { build } from "esbuild";

const common = { bundle: true, platform: "node", format: "cjs", target: "node20" };

test("serwer zawiera tylko sześć używanych usług Google", async () => {
  const { metafile } = await build({ ...common, entryPoints: ["src/index.ts"], write: false, metafile: true });
  const services = new Set(Object.keys(metafile.inputs).flatMap(path => {
    const match = /googleapis\/build\/src\/apis\/([^/]+)\//.exec(path);
    return match ? [match[1]] : [];
  }));
  assert.deepEqual([...services].sort(), ["calendar", "docs", "drive", "gmail", "sheets", "slides"]);
});

test("klienci budują poprawne żądania i nie współdzielą poświadczeń", async t => {
  const dir = mkdtempSync(join(tmpdir(), "mc-clients-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const outfile = join(dir, "client.cjs");
  await build({ ...common, entryPoints: ["src/google/client.ts"], outfile });
  const api = createRequire(import.meta.url)(outfile);
  const calls = [
    ["Gmail", c => c.users.messages.list({ userId: "me" }), "/gmail/v1/users/me/messages"],
    ["Calendar", c => c.events.list({ calendarId: "primary" }), "/calendar/v3/calendars/primary/events"],
    ["Drive", c => c.files.list(), "/drive/v3/files"],
    ["Docs", c => c.documents.get({ documentId: "abc" }), "/v1/documents/abc"],
    ["Sheets", c => c.spreadsheets.get({ spreadsheetId: "abc" }), "/v4/spreadsheets/abc"],
    ["Slides", c => c.presentations.get({ presentationId: "abc" }), "/v1/presentations/abc"],
  ];
  for (const [service, run, path] of calls) {
    const make = api["create" + service + "Client"];
    const client = make("demo-a");
    const auth = client.context._options.auth;
    assert.notEqual(make("demo-b").context._options.auth, auth);
    assert.equal(auth.credentials.access_token, "demo-a");
    let seen = 0;
    auth.request = async opts => {
      seen++;
      assert.equal(opts.method, "GET");
      assert.equal(new URL(opts.url).pathname, path);
      return { data: { ok: true }, headers: new Headers() };
    };
    await run(client);
    assert.equal(seen, 1, service);
  }
});
