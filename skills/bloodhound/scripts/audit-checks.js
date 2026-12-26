(() => {
  const q = (s) => document.querySelector(s);
  const qa = (s) => Array.from(document.querySelectorAll(s));
  const meta = (sel) => {
    const el = q(sel);
    return el ? (el.getAttribute("content") || "").trim() : "";
  };
  const labelFor = (el) => {
    const tag = el.tagName ? el.tagName.toLowerCase() : "el";
    const id = el.id ? "#" + el.id : "";
    const cls = typeof el.className === "string" && el.className.trim()
      ? "." + el.className.trim().split(/\s+/).slice(0, 2).join(".")
      : "";
    return tag + id + cls;
  };
  const elText = (el) => {
    if (!el) return "";
    const name = (el.getAttribute("aria-label") || "").trim() || (el.textContent || "").trim();
    if (name) return name;
    if (el.tagName.toUpperCase() === "IMG") return (el.getAttribute("alt") || "").trim();
    for (const img of Array.from(el.querySelectorAll("img[alt]"))) {
      const alt = img.getAttribute("alt").trim();
      if (alt) return alt;
    }
    return "";
  };
  const labelAccessibleText = (lbl) => {
    const clone = lbl.cloneNode(true);
    for (const ctrl of Array.from(clone.querySelectorAll("input, select, textarea"))) {
      ctrl.remove();
    }
    return elText(clone);
  };
  const hasValidAriaLabelledBy = (el) => {
    const raw = (el.getAttribute("aria-labelledby") || "").trim();
    if (!raw) return false;
    const ids = raw.split(/\s+/);
    for (const id of ids) {
      if (!id) continue;
      const ref = document.getElementById(id);
      if (ref && elText(ref)) return true;
    }
    return false;
  };
  const hasAccessibleName = (el) =>
    !!(elText(el) || hasValidAriaLabelledBy(el) || (el.getAttribute("title") || "").trim());

  /* Color parsing: fast rgb/rgba regex + memoized 1x1 canvas fallback for CSS Color 4 */
  const colorCache = new Map();
  let colorCtx = null;
  let colorCtxTried = false;
  const getColorCtx = () => {
    if (colorCtxTried) return colorCtx;
    colorCtxTried = true;
    try {
      const cv = document.createElement("canvas");
      cv.width = 1;
      cv.height = 1;
      colorCtx = cv.getContext("2d", { willReadFrequently: true }) || cv.getContext("2d");
    } catch (_e) {
      colorCtx = null;
    }
    return colorCtx;
  };
  const parseColor = (str) => {
    if (!str) return null;
    const raw = String(str).trim();
    if (!raw) return null;
    const low = raw.toLowerCase();
    if (colorCache.has(low)) return colorCache.get(low);
    let result = null;
    if (low === "transparent") {
      result = { r: 0, g: 0, b: 0, a: 0 };
    } else {
      const m = /^rgba?\(\s*([0-9.]+)\s*,\s*([0-9.]+)\s*,\s*([0-9.]+)(?:\s*,\s*([0-9.]+))?\s*\)$/.exec(low);
      if (m) {
        result = {
          r: Math.max(0, Math.min(255, parseFloat(m[1]))),
          g: Math.max(0, Math.min(255, parseFloat(m[2]))),
          b: Math.max(0, Math.min(255, parseFloat(m[3]))),
          a: m[4] === undefined ? 1 : Math.max(0, Math.min(1, parseFloat(m[4])))
        };
      } else {
        const ctx = getColorCtx();
        if (ctx) {
          try {
            ctx.clearRect(0, 0, 1, 1);
            ctx.fillStyle = "rgba(0, 0, 0, 0)";
            ctx.fillStyle = raw;
            ctx.fillRect(0, 0, 1, 1);
            const px = ctx.getImageData(0, 0, 1, 1).data;
            result = { r: px[0], g: px[1], b: px[2], a: Math.round((px[3] / 255) * 1000) / 1000 };
          } catch (_e) {
            result = null;
          }
        }
      }
    }
    colorCache.set(low, result);
    return result;
  };
  const isTransparent = (c) => {
    const p = parseColor(c);
    return !p || p.a <= 0.001;
  };
  const compositeOver = (src, dst) => {
    const sa = Math.max(0, Math.min(1, src.a));
    const da = Math.max(0, Math.min(1, dst.a));
    const outA = sa + da * (1 - sa);
    if (outA <= 0.0001) return { r: 0, g: 0, b: 0, a: 0 };
    return {
      r: (src.r * sa + dst.r * da * (1 - sa)) / outA,
      g: (src.g * sa + dst.g * da * (1 - sa)) / outA,
      b: (src.b * sa + dst.b * da * (1 - sa)) / outA,
      a: outA
    };
  };
  const relLuminance = (c) => {
    const chan = (v) => {
      const s = Math.max(0, Math.min(1, v / 255));
      return s <= 0.04045 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
    };
    return 0.2126 * chan(c.r) + 0.7152 * chan(c.g) + 0.0722 * chan(c.b);
  };
  const contrastRatio = (c1, c2) => {
    const l1 = relLuminance(c1);
    const l2 = relLuminance(c2);
    return Math.round(((Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05)) * 100) / 100;
  };
  const formatRgb = (c) => "rgb(" + Math.round(c.r) + ", " + Math.round(c.g) + ", " + Math.round(c.b) + ")";

  const title = (document.title || "").trim();
  const description = meta('meta[name="description"]');
  const robots = meta('meta[name="robots"]');
  const canonicalEl = q('link[rel="canonical"]');
  const canonical = canonicalEl ? (canonicalEl.getAttribute("href") || "").trim() : "";
  const lang = (document.documentElement.getAttribute("lang") || "").trim();
  const viewportMeta = meta('meta[name="viewport"]');
  const ogTitle = meta('meta[property="og:title"]');
  const ogImage = meta('meta[property="og:image"]');
  const jsonLdCount = qa('script[type="application/ld+json"]').length;

  const bodyTextSample = (document.body ? document.body.innerText || document.body.textContent || "" : "").slice(0, 1200).toLowerCase();
  const titleLow = title.toLowerCase();
  const botSignals = [];
  if (titleLow === "just a moment..." || titleLow.includes("attention required! | cloudflare")) botSignals.push("cloudflare-challenge");
  if (q("#challenge-running, #cf-challenge-running, iframe[src*='turnstile'], iframe[src*='challenges.cloudflare.com']")) botSignals.push("turnstile-or-cf-dom");
  if (bodyTextSample.includes("verify you are human") || bodyTextSample.includes("checking your browser before accessing")) botSignals.push("human-verification-wall");
  if (titleLow === "access denied" || titleLow.includes("403 forbidden")) botSignals.push("access-denied-title");

  const headings = qa("h1,h2,h3,h4,h5,h6");
  const h1s = qa("h1");
  const skippedLevels = [];
  let prevLevel = 0;
  for (const h of headings) {
    const lvl = parseInt(h.tagName.slice(1), 10);
    if (prevLevel > 0 && lvl > prevLevel + 1) {
      skippedLevels.push("h" + prevLevel + "->h" + lvl);
    }
    prevLevel = lvl;
  }

  const imgs = qa("img");
  const missingAlt = imgs.filter((i) => !i.hasAttribute("alt"));
  const brokenImages = imgs.filter((i) => {
    const src = (i.getAttribute("src") || "").trim();
    return src && i.complete && i.naturalWidth === 0;
  });

  const buttons = qa("button, [role='button']");
  const unlabeledButtons = buttons.filter((b) => !hasAccessibleName(b));
  const unlabeledButtonSamples = unlabeledButtons.slice(0, 5).map(labelFor);

  const inputs = qa("input:not([type='hidden']):not([type='submit']):not([type='button']):not([type='reset']), select, textarea");
  const unlabeledInputs = inputs.filter((inp) => {
    const aria = (inp.getAttribute("aria-label") || "").trim();
    const ariaBy = hasValidAriaLabelledBy(inp);
    const titleAttr = (inp.getAttribute("title") || "").trim();
    const inputType = (inp.getAttribute("type") || "").toLowerCase();
    const imgAlt = inputType === "image" ? (inp.getAttribute("alt") || "").trim() : "";
    const wrapped = inp.closest("label");
    const hasWrapped = wrapped ? !!labelAccessibleText(wrapped) : false;
    const escapedId = inp.id ? inp.id.replace(/\\/g, "\\\\").replace(/"/g, '\\"') : "";
    const hasFor = escapedId ? qa('label[for="' + escapedId + '"]').some((l) => !!labelAccessibleText(l)) : false;
    return !aria && !ariaBy && !titleAttr && !imgAlt && !hasWrapped && !hasFor;
  });
  const unlabeledInputSamples = unlabeledInputs.slice(0, 5).map((inp) => {
    const ph = (inp.getAttribute("placeholder") || "").trim();
    return labelFor(inp) + (ph ? " (placeholder-only)" : "");
  });

  const links = qa("a");
  const emptyLinks = links.filter((a) => {
    const href = (a.getAttribute("href") || "").trim();
    const badHref = !href || href === "#" || href.toLowerCase().startsWith("javascript:");
    return badHref || !hasAccessibleName(a);
  });

  const innerWidth = window.innerWidth || 0;
  const scrollWidth = Math.max(
    document.documentElement ? document.documentElement.scrollWidth : 0,
    document.body ? document.body.scrollWidth : 0
  );
  const overflowPx = Math.max(0, scrollWidth - innerWidth);
  const overflowOffenders = [];
  if (overflowPx > 0) {
    for (const el of qa("body *")) {
      if (overflowOffenders.length >= 5) break;
      const r = el.getBoundingClientRect();
      if (r.width > 0 && r.height > 0 && r.right > innerWidth + 1) {
        overflowOffenders.push(labelFor(el) + " (right=" + Math.round(r.right) + "px)");
      }
    }
  }

  const smallTapTargets = [];
  if (innerWidth > 0 && innerWidth <= 480) {
    for (const el of qa("a, button, input:not([type='hidden']), select, [role='button']")) {
      const r = el.getBoundingClientRect();
      if (r.width >= 2 && r.height >= 2 && (r.width < 24 || r.height < 24)) {
        smallTapTargets.push(labelFor(el) + " (" + Math.round(r.width) + "x" + Math.round(r.height) + ")");
      }
    }
  }

  const prefersDark = !!(window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches);
  const rootStyle = document.documentElement ? getComputedStyle(document.documentElement) : null;
  const bodyStyle = document.body ? getComputedStyle(document.body) : null;
  const wrapperEl = q("main, #__next, #root, #app, body > div:first-child");
  const wrapperStyle = wrapperEl ? getComputedStyle(wrapperEl) : null;
  const rootBg = rootStyle ? rootStyle.backgroundColor : "";
  const bodyBg = bodyStyle ? bodyStyle.backgroundColor : "";
  const bodyColor = bodyStyle ? bodyStyle.color : "";
  const wrapperBg = wrapperStyle ? wrapperStyle.backgroundColor : "";
  let effectiveBg = "ua-default";
  let bgSource = "ua-default";
  if (!isTransparent(bodyBg)) {
    effectiveBg = bodyBg;
    bgSource = "body";
  } else if (!isTransparent(rootBg)) {
    effectiveBg = rootBg;
    bgSource = "html";
  } else if (!isTransparent(wrapperBg)) {
    effectiveBg = wrapperBg;
    bgSource = "wrapper";
  }
  const effectiveFg = bodyColor || (rootStyle ? rootStyle.color : "");
  const colorScheme = rootStyle ? (rootStyle.colorScheme || "") : "";
  const theme = {
    prefersDark,
    rootBg,
    bodyBg,
    bodyColor,
    effectiveBg,
    effectiveFg,
    bgSource,
    colorScheme
  };

  /* WCAG 2.1/2.2 Color Contrast Checker */
  const uaBase = (prefersDark && /\bdark\b/i.test(colorScheme))
    ? { r: 18, g: 18, b: 18, a: 1 }
    : { r: 255, g: 255, b: 255, a: 1 };
  let pageRatio = null;
  const pageFgParsed = parseColor(effectiveFg);
  if (pageFgParsed) {
    let pageBgResolved = uaBase;
    if (bgSource !== "ua-default") {
      const pbg = parseColor(effectiveBg);
      if (pbg) pageBgResolved = compositeOver(pbg, uaBase);
    }
    const pageFgResolved = compositeOver(pageFgParsed, pageBgResolved);
    pageRatio = contrastRatio(pageFgResolved, pageBgResolved);
  }

  const skipTags = new Set(["SCRIPT", "STYLE", "NOSCRIPT", "TEMPLATE", "SVG", "TITLE"]);
  const hasDirectText = (el) => {
    const nodes = el.childNodes;
    if (!nodes) return false;
    for (let i = 0; i < nodes.length; i++) {
      if (nodes[i].nodeType === 3 && /\S/.test(nodes[i].nodeValue || "")) {
        return true;
      }
    }
    return false;
  };
  const isDisabledControl = (el) => {
    if (el.disabled === true) return true;
    if (el.closest && el.closest(":disabled, [aria-disabled='true']")) return true;
    return false;
  };
  const isHiddenOrSrOnly = (el, st, rect) => {
    if (!st || !rect) return true;
    if (st.display === "none" || st.visibility !== "visible") return true;
    if (el.hasAttribute("hidden") || (el.closest && el.closest("[hidden], [aria-hidden='true']"))) return true;
    if (rect.width <= 2 || rect.height <= 2) return true;
    if (rect.right <= 0 || rect.bottom <= 0) return true;
    const clip = (st.clip || "").replace(/\s+/g, "").toLowerCase();
    if (clip === "rect(0px,0px,0px,0px)" || clip === "rect(0,0,0,0)") return true;
    const clipPath = (st.clipPath || "").replace(/\s+/g, "").toLowerCase();
    if (clipPath === "inset(50%)") return true;
    return false;
  };
  const isBoldWeight = (fw) => {
    const s = String(fw || "").trim().toLowerCase();
    if (s === "bold" || s === "bolder") return true;
    const n = parseFloat(s);
    return !isNaN(n) && n >= 700;
  };

  let checkedCount = 0;
  let skippedCount = 0;
  let lowestRatio = null;
  let failCount = 0;
  const failures = [];
  const docEl = document.documentElement;
  const styleCache = new Map();
  const styleOf = (node) => {
    let cs = styleCache.get(node);
    if (!cs) {
      cs = getComputedStyle(node);
      styleCache.set(node, cs);
    }
    return cs;
  };
  const candidates = qa("body *");
  for (let idx = 0; idx < candidates.length; idx++) {
    const el = candidates[idx];
    const tag = el.tagName ? el.tagName.toUpperCase() : "";
    if (!tag || skipTags.has(tag)) continue;
    if (!hasDirectText(el)) continue;
    if (isDisabledControl(el)) continue;
    const elStyle = styleOf(el);
    const rect = el.getBoundingClientRect();
    if (isHiddenOrSrOnly(el, elStyle, rect)) continue;
    const bgClip = (elStyle.backgroundClip || elStyle.webkitBackgroundClip || "").toLowerCase();
    if (bgClip.includes("text")) {
      skippedCount++;
      continue;
    }

    /* Walk up ancestor chain for opacity & background layers + indeterminate bailout */
    const chain = [];
    let cur = el;
    let indeterminate = false;
    let effectiveOpacity = 1;
    while (cur && cur.nodeType === 1) {
      const cs = cur === el ? elStyle : styleOf(cur);
      const op = parseFloat(cs.opacity);
      if (!isNaN(op)) effectiveOpacity *= Math.max(0, Math.min(1, op));
      if (effectiveOpacity <= 0.001) {
        break;
      }
      const bgImg = (cs.backgroundImage || "none").trim().toLowerCase();
      const mixBlend = (cs.mixBlendMode || "normal").trim().toLowerCase();
      const backdrop = (cs.backdropFilter || cs.webkitBackdropFilter || "none").trim().toLowerCase();
      const curBg = parseColor(cs.backgroundColor);
      if (bgImg !== "none" || (mixBlend && mixBlend !== "normal")) {
        indeterminate = true;
        break;
      }
      if (backdrop && backdrop !== "none" && (!curBg || curBg.a < 0.99)) {
        indeterminate = true;
        break;
      }
      chain.push(curBg);
      if (cur === docEl) break;
      cur = cur.parentElement;
    }
    if (indeterminate) {
      skippedCount++;
      continue;
    }
    if (effectiveOpacity <= 0.001) continue;

    const fgParsed = parseColor(elStyle.color);
    if (!fgParsed) {
      skippedCount++;
      continue;
    }
    let resolvedBg = uaBase;
    for (let j = chain.length - 1; j >= 0; j--) {
      const layer = chain[j];
      if (layer && layer.a > 0.001) {
        resolvedBg = compositeOver(layer, resolvedBg);
      }
    }
    const fgEffective = { r: fgParsed.r, g: fgParsed.g, b: fgParsed.b, a: fgParsed.a * effectiveOpacity };
    const resolvedFg = compositeOver(fgEffective, resolvedBg);
    const ratio = contrastRatio(resolvedFg, resolvedBg);

    const fontSizePx = parseFloat(elStyle.fontSize) || 16;
    const isLarge = fontSizePx >= 24 || (isBoldWeight(elStyle.fontWeight) && fontSizePx >= 18.66);
    const required = isLarge ? 3.0 : 4.5;

    const textShadow = (elStyle.textShadow || "none").trim().toLowerCase();
    if (ratio < required && textShadow && textShadow !== "none") {
      skippedCount++;
      continue;
    }

    checkedCount++;
    if (lowestRatio === null || ratio < lowestRatio) lowestRatio = ratio;
    if (ratio < required) {
      failCount++;
      if (failures.length === 5 && ratio >= failures[4].ratio) continue;
      failures.push({
        selector: labelFor(el),
        text: (el.textContent || "").trim().replace(/\s+/g, " ").slice(0, 40),
        ratio,
        required,
        isLarge,
        fg: formatRgb(resolvedFg),
        bg: formatRgb(resolvedBg)
      });
      failures.sort((a, b) => a.ratio - b.ratio);
      if (failures.length > 5) failures.pop();
    }
  }
  const contrast = {
    pageRatio,
    checkedCount,
    skippedCount,
    failCount,
    lowestRatio,
    failures
  };
  const contrastMode = prefersDark ? "dark" : "light";
  const missingAltSamples = missingAlt.slice(0, 5).map((i) => i.getAttribute("src") || "(no src)");
  const brokenImageSamples = brokenImages.slice(0, 5).map((i) => i.getAttribute("src") || "(no src)");
  const emptyLinkSamples = emptyLinks.slice(0, 5).map(labelFor);
  const skippedLevelSamples = skippedLevels.slice(0, 5);
  const smallTapTargetSamples = smallTapTargets.slice(0, 5);

  const observations = [];
  const emit = (ruleId, kind, message, count, samples, extra = {}) => {
    observations.push({
      ruleId,
      kind,
      message,
      evidence: { count, samples: Array.isArray(samples) ? samples.slice(0, 5) : [], ...extra }
    });
  };
  if (botSignals.length > 0) emit("BH002", "challenge", "Possible anti-bot/challenge page: " + botSignals.join(", "), botSignals.length, botSignals);
  if (!title) emit("BH003", "title-missing", "Missing <title>", 1, []);
  else if (title.length > 65) emit("BH003", "title-long", "Long <title> (" + title.length + " chars)", 1, [title.length]);
  if (!description) emit("BH004", "description-missing", "Missing meta description", 1, []);
  if (robots.toLowerCase().includes("noindex")) emit("BH005", "noindex", "SEO trap: meta robots contains noindex (" + robots + ")", 1, [robots]);
  if (!lang) emit("BH006", "lang-missing", "Missing <html lang>", 1, []);
  if (!viewportMeta) emit("BH007", "viewport-missing", "Missing meta viewport", 1, []);
  if (h1s.length === 0) emit("BH008", "h1-missing", "Missing <h1>", 1, []);
  if (h1s.length > 1) emit("BH008", "h1-multiple", "Multiple <h1> tags (" + h1s.length + ")", h1s.length, [h1s.length]);
  if (skippedLevels.length > 0) emit("BH008", "heading-skip", "Skipped heading levels: " + skippedLevels.slice(0, 3).join(", "), skippedLevels.length, skippedLevelSamples);
  if (missingAlt.length > 0) emit("BH009", "alt-missing", missingAlt.length + " image(s) missing alt", missingAlt.length, missingAltSamples);
  if (brokenImages.length > 0) emit("BH010", "image-broken", brokenImages.length + " broken image(s) (naturalWidth=0)", brokenImages.length, brokenImageSamples);
  if (unlabeledButtons.length > 0) emit("BH011", "button-name", unlabeledButtons.length + " unlabeled button(s)", unlabeledButtons.length, unlabeledButtonSamples);
  if (unlabeledInputs.length > 0) emit("BH012", "input-name", unlabeledInputs.length + " unlabeled form input(s)", unlabeledInputs.length, unlabeledInputSamples);
  if (emptyLinks.length > 0) emit("BH013", "link-name-or-href", emptyLinks.length + " empty/placeholder link(s)", emptyLinks.length, emptyLinkSamples);
  if (overflowPx > 0) emit("BH014", "overflow", "Horizontal overflow +" + overflowPx + "px at " + innerWidth + "px viewport", 1, overflowOffenders, { overflowPx, innerWidth });
  if (smallTapTargets.length > 0) emit("BH015", "tap-size", smallTapTargets.length + " mobile tap target(s) under 24x24px", smallTapTargets.length, smallTapTargetSamples);
  if (contrast.failCount > 0) {
    emit(
      "BH016",
      "contrast-" + contrastMode,
      "Low color contrast (" + contrastMode + "): " + contrast.failCount
      + " text element(s) below WCAG AA (lowest " + contrast.lowestRatio.toFixed(2)
      + ":1 on " + contrast.failures[0].selector + ")",
      contrast.failCount,
      contrast.failures.slice(0, 5).map((f) => ({ selector: f.selector, ratio: f.ratio, required: f.required }))
    );
  }
  const warnings = observations.map((o) => o.message);

  return {
    seo: {
      title,
      titleLength: title.length,
      description,
      descriptionLength: description.length,
      robots,
      canonical,
      lang,
      viewportMeta,
      ogTitle,
      ogImage,
      jsonLdCount
    },
    headings: {
      h1Count: h1s.length,
      h1Text: h1s[0] ? (h1s[0].textContent || "").trim().slice(0, 80) : "",
      totalHeadings: headings.length,
      skippedLevels: skippedLevelSamples
    },
    landmarks: {
      hasMain: !!q("main, [role='main']"),
      hasNav: !!q("nav, [role='navigation']"),
      hasHeader: !!q("header, [role='banner']"),
      hasFooter: !!q("footer, [role='contentinfo']")
    },
    a11y: {
      totalImages: imgs.length,
      missingAltCount: missingAlt.length,
      missingAltSamples,
      brokenImagesCount: brokenImages.length,
      brokenImageSamples,
      unlabeledButtonsCount: unlabeledButtons.length,
      unlabeledButtonSamples,
      unlabeledInputsCount: unlabeledInputs.length,
      unlabeledInputSamples,
      totalLinks: links.length,
      emptyLinksCount: emptyLinks.length,
      smallTapTargetsCount: smallTapTargets.length,
      smallTapTargetSamples,
      contrast
    },
    layout: {
      innerWidth,
      scrollWidth,
      overflowPx,
      overflowOffenders
    },
    theme,
    botSignals,
    warnings,
    observations
  };
})()
