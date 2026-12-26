window.__DIFF_READY = false;
function runDiff() {
  if (window.__DIFF_READY) return;
  const cfg = JSON.parse(document.getElementById("cfg").textContent);
  const a = document.getElementById("a");
  const b = document.getElementById("b");
  const w = Math.max(a.naturalWidth, b.naturalWidth);
  const h = Math.max(a.naturalHeight, b.naturalHeight);
  const ca = document.createElement("canvas"); ca.width = w; ca.height = h;
  const cb = document.createElement("canvas"); cb.width = w; cb.height = h;
  const cd = document.createElement("canvas"); cd.width = w; cd.height = h;
  const xa = ca.getContext("2d"); xa.drawImage(a, 0, 0);
  const xb = cb.getContext("2d"); xb.drawImage(b, 0, 0);
  const xd = cd.getContext("2d");
  const da = xa.getImageData(0, 0, w, h).data;
  const db = xb.getImageData(0, 0, w, h).data;
  const out = xd.createImageData(w, h);
  const dd = out.data;

  // Overlap-safe mask: 0 = compare, 1 = ignored interior, 2 = 1px ignored border
  const total = w * h;
  const mask = new Uint8Array(total);
  const rawRegions = Array.isArray(cfg.ignore) ? cfg.ignore : [];
  const appliedRegions = [];
  for (const r of rawRegions) {
    const x0 = Math.max(0, Math.min(w, r.x | 0));
    const y0 = Math.max(0, Math.min(h, r.y | 0));
    const x1 = Math.max(0, Math.min(w, (r.x | 0) + (r.width | 0)));
    const y1 = Math.max(0, Math.min(h, (r.y | 0) + (r.height | 0)));
    if (x1 <= x0 || y1 <= y0) continue;
    appliedRegions.push({ x: x0, y: y0, width: x1 - x0, height: y1 - y0 });
    for (let y = y0; y < y1; y++) {
      const isEdgeY = (y === y0 || y === y1 - 1);
      const rowOff = y * w;
      for (let x = x0; x < x1; x++) {
        const idx = rowOff + x;
        const isEdge = isEdgeY || x === x0 || x === x1 - 1;
        if (isEdge) mask[idx] = 2;
        else if (mask[idx] === 0) mask[idx] = 1;
      }
    }
  }

  const thr = Number(cfg.thr);
  let ignored = 0, changed = 0, minX = w, minY = h, maxX = -1, maxY = -1;
  for (let y = 0; y < h; y++) {
    const rowOff = y * w;
    for (let x = 0; x < w; x++) {
      const idx = rowOff + x;
      const i = idx * 4;
      const m = mask[idx];
      if (m > 0) {
        ignored++;
        if (m === 2) {
          dd[i] = 0; dd[i+1] = 210; dd[i+2] = 255; dd[i+3] = 255;
        } else if ((x + y) % 8 === 0) {
          dd[i] = 0; dd[i+1] = 150; dd[i+2] = 190; dd[i+3] = 255;
        } else {
          dd[i] = Math.round(da[i] * 0.25);
          dd[i+1] = Math.min(255, Math.round(da[i+1] * 0.25) + 35);
          dd[i+2] = Math.min(255, Math.round(da[i+2] * 0.25) + 55);
          dd[i+3] = 255;
        }
        continue;
      }
      const diff = Math.max(
        Math.abs(da[i] - db[i]),
        Math.abs(da[i+1] - db[i+1]),
        Math.abs(da[i+2] - db[i+2]),
        Math.abs(da[i+3] - db[i+3])
      );
      if (diff > thr) {
        changed++;
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
        dd[i] = 255; dd[i+1] = 0; dd[i+2] = 170; dd[i+3] = 255;
      } else {
        dd[i] = Math.round(da[i] * 0.62);
        dd[i+1] = Math.round(da[i+1] * 0.62);
        dd[i+2] = Math.round(da[i+2] * 0.62);
        dd[i+3] = 255;
      }
    }
  }
  xd.putImageData(out, 0, 0);
  const compared = total - ignored;
  const pct = compared > 0 ? changed * 100 / compared : 0;
  const box = changed > 0 ? { x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1 } : null;
  const exceeded = cfg.failOver !== "" && pct > parseFloat(cfg.failOver);
  window.__DIFF_REPORT = {
    width: w, height: h,
    leftSize: a.naturalWidth + "x" + a.naturalHeight,
    rightSize: b.naturalWidth + "x" + b.naturalHeight,
    sizeMismatch: (a.naturalWidth !== b.naturalWidth || a.naturalHeight !== b.naturalHeight),
    threshold: thr,
    totalPixels: total,
    ignoredRegions: appliedRegions,
    ignoredPixels: ignored,
    comparedPixels: compared,
    changedPixels: changed,
    diffPercent: pct,
    changedBox: box,
    exceeded
  };
  window.__DIFF_B64 = cd.toDataURL("image/png").replace(/^data:image\/png;base64,/, "");
  window.__DIFF_READY = true;
}
if (document.readyState === "complete") runDiff();
else window.addEventListener("load", runDiff);
