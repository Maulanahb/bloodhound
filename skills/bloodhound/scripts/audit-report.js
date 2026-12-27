// Loaded in a local document, never in the audited page.
function buildAuditReport(dl, dd, ml, meta) {
  const RULE_DEFS = {
    BH001: { kinds: ["http-status"], confidence: "high", name: "HttpErrorStatus", text: "HTTP error response status (>= 400)", level: "error" },
    BH002: { kinds: ["challenge"], confidence: "medium", name: "AntiBotChallenge", text: "Possible anti-bot or challenge interstitial page", level: "warning" },
    BH003: { kinds: ["title-missing", "title-long"], confidence: "high", name: "TitleIssue", text: "Missing or overly long HTML title element", level: "warning" },
    BH004: { kinds: ["description-missing"], confidence: "high", name: "MissingMetaDescription", text: "Missing meta description tag", level: "warning" },
    BH005: { kinds: ["noindex"], confidence: "high", name: "NoindexTrap", text: "Meta robots contains noindex directive", level: "warning" },
    BH006: { kinds: ["lang-missing"], confidence: "high", name: "MissingHtmlLang", text: "Missing lang attribute on html element", level: "warning" },
    BH007: { kinds: ["viewport-missing"], confidence: "high", name: "MissingViewport", text: "Missing meta viewport tag", level: "warning" },
    BH008: { kinds: ["h1-missing", "h1-multiple", "heading-skip"], confidence: "high", name: "HeadingHierarchy", text: "Missing/multiple h1 or skipped heading level", level: "warning" },
    BH009: { kinds: ["alt-missing"], confidence: "high", name: "MissingImageAlt", text: "Image element missing alt attribute", level: "warning" },
    BH010: { kinds: ["image-broken"], confidence: "medium", name: "BrokenImage", text: "Image failed to load (naturalWidth = 0)", level: "warning" },
    BH011: { kinds: ["button-name"], confidence: "medium", name: "UnlabeledButton", text: "Button missing accessible name", level: "warning" },
    BH012: { kinds: ["input-name"], confidence: "medium", name: "UnlabeledInput", text: "Form input missing accessible label", level: "warning" },
    BH013: { kinds: ["link-name-or-href"], confidence: "medium", name: "EmptyLink", text: "Link missing text/label or valid href", level: "warning" },
    BH014: { kinds: ["overflow"], confidence: "high", name: "HorizontalOverflow", text: "Horizontal overflow detected at viewport width", level: "warning" },
    BH015: { kinds: ["tap-size"], confidence: "medium", name: "SmallTapTarget", text: "Mobile tap target smaller than 24x24 CSS pixels", level: "warning" },
    BH016: { kinds: ["contrast-light", "contrast-dark"], confidence: "medium", name: "LowColorContrast", text: "Text color contrast below WCAG 2.1 AA threshold", level: "warning" },
    BH017: { kinds: ["render-note"], confidence: "high", name: "RenderNote", text: "Non-fatal page rendering or settling note", level: "note" }
  };
  const renders = [["desktop-light", dl], ["desktop-dark", dd], ["mobile-light", ml]];
  const coverage = { passes: [] };
  const groups = new Map();
  const noteGroups = new Map();

  function add(pass, { ruleId, kind, message, evidence }) {
    const rule = RULE_DEFS[ruleId];
    if (!rule || !rule.kinds.includes(kind) || typeof message !== "string" || !message ||
        !evidence || !Number.isInteger(evidence.count) || evidence.count < 1 ||
        !Array.isArray(evidence.samples) || evidence.samples.length > 5) {
      throw new Error("Invalid observation in " + pass);
    }
    const key = JSON.stringify([ruleId, kind, evidence]);
    if (!groups.has(key)) {
      groups.set(key, { ruleId, kind, severity: rule.level, confidence: rule.confidence,
        message, passes: [], evidence });
    }
    const passes = groups.get(key).passes;
    if (!passes.includes(pass)) passes.push(pass);
  }

  for (const [id, envelope] of renders) {
    const data = envelope && envelope.data && envelope.data.data;
    if (!data || typeof envelope.url !== "string" || !envelope.url ||
        !Number.isInteger(envelope.status) || !data.seo || !data.headings ||
        !data.landmarks || !data.layout || !data.theme || !data.a11y ||
        !Array.isArray(data.botSignals) || !Array.isArray(data.observations) ||
        !Array.isArray(envelope.notes || [])) {
      throw new Error("Invalid render envelope for " + id);
    }
    const { checkedCount, skippedCount, failCount } = data.a11y.contrast;
    if (![checkedCount, skippedCount, failCount].every(n => Number.isInteger(n) && n >= 0) ||
        failCount > checkedCount) throw new Error("Invalid contrast counts for " + id);
    coverage.passes.push({ id, httpStatus: envelope.status,
      contrast: { checkedCount, skippedCount, failCount } });
    if (envelope.status >= 400) {
      add(id, { ruleId: "BH001", kind: "http-status", message: "HTTP error status " + envelope.status,
        evidence: { count: 1, samples: [envelope.status] } });
    }
    for (const observation of data.observations) add(id, observation);
    for (const raw of envelope.notes || []) {
      const text = String(raw || "").trim();
      if (!text) continue;
      if (!noteGroups.has(text)) noteGroups.set(text, new Set());
      noteGroups.get(text).add(id);
    }
  }

  const notes = [];
  for (const [text, passes] of noteGroups) {
    const suffix = passes.size === renders.length ? "" : Array.from(passes).join(", ");
    notes.push(text + (suffix ? " [" + suffix + "]" : ""));
    for (const pass of passes) {
      add(pass, { ruleId: "BH017", kind: "render-note",
        message: "Render note" + (suffix ? " (" + suffix + ")" : "") + ": " + text,
        evidence: { count: 1, samples: [text] } });
    }
  }
  const findings = Array.from(groups.values());
  const warnings = findings.map(f => f.ruleId === "BH017" || f.passes.length === renders.length
    ? f.message : f.message + " [" + f.passes.join(", ") + "]");
  const d = dl.data.data;
  const dk = dd.data.data;
  const m = ml.data.data;
  const ms = (r) => r.timings && r.timings.total ? Math.round(r.timings.total / 100) / 10 : 0;
  const dlMs = ms(dl), ddMs = ms(dd), mlMs = ms(ml);
  const darkChanged = d.theme.effectiveBg !== dk.theme.effectiveBg
    || d.theme.effectiveFg !== dk.theme.effectiveFg
    || d.theme.rootBg !== dk.theme.rootBg
    || d.theme.bodyBg !== dk.theme.bodyBg;
  const lightContrast = d.a11y.contrast;
  const darkContrast = dk.a11y.contrast;
  const contrastTotalFail = lightContrast.failCount + darkContrast.failCount;

  const shots = meta.screenshots;
  const report = {
    ok: true, schemaVersion: "1.0", findings, coverage,
    url: dl.url,
    httpStatus: dl.status,
    renderMs: { desktopLight: dlMs, desktopDark: ddMs, mobileLight: mlMs },
    notes,
    seo: d.seo,
    headings: d.headings,
    landmarks: d.landmarks,
    a11y: {
      totalImages: d.a11y.totalImages,
      missingAltCount: d.a11y.missingAltCount,
      missingAltSamples: d.a11y.missingAltSamples,
      brokenImagesCount: d.a11y.brokenImagesCount,
      brokenImageSamples: d.a11y.brokenImageSamples,
      unlabeledButtonsCount: d.a11y.unlabeledButtonsCount,
      unlabeledButtonSamples: d.a11y.unlabeledButtonSamples,
      unlabeledInputsCount: d.a11y.unlabeledInputsCount,
      unlabeledInputSamples: d.a11y.unlabeledInputSamples,
      totalLinks: d.a11y.totalLinks,
      emptyLinksCount: d.a11y.emptyLinksCount,
      smallTapTargetsCount: m.a11y.smallTapTargetsCount,
      smallTapTargetSamples: m.a11y.smallTapTargetSamples,
      contrast: {
        light: lightContrast,
        dark: darkContrast,
        totalFailCount: contrastTotalFail
      }
    },
    theme: { respondsToDarkMode: darkChanged, light: d.theme, dark: dk.theme },
    layout: { desktop: d.layout, mobile: m.layout },
    botSignals: d.botSignals,
    warnings,
    screenshots: shots
  };

  const usedRules = new Set();
  const sarifResults = findings.map(({ ruleId: id, passes, kind, confidence }, index) => {
    const w = warnings[index];
    usedRules.add(id);
    const def = RULE_DEFS[id];
    return {
      ruleId: id,
      level: def.level,
      message: { text: "[" + report.url + "] " + w },
      locations: [
        {
          physicalLocation: {
            artifactLocation: { uri: "report.json" },
            region: { startLine: 1 }
          }
        }
      ],
      properties: { targetUrl: report.url, passes, kind, confidence }
    };
  });
  const sarifRules = Array.from(usedRules).sort().map((id) => ({
    id,
    name: RULE_DEFS[id].name,
    shortDescription: { text: RULE_DEFS[id].text },
    defaultConfiguration: { level: RULE_DEFS[id].level },
    helpUri: "https://github.com/Maulanahb/bloodhound"
  }));
  const sarif = {
    $schema: "https://json.schemastore.org/sarif-2.1.0.json",
    version: "2.1.0",
    runs: [
      {
        tool: {
          driver: {
            name: "Bloodhound",
            version: meta.version,
            informationUri: "https://github.com/Maulanahb/bloodhound",
            rules: sarifRules
          }
        },
        results: sarifResults
      }
    ]
  };

  const lines = [
    "=== Bloodhound Audit (Parallel Single-Pass) ===",
    "URL      : " + report.url + " (HTTP " + report.httpStatus + ")",
    "Render   : desktop " + dlMs + "ms | dark " + ddMs + "ms | mobile " + mlMs + "ms",
    "Title    : " + d.seo.title + " (" + d.seo.titleLength + " chars) | lang='" + d.seo.lang + "' | robots='" + d.seo.robots + "'",
    "Headings : h1=" + d.headings.h1Count + " total=" + d.headings.totalHeadings + " skipped=" + d.headings.skippedLevels.length,
    "A11y     : imgs=" + d.a11y.totalImages + " (no-alt=" + d.a11y.missingAltCount + ", broken=" + d.a11y.brokenImagesCount + ") | btn=" + d.a11y.unlabeledButtonsCount + " | input=" + d.a11y.unlabeledInputsCount + " | links=" + d.a11y.emptyLinksCount + " | small-tap=" + m.a11y.smallTapTargetsCount + " | contrast-fail=" + lightContrast.failCount + "/" + darkContrast.failCount + " | mobile-contrast-fail=" + m.a11y.contrast.failCount,
    "DarkMode : responds=" + darkChanged + " (light bg='" + d.theme.effectiveBg + "' fg='" + d.theme.effectiveFg + "' -> dark bg='" + dk.theme.effectiveBg + "' fg='" + dk.theme.effectiveFg + "')",
    "Overflow : desktop=+" + d.layout.overflowPx + "px | mobile=+" + m.layout.overflowPx + "px"
  ];
  if (m.layout.overflowOffenders.length) lines.push("  Mobile offenders : " + m.layout.overflowOffenders.join(", "));
  if (m.a11y.smallTapTargetSamples.length) lines.push("  Small tap targets: " + m.a11y.smallTapTargetSamples.join(", "));
  if (contrastTotalFail > 0) {
    const fmt = (arr) => arr.map((f) => f.selector + "(" + f.ratio.toFixed(2) + ":1)").join(", ");
    lines.push("  Contrast fails   : light=[" + fmt(lightContrast.failures) + "] dark=[" + fmt(darkContrast.failures) + "]");
  }
  if (!warnings.length) lines.push("Warnings : NONE (clean pass)");
  else {
    lines.push("Warnings (" + warnings.length + "):");
    warnings.forEach((w) => lines.push("  - " + w));
  }
  lines.push("Report   : " + meta.reportPath);
  if (meta.emitSarif) lines.push("SARIF    : " + meta.sarifPath);
  if (shots.length) lines.push("Captures : " + shots.length + " PNGs in " + meta.outAbs);
  if (meta.failOnWarnings && warnings.length > 0) {
    lines.push("FAIL     : " + warnings.length + " warning(s) found (--fail-on-warnings)");
  }
  return { report, sarif, summary: lines.join("\n"), warningCount: findings.length };
}

const readBlock = id => JSON.parse(document.getElementById(id).textContent);
window.__AUDIT = buildAuditReport(readBlock("dl"), readBlock("dd"), readBlock("ml"), readBlock("meta"));
document.getElementById("summary").textContent = window.__AUDIT.summary;
