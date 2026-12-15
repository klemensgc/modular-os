/** WP-MP6 §8 p. 5: loose matching of the person named in `/ask` (`person-match.ts`). A table of names typed and who
 *  they reach; no service. */
import test from "node:test";
import assert from "node:assert/strict";
import { fold, macLabel, matchLeading, matchName, type NameMatch, type PersonKeys } from "./person-match";

const P: PersonKeys[] = [
  // The owner's case: the Mac is called after Cezary; everyone calls him Czarek.
  { id: "cezary", displayName: "MacBook Air (Cezary)", login: "c.mich@example.test", address: "https://air-7.tail1.ts.net:8443" },
  { id: "adam", displayName: "Adam’s MacBook Pro", login: "adam@example.test", address: "https://adams-mbp.tail1.ts.net:8443" },
  { id: "jakub", displayName: "Jakub", login: "jgc@example.test", address: "https://jgc-air.tail1.ts.net:8443" },
  { id: "lukasz", displayName: "Łukasz Biały", login: "lb@example.test", address: null },
  { id: "ola", displayName: "Ola", login: null, address: null },
  { id: "olaf", displayName: "Olaf", login: null, address: null },
  { id: "michal", displayName: "Mac mini", login: "michal.k@example.test", address: "https://studio.tail1.ts.net:8443" },
];

const one = (id: string, tier: 0 | 1 | 2): NameMatch => ({ result: "one", id, tier });
const NONE: NameMatch = { result: "none" };

const TABLE: [string, NameMatch][] = [
  // Exact: the Mac's name, a word of it, the login, the address label; no case, no Polish letters.
  ["Cezary", one("cezary", 0)],
  ["CEZARY", one("cezary", 0)],
  ["MacBook Air (Cezary)", one("cezary", 0)],
  ["łukasz", one("lukasz", 0)],
  ["lukasz", one("lukasz", 0)],
  ["Łukasz Biały", one("lukasz", 0)],
  ["lukasz bialy", one("lukasz", 0)],
  ["michal", one("michal", 0)],
  ["Michał", one("michal", 0)],
  ["jgc", one("jakub", 0)],
  ["adams-mbp", one("adam", 0)],
  ["ola", one("ola", 0)],
  ["olaf", one("olaf", 0)],
  // Short forms and Polish endings: still the same person.
  ["czarek", one("cezary", 1)],
  ["Czarka", one("cezary", 1)],
  ["czarkowi", one("cezary", 1)],
  ["czarku", one("cezary", 1)],
  ["adamosa", one("adam", 1)],
  ["adamos", one("adam", 1)],
  ["adamowi", one("adam", 1)],
  ["adamem", one("adam", 1)],
  ["Adasiowi", one("adam", 1)],
  ["Kubie", one("jakub", 1)],
  ["kuba", one("jakub", 1)],
  ["kubuś", one("jakub", 1)],
  ["jakubowi", one("jakub", 1)],
  ["Łukaszowi", one("lukasz", 1)],
  ["michałowi", one("michal", 1)],
  ["michaś", one("michal", 1)],
  // Only a start of the name, or one typo: the loosest tier.
  ["cez", one("cezary", 2)],
  ["lukas", one("lukasz", 2)],
  ["cezray", one("cezary", 2)],
  ["michla", one("michal", 2)],
  // Nobody: empty, too short, unknown.
  ["", NONE],
  ["x", NONE],
  ["s", NONE],
  ["ol", NONE],
  ["zenek", NONE],
  ["cezary zenek", NONE],
];

test("names typed → who they reach (exact, another form, start or typo, nobody)", () => {
  for (const [q, want] of TABLE) assert.deepEqual(matchName(q, P), want, q);
});

test("an exact name beats a loose one: ola is Ola while Ola is there, the start of Olaf only without her", () => {
  assert.deepEqual(matchName("ola", P), one("ola", 0));
  assert.deepEqual(matchName("ola", P.filter((p) => p.id !== "ola")), one("olaf", 2));
  // A short form that is somebody's exact name wins over the full name of another.
  const two: PersonKeys[] = [
    { id: "kuba", displayName: "Kuba", login: null, address: null },
    { id: "jakub", displayName: "Jakub Nowak", login: null, address: null },
  ];
  assert.deepEqual(matchName("kuba", two), one("kuba", 0));
  assert.deepEqual(matchName("jakub", two), one("jakub", 0));
  assert.deepEqual(matchName("kubie", two), { result: "many", ids: ["kuba", "jakub"], tier: 1 });
});

