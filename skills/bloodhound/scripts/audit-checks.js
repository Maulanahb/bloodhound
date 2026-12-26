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
    const txt = (el.textContent || "").trim();
    if (txt) return txt;
    const aria = (el.getAttribute && (el.getAttribute("aria-label") || "").trim()) || "";
    if (aria) return aria;
    const imgAlt = el.querySelector ? el.querySelector("img[alt]") : null;
    if (imgAlt) {
      const alt = (imgAlt.getAttribute("alt") || "").trim();
      if (alt) return alt;
    }
    return "";
  };
  const labelAccessibleText = (lbl) => {
    if (!lbl) return "";
    const aria = (lbl.getAttribute("aria-label") || "").trim();
    if (aria) return aria;
    const clone = lbl.cloneNode(true);
    if (clone.querySelectorAll) {
      for (const ctrl of Array.from(clone.querySelectorAll("input, select, textarea"))) {
        ctrl.remove();
      }
    }
    const txt = (clone.textContent || "").trim();
    if (txt) return txt;
    const imgAlt = lbl.querySelector("img[alt]");
    if (imgAlt) {
      const alt = (imgAlt.getAttribute("alt") || "").trim();
      if (alt) return alt;
    }
    return "";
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
  const isTransparent = (c) => {
    if (!c) return true;
    const s = String(c).trim().toLowerCase();
    return !s || s === "transparent" || /^rgba\(\s*0\s*,\s*0\s*,\s*0\s*,\s*0(?:\.0+)?\s*\)$/.test(s) || /^rgba?\([^,]+,[^,]+,[^,]+,\s*0(?:\.0+)?\s*\)$/.test(s);
  };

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
  const unlabeledButtons = buttons.filter((b) => {
    const txt = elText(b);
    const ariaBy = hasValidAriaLabelledBy(b);
    const ttl = (b.getAttribute("title") || "").trim();
    return !txt && !ariaBy && !ttl;
  });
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
    const txt = (a.textContent || "").trim();
    const aria = (a.getAttribute("aria-label") || "").trim();
    const badHref = !href || href === "#" || href.toLowerCase().startsWith("javascript:");
    const badText = !txt && !aria && !a.querySelector("img[alt]");
    return badHref || badText;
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
    prefersDark: !!(window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches),
    rootBg,
    bodyBg,
    bodyColor,
    effectiveBg,
    effectiveFg,
    bgSource,
    colorScheme
  };

  const warnings = [];
  if (botSignals.length > 0) warnings.push("Possible anti-bot/challenge page: " + botSignals.join(", "));
  if (!title) warnings.push("Missing <title>");
  else if (title.length > 65) warnings.push("Long <title> (" + title.length + " chars)");
  if (!description) warnings.push("Missing meta description");
  if (robots.toLowerCase().includes("noindex")) warnings.push("SEO trap: meta robots contains noindex (" + robots + ")");
  if (!lang) warnings.push("Missing <html lang>");
  if (!viewportMeta) warnings.push("Missing meta viewport");
  if (h1s.length === 0) warnings.push("Missing <h1>");
  if (h1s.length > 1) warnings.push("Multiple <h1> tags (" + h1s.length + ")");
  if (skippedLevels.length > 0) warnings.push("Skipped heading levels: " + skippedLevels.slice(0, 3).join(", "));
  if (missingAlt.length > 0) warnings.push(missingAlt.length + " image(s) missing alt");
  if (brokenImages.length > 0) warnings.push(brokenImages.length + " broken image(s) (naturalWidth=0)");
  if (unlabeledButtons.length > 0) warnings.push(unlabeledButtons.length + " unlabeled button(s)");
  if (unlabeledInputs.length > 0) warnings.push(unlabeledInputs.length + " unlabeled form input(s)");
  if (emptyLinks.length > 0) warnings.push(emptyLinks.length + " empty/placeholder link(s)");
  if (overflowPx > 0) warnings.push("Horizontal overflow +" + overflowPx + "px at " + innerWidth + "px viewport");
  if (smallTapTargets.length > 0) warnings.push(smallTapTargets.length + " mobile tap target(s) under 24x24px");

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
      skippedLevels: skippedLevels.slice(0, 5)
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
      missingAltSamples: missingAlt.slice(0, 5).map((i) => i.getAttribute("src") || "(no src)"),
      brokenImagesCount: brokenImages.length,
      brokenImageSamples: brokenImages.slice(0, 5).map((i) => i.getAttribute("src") || "(no src)"),
      unlabeledButtonsCount: unlabeledButtons.length,
      unlabeledButtonSamples,
      unlabeledInputsCount: unlabeledInputs.length,
      unlabeledInputSamples,
      totalLinks: links.length,
      emptyLinksCount: emptyLinks.length,
      smallTapTargetsCount: smallTapTargets.length,
      smallTapTargetSamples: smallTapTargets.slice(0, 5)
    },
    layout: {
      innerWidth,
      scrollWidth,
      overflowPx,
      overflowOffenders
    },
    theme,
    botSignals,
    warnings
  };
})()
