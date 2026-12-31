// Reads the first free entry time on the Museo Thyssen ticket page and writes it in public/index.html.
// It only looks: it opens a day to see its times and never picks a time, a ticket or a payment.
import { chromium } from "playwright";
import { readFileSync, writeFileSync } from "node:fs";
const URL = "https://entradas.museothyssen.org/es/232-visita-libre/14259-entrada-unica", FILE = "public/index.html";
const M = "enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre".split(" ");
const iso = (d, m, y) => M.includes(m) ? `${y}-${String(M.indexOf(m) + 1).padStart(2, "0")}-${d.padStart(2, "0")}` : null;

async function look() {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({ locale: "es-ES", timezoneId: "Europe/Madrid", viewport: { width: 1280, height: 1400 } });
    await page.goto(URL, { waitUntil: "domcontentloaded", timeout: 60000 });
    const days = page.locator('[role=application] [role=button][aria-label*=" de 20"], [role=application] button[aria-label*=" de 20"]').filter({ visible: true }); // the page also holds hidden months
    await days.first().waitFor({ timeout: 45000 });
    await page.waitForTimeout(4000);
    const text = await page.locator("main").innerText();
    for (let month = 0; month < 3; month++) {
      const free = await days.evaluateAll(l => l.filter(e => !/not available|no disponible/i.test(e.ariaLabel) && e.getAttribute("aria-disabled") !== "true" && !e.disabled && !/blocked/.test(e.className)).map(e => e.ariaLabel));
      console.log("free days:", free.length, free[0] ?? "-");
      for (const label of free.slice(0, 2)) {
        const p = label.match(/(\d{1,2}) de (\p{L}+) de (\d{4})/u), d = p && iso(p[1], p[2], p[3]);
        if (!d) throw new Error("unknown day: " + label);
        // the page preselects today even when it is sold out: then no times appear and the next day counts
        const preset = /^selected|^seleccionad/i.test(label);
        try { await days.and(page.locator(`[aria-label="${label}"]`)).first().click({ timeout: 10000 }); } catch (e) { if (preset) { console.log("cannot open", label); continue; } throw e; }
        const times = page.locator("button, [role=button]").filter({ hasText: /^\s*\d{2}:\d{2}\s*$/ });
        try { await times.first().waitFor({ timeout: 20000 }); } catch (e) { if (preset) { console.log("no times on", label); continue; } throw e; }
        const h = (await times.evaluateAll(l => l.filter(e => !e.disabled && e.getAttribute("aria-disabled") !== "true").map(e => e.textContent.trim()))).sort()[0];
        if (h) return { d, h, text };
      }
      await page.locator('[aria-label*="next month"]').first().click();
      await page.waitForTimeout(4000);
    }
    throw new Error("no free day found in three months");
  } catch (e) {
    console.log("page title:", await browser.contexts()[0]?.pages()[0]?.title().catch(() => "?"));
    throw e;
  } finally { await browser.close(); }
}

let r;
for (let i = 1; !r; i++) try { r = await look(); } catch (e) { console.log(`try ${i}:`, e.message); if (i === 2) process.exit(1); await new Promise(k => setTimeout(k, 60000)); }

const c = new Date().toLocaleString("sv-SE", { timeZone: "Europe/Madrid" }).slice(0, 16).replace(" ", "T");
let html = readFileSync(FILE, "utf8");
const slot = /const SLOT=\{[^}]*\};/g, list = /const SHOWS=\[\n([\s\S]*?)\n\];/;
if (html.match(slot)?.length !== 1 || !list.test(html)) { console.log("SLOT or SHOWS not found in the page"); process.exit(1); }
html = html.replace(slot, () => `const SLOT={d:"${r.d}",h:"${r.h}",c:"${c}"};`);

// exhibitions named with their dates on the same ticket page: add the new ones, correct changed dates, drop the ended ones
const key = s => s.normalize("NFD").replace(/[^\p{L}\d]/gu, "").toLowerCase();
const shows = html.match(list)[1].split("\n").map(l => { const p = l.match(/^ \{n:("(?:[^"\\]|\\.)*"),f:"([\d-]+)",e:"([\d-]+)"\},?$/); if (!p) { console.log("odd line in SHOWS:", l); process.exit(1); } return { n: JSON.parse(p[1]), f: p[2], e: p[3] }; });
for (const p of r.text.matchAll(/^\s*(.{3,90}?)\s*\(del (\d{1,2}) de (\p{L}+) de (\d{4}) al (\d{1,2}) de (\p{L}+) de (\d{4})\)/gmu)) {
  const n = p[1].trim(), f = iso(p[2], p[3], p[4]), e = iso(p[5], p[6], p[7]);
  if (!f || !e || e < f || /[<>&`]/.test(n)) continue;
  const old = shows.find(x => key(x.n) === key(n));
  if (!old) { shows.push({ n, f, e }); console.log("new exhibition:", n, f, e); }
  else if (old.f !== f || old.e !== e) { console.log("new dates:", n, f, e); old.f = f; old.e = e; }
}
const left = shows.filter(x => x.e >= c.slice(0, 10));
if (left.length) html = html.replace(list, () => "const SHOWS=[\n" + left.map(x => ` {n:${JSON.stringify(x.n)},f:"${x.f}",e:"${x.e}"}`).join(",\n") + "\n];");
writeFileSync(FILE, html);
console.log("first free slot:", r.d, r.h, "checked", c);
