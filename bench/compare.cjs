// Optional Linux benchmark. Dependencies are separate from the installed skill.
const assert = require("node:assert/strict");
const { execFileSync, spawnSync } = require("node:child_process");
const { readFileSync } = require("node:fs");
const { join } = require("node:path");
const { pathToFileURL } = require("node:url");

const url = pathToFileURL(join(__dirname, "../tests/fixtures/clean-dark.html")).href;
const spec = { title: "h1", subtitle: "h2" };
const expected = { title: "Clean Dark Mode Fixture", subtitle: "Accessible Controls" };

async function playwrightExtract() {
  const browser = await require("playwright").chromium.launch();
  try {
    const page = await browser.newPage();
    await page.goto(url);
    const result = await page.evaluate(selectors => Object.fromEntries(
      Object.entries(selectors).map(([key, selector]) =>
        [key, document.querySelector(selector).textContent.trim()])
    ), spec);
    console.log(JSON.stringify(result));
  } finally {
    await browser.close();
  }
}

function measure(command) {
  const start = performance.now();
  const run = spawnSync("/usr/bin/time", ["-f", "rss=%M", ...command], { encoding: "utf8" });
  const ms = performance.now() - start;
  if (run.error) throw run.error;
  assert.equal(run.status, 0, run.stderr);
  assert.deepEqual(JSON.parse(run.stdout), expected);
  const rss = run.stderr.match(/^rss=(\d+)$/m);
  assert.ok(rss, run.stderr);
  return { ms, kib: Number(rss[1]), output: run.stdout.trim() };
}

function benchmark() {
  const binary = execFileSync("sh", ["-c", "command -v blood-browser"], { encoding: "utf8" }).trim();
  assert.equal(readFileSync(binary).subarray(0, 4).toString(), "\x7fELF",
    "Put the native Linux blood-browser binary ahead of any wrapper on PATH for RSS measurement");
  const commands = [
    [binary, "extract", "--spec", JSON.stringify(spec), url],
    [process.execPath, __filename, "--playwright"],
  ];
  const samples = [[], []];
  for (let i = 0; i < 6; i++) {
    for (const index of (i % 2 ? [1, 0] : [0, 1])) {
      const result = measure(commands[index]);
      if (i > 0) samples[index].push(result);
    }
  }
  const encoding = require("js-tiktoken").getEncoding("o200k_base");
  const tokens = text => encoding.encode(text.trim()).length;
  const blood = mode => execFileSync("blood-browser", [mode, url], { encoding: "utf8" });
  const median = values => values.sort((a, b) => a - b)[Math.floor(values.length / 2)];
  console.log(execFileSync("blood-browser", ["--version"], { encoding: "utf8" }).trim(),
    "Playwright", require("playwright/package.json").version, "Node", process.version);
  console.log("Median of five fresh processes per tool, one warmup each");
  for (const [index, name] of ["Blood Browser CLI", "Playwright Chromium"].entries()) {
    const runs = samples[index];
    console.log(name, {
      wallMs: median(runs.map(r => r.ms)).toFixed(1),
      maxRssMiB: (median(runs.map(r => r.kib)) / 1024).toFixed(1),
      jsonTokens: tokens(runs[0].output),
    });
  }
  console.log("Same fixture, different output scope (o200k_base)", {
    htmlTokens: tokens(blood("html")), markdownTokens: tokens(blood("markdown")),
  });
}

if (process.argv[2] === "--playwright") {
  playwrightExtract().catch(error => { console.error(error); process.exitCode = 1; });
} else {
  benchmark();
}