test("two people with the same short form: ambiguous with both; their full names tell them apart", () => {
  const two: PersonKeys[] = [
    { id: "a1", displayName: "Adam Nowak", login: null, address: "https://adam-air.t.ts.net:8443" },
    { id: "a2", displayName: "MacBook Pro (Adam)", login: null, address: "https://ak-mbp.t.ts.net:8443" },
  ];
  assert.deepEqual(matchName("adamosa", two), { result: "many", ids: ["a1", "a2"], tier: 1 });
  assert.deepEqual(matchName("adam", two), { result: "many", ids: ["a1", "a2"], tier: 0 });
  assert.deepEqual(matchName("Adam Nowak", two), one("a1", 0));
  assert.deepEqual(matchName("ak-mbp", two), one("a2", 0), "the Mac's address tells the same names apart");
  const wojtki: PersonKeys[] = [
    { id: "w1", displayName: "Wojciech", login: null, address: null },
    { id: "w2", displayName: "Wojtek", login: null, address: null },
  ];
  assert.deepEqual(matchName("wojtek", wojtki), one("w2", 0));
  assert.deepEqual(matchName("wojtkowi", wojtki), { result: "many", ids: ["w1", "w2"], tier: 1 });
});

test("a short stem shared by two different names is not tier 1 (Maria is not Marek, Ola not Olek, Jana not Janek)", () => {
  const only = (id: string, displayName: string): PersonKeys[] => [{ id, displayName, login: null, address: null }];
  // Without a click a typed /ask goes up to tier 1, so these must never land there (nobody, or tier 2 = waits for Send).
  const notSentAlone = (q: string, ps: PersonKeys[]) => {
    const m = matchName(q, ps);
    assert.ok(m.result === "none" || m.tier === 2, `${q} → ${JSON.stringify(m)}`);
  };
  notSentAlone("Maria", only("marek", "Marek"));
  notSentAlone("Ola", only("olek", "Olek"));
  notSentAlone("Olek", only("ola", "Ola"));
  notSentAlone("Olka", only("ola", "Ola"));
  notSentAlone("Jana", only("janek", "Janek"));
  notSentAlone("Marek", only("maria", "Maria"));
  notSentAlone("Ola", only("aleksander", "Aleksander"));
  notSentAlone("Aleksander", only("aleksandra", "Aleksandra"));
  notSentAlone("Aleksandra", only("aleksander", "Aleksander"));
  // The same name in another case still is: Jana = Jan's genitive, Oli = Ola's, Ewie = Ewa's, Tomka = Tomek's, Marka = Marek's.
  assert.deepEqual(matchName("Jana", only("jan", "Jan")), one("jan", 1));
  assert.deepEqual(matchName("Janek", only("jan", "Jan")), one("jan", 1));
  assert.deepEqual(matchName("Oli", only("ola", "Ola")), one("ola", 1));
  assert.deepEqual(matchName("Ewie", only("ewa", "Ewa")), one("ewa", 1));
  assert.deepEqual(matchName("Tomka", only("tomek", "Tomek")), one("tomek", 1));
  assert.deepEqual(matchName("Tomkowi", only("tomasz", "Tomasz")), one("tomasz", 1));
  assert.deepEqual(matchName("Marka", only("marek", "Marek")), one("marek", 1));
  assert.deepEqual(matchName("Marii", only("maria", "Maria")), one("maria", 1));
  // Short forms still reach their own full name.
  assert.deepEqual(matchName("Ola", only("aleksandra", "Aleksandra")), one("aleksandra", 1));
  assert.deepEqual(matchName("Olkowi", only("aleksander", "Aleksander")), one("aleksander", 1));
});

test("the name at the start of a typed /ask: the rest is the question; a longer name in the same tier wins", () => {
  assert.deepEqual(matchLeading("czarek, jak idzie deploy?", P), { match: one("cezary", 1), rest: ", jak idzie deploy?" });
  assert.deepEqual(matchLeading("Łukasz Biały co z fakturą", P), { match: one("lukasz", 0), rest: " co z fakturą" });
  assert.deepEqual(matchLeading("Kubie: który port?\nI jeszcze coś", P), { match: one("jakub", 1), rest: ": który port?\nI jeszcze coś" });
  // The question's own words never join the name when the name alone matches better.
  assert.deepEqual(matchLeading("ola olaf wie?", P).match, one("ola", 0));
  const two: PersonKeys[] = [
    { id: "a1", displayName: "Adam Nowak", login: null, address: null },
    { id: "a2", displayName: "Adam Kowalski", login: null, address: null },
  ];
  assert.deepEqual(matchLeading("adam nowak który branch?", two), { match: one("a1", 0), rest: " który branch?" });
  assert.deepEqual(matchLeading("adam który branch?", two).match, { result: "many", ids: ["a1", "a2"], tier: 0 });
  assert.deepEqual(matchLeading("zenek co tam", P).match, NONE);
  assert.deepEqual(matchLeading("", P).match, NONE);
});

test("a Mac called with one letter is still asked by that letter, exactly only", () => {
  const s: PersonKeys[] = [{ id: "s", displayName: "S", login: "s@example.test", address: "https://s.example.ts.net:8443" }, ...P];
  assert.deepEqual(matchName("S", s), one("s", 0));
  assert.deepEqual(matchLeading("S which port?", s), { match: one("s", 0), rest: " which port?" });
});

test("fold and the Mac's address label", () => {
  assert.equal(fold("Łukasz Żółć-Gęś"), "lukaszzolcges");
  assert.equal(fold("MacBook Air (Cezary)"), "macbookaircezary");
  assert.equal(macLabel("https://cezary-mbp.tail1234.ts.net:8443"), "cezary-mbp");
  assert.equal(macLabel("cezary-mbp.tail1234.ts.net"), "cezary-mbp");
  assert.equal(macLabel("https://100.64.0.7:8443"), "");
  assert.equal(macLabel(null), "");
});

test("2.7.3 (merged): a word of a Mac's name finds the pair; generic Mac words never alone; diacritics and possessives", () => {
  const nora: PersonKeys = { id: "nora", displayName: "MacBook Pro Nora", login: null, address: null };
  const own: PersonKeys = { id: "air", displayName: "MacBook Air modular", login: null, address: null };
  for (const who of ["Nora", "nora", "NORA"]) assert.deepEqual(matchLeading(`${who} whats his vibe today`, [nora, own]), { match: one("nora", 0), rest: " whats his vibe today" }, who);
  assert.deepEqual(matchLeading("macbook pro nora, how is it going?", [nora]), { match: one("nora", 0), rest: ", how is it going?" });
  assert.deepEqual(matchLeading("Pro Nora: hi", [nora]), { match: one("nora", 0), rest: ": hi" });
  for (const t of ["macbook what's up", "MacBook Pro what's up", "pro what's up", "air hi", "mini hi"]) assert.deepEqual(matchLeading(t, [nora, own]).match, NONE, t);
  assert.deepEqual(matchName("MacBook", [nora, own]), NONE);
  // A name made only of generic words still matches when written whole.
  assert.deepEqual(matchLeading("Mac mini hi", [{ id: "mini", displayName: "Mac mini", login: null, address: null }]), { match: one("mini", 0), rest: " hi" });
  // Two pairs with the same word: ambiguous; more of the name decides.
  const kowal: PersonKeys = { id: "kowal", displayName: "Nora Kowal", login: null, address: null };
  assert.deepEqual(matchLeading("nora hi", [nora, kowal]).match, { result: "many", ids: ["nora", "kowal"], tier: 0 });
  assert.deepEqual(matchLeading("nora kowal hi", [nora, kowal]).match, one("kowal", 0));
  assert.deepEqual(matchLeading("pro nora hi", [nora, kowal]).match, one("nora", 0));
  const lucja: PersonKeys = { id: "lucja", displayName: "Łucja Żółć", login: null, address: null };
  for (const t of ["lucja co tam?", "ŁUCJA co tam?", "zolc co tam?"]) assert.deepEqual(matchLeading(t, [lucja]), { match: one("lucja", 0), rest: " co tam?" }, t);
  assert.deepEqual(matchLeading("René hi", [{ id: "rene", displayName: "René", login: null, address: null }]), { match: one("rene", 0), rest: " hi" });
  assert.deepEqual(matchLeading("nora hi", [{ id: "k", displayName: "Nora's MacBook Pro", login: null, address: null }]).match, one("k", 0));
});
