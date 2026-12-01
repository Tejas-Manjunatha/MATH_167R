/* =============================================================================
   tool/finder.js
   The Interactive Tool tab: search box, filters, map and results list for every
   New Orleans restaurant. The data is prepared in R (R/tool_data.R) and embedded
   in the page as JSON; this script only filters and draws it, so the website
   needs no server. Map drawing uses Leaflet 1.9.4.
   ============================================================================= */
(function () {
  "use strict";

  const root = document.getElementById("finder");
  const dataEl = document.getElementById("finder-data");
  if (!root || !dataEl) return;
  if (typeof L === "undefined") {
    root.textContent = "The map library could not load. Check your internet connection and reload the page.";
    root.classList.add("finder-error");
    return;
  }

  const { data: D, geo: GEO } = JSON.parse(dataEl.textContent);

  // ---------- Settings ----------
  // Map dots are coloured by Yelp stars with a one-hue ordinal ramp
  // (light -> dark), checked for step separation and contrast on the basemap.
  const RAMP = ["#6bb8c4", "#4199a8", "#2a7f8f", "#1d6470", "#10464c"];
  const RAMP_LABELS = ["2.5 or less", "3", "3.5", "4", "4.5 or 5"];
  const INK = "#10302f";
  const GOLD = "#c9a227";
  const PAGE = 40; // results shown per "Show more"
  const STAR_STEPS = [[0, "Any"], [3, "3+"], [3.5, "3.5+"], [4, "4+"], [4.5, "4.5+"]];
  const REVIEW_STEPS = [[0, "Any"], [10, "10+"], [50, "50+"], [100, "100+"], [500, "500+"]];

  const fmt = (n) => n.toLocaleString("en-US");
  const signed = (x) => (x > 0 ? "+" : x < 0 ? "−" : "") + Math.abs(x).toFixed(2);
  const fold = (s) => s.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase();
  const bucket = (s) => (s <= 2.5 ? 0 : s < 3.5 ? 1 : s < 4 ? 2 : s < 4.5 ? 3 : 4);
  const byNumber = (a, b) => Number(a) - Number(b);
  const FOOD = new Set(D.food);
  const FOCUS = new Set(D.focus);

  // Small DOM builder. Text always goes in as text nodes, never as HTML.
  function h(tag, attrs, ...kids) {
    const el = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) {
      if (v == null || v === false) continue;
      if (k === "class") el.className = v;
      else if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
      else el.setAttribute(k, v === true ? "" : v);
    }
    for (const kid of kids.flat()) {
      if (kid != null && kid !== false) el.append(kid instanceof Node ? kid : String(kid));
    }
    return el;
  }

  // ---------- Restaurants (columns -> one object per restaurant) ----------
  const C = D.r;
  const R = C.name.map((name, i) => {
    const cats = C.cats[i].map((k) => D.cats[k]);
    const r = {
      name, address: C.address[i] || "", zip: C.zip[i], ward: C.ward[i], hood: C.hood[i],
      lat: C.lat[i], lng: C.lng[i], stars: C.stars[i], reviews: C.reviews[i],
      open: C.open[i] === 1, group: C.group[i] === 1,
      score: C.score[i], rank: C.rank[i], elig: C.elig[i],
      cats, food: cats.filter((c) => FOOD.has(c)),
    };
    r.search = fold([name, r.address, cats.join(" "), r.hood || ""].join(" "));
    return r;
  });
  const uniq = (key) => [...new Set(R.map((r) => r[key]).filter((v) => v != null))];

  // Filterable dimensions. Within one dimension, choices combine with OR.
  const DIMS = {
    food: { label: "Food type", options: D.food.slice(), values: (r) => r.cats, name: (v) => v, searchable: true },
    zip: { label: "ZIP code", options: uniq("zip").sort(), values: (r) => (r.zip ? [r.zip] : []),
           name: (v) => "ZIP " + v, hint: (v) => D.zipNames[v] },
    ward: { label: "Ward", options: uniq("ward").sort(byNumber), values: (r) => (r.ward ? [r.ward] : []),
            name: (v) => "Ward " + v, hint: (v) => D.wardNames[v] },
    hood: { label: "Neighborhood", options: uniq("hood").sort((a, b) => a.localeCompare(b)),
            values: (r) => (r.hood ? [r.hood] : []), name: (v) => v, searchable: true },
  };
  const DIM_KEYS = Object.keys(DIMS);

  const SORTS = {
    score: { label: "Report's adjusted score",
             cmp: (a, b) => (a.rank ?? Infinity) - (b.rank ?? Infinity) || b.stars - a.stars || b.reviews - a.reviews },
    stars: { label: "Yelp stars", cmp: (a, b) => b.stars - a.stars || b.reviews - a.reviews },
    reviews: { label: "Most reviewed", cmp: (a, b) => b.reviews - a.reviews },
    name: { label: "Name (A–Z)", cmp: (a, b) => a.name.localeCompare(b.name) },
  };

  // ---------- Filter state ----------
  const defaults = () => ({
    q: "", terms: [], food: new Set(), zip: new Set(), ward: new Set(), hood: new Set(),
    minStars: 0, minReviews: 0, openOnly: true, rankedOnly: false, sort: "score",
  });
  let S = defaults();

  // Does a restaurant pass every filter? `skip` leaves one dimension out,
  // which gives the counts shown next to each choice in a dropdown.
  function passes(r, skip) {
    if (S.openOnly && !r.open) return false;
    if (S.rankedOnly && r.rank == null) return false;
    if (r.stars < S.minStars || r.reviews < S.minReviews) return false;
    if (S.terms.length && !S.terms.every((t) => r.search.includes(t))) return false;
    for (const k of DIM_KEYS) {
      if (k === skip || !S[k].size) continue;
      if (!DIMS[k].values(r).some((v) => S[k].has(v))) return false;
    }
    return true;
  }

  // ---------- Layout ----------
  root.textContent = "";
  const bar = h("div", { class: "finder-bar", role: "search" });
  const searchInput = h("input", {
    type: "search", class: "finder-search-input", placeholder: "Search a name, food or street…",
    "aria-label": "Search restaurants by name, food or street", autocomplete: "off",
  });
  bar.append(h("label", { class: "finder-search" }, searchInput));

  // Dropdown shell shared by every filter button
  let openDD = null;
  function makeShell(label) {
    const badge = h("span", { class: "fdrop-badge", hidden: true });
    const btn = h("button", { type: "button", class: "fdrop-btn", "aria-expanded": "false" },
      h("span", null, label), badge, h("span", { class: "fdrop-caret", "aria-hidden": "true" }));
    const panel = h("div", { class: "fdrop-panel", hidden: true, role: "group", "aria-label": label });
    const dd = { wrap: h("div", { class: "fdrop" }, btn, panel), btn, panel, badge, onOpen: null };
    btn.addEventListener("click", () => (openDD === dd ? closeDropdown() : openDropdown(dd)));
    return dd;
  }
  function openDropdown(dd) {
    closeDropdown();
    openDD = dd;
    dd.panel.hidden = false;
    dd.btn.setAttribute("aria-expanded", "true");
    dd.wrap.classList.add("is-open");
    if (dd.onOpen) dd.onOpen();
  }
  function closeDropdown(refocus) {
    if (!openDD) return;
    const dd = openDD;
    openDD = null;
    dd.panel.hidden = true;
    dd.btn.setAttribute("aria-expanded", "false");
    dd.wrap.classList.remove("is-open");
    if (refocus) dd.btn.focus();
  }
  function setBadge(dd, n) {
    dd.badge.hidden = !n;
    dd.badge.textContent = n;
    dd.wrap.classList.toggle("is-active", n > 0);
  }
  function panelFoot(onClear) {
    return h("div", { class: "fdrop-foot" },
      h("button", { type: "button", class: "fdrop-clear", onclick: () => { onClear(); update(); } }, "Clear"),
      h("button", { type: "button", class: "fdrop-done", onclick: () => closeDropdown(true) }, "Done"));
  }
  document.addEventListener("click", (e) => {
    if (openDD && !e.composedPath().includes(openDD.wrap)) closeDropdown();
  });
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && openDD) closeDropdown(true);
  });

  // Checkbox list for one dimension (food type, ZIP code, ward, neighborhood)
  function makeDimDropdown(key) {
    const dim = DIMS[key];
    const dd = makeShell(dim.label);
    const rows = new Map();
    let finder = null;
    if (dim.searchable) {
      finder = h("input", { type: "search", class: "fdrop-filter", placeholder: `Find a ${dim.label.toLowerCase()}…`,
                            "aria-label": `Find a ${dim.label.toLowerCase()}` });
      finder.addEventListener("input", () => {
        const t = fold(finder.value.trim());
        rows.forEach((row, v) => { row.el.hidden = Boolean(t) && !fold(dim.name(v)).includes(t); });
      });
      dd.panel.append(finder);
    }
    if (key === "food") {
      dd.panel.append(
        h("button", { type: "button", class: "fdrop-preset", onclick: () => { S.food = new Set(D.focus); update(); } },
          "The report's focus: ", h("strong", null, D.focus.join(", "))),
        h("p", { class: "fdrop-note" }, "Choosing several types shows restaurants with any of them."));
    }
    const list = h("div", { class: "fdrop-list" });
    for (const v of dim.options) {
      const cb = h("input", { type: "checkbox" });
      cb.addEventListener("change", () => { cb.checked ? S[key].add(v) : S[key].delete(v); update(); });
      const count = h("span", { class: "fdrop-n" });
      const hint = dim.hint ? dim.hint(v) : null;
      const el = h("label", { class: "fdrop-opt" }, cb,
        h("span", { class: "fdrop-opt-text" }, h("span", null, dim.name(v)), hint ? h("span", { class: "fdrop-hint" }, hint) : null),
        count);
      rows.set(v, { el, cb, count });
      list.append(el);
    }
    dd.panel.append(list, panelFoot(() => S[key].clear()));
    dd.onOpen = () => {
      if (!finder) return;
      finder.value = "";
      rows.forEach((row) => { row.el.hidden = false; });
      finder.focus();
    };
    dd.rows = rows;
    return dd;
  }

  // Rating dropdown: minimum stars, minimum reviews, report-ranked only
  function makeRatingDropdown() {
    const dd = makeShell("Rating");
    const segment = (title, steps, key, suffix) => {
      const btns = steps.map(([v, label]) =>
        h("button", { type: "button", class: "fseg-btn", "aria-pressed": "false",
                      "aria-label": v ? `${label} ${suffix}` : `Any number of ${suffix}`,
                      onclick: () => { S[key] = v; update(); } }, label));
      dd.panel.append(h("div", { class: "fdrop-section" },
        h("div", { class: "fdrop-label" }, title), h("div", { class: "fseg", role: "group", "aria-label": title }, btns)));
      return () => btns.forEach((b, j) => b.setAttribute("aria-pressed", String(steps[j][0] === S[key])));
    };
    const syncStars = segment("Minimum Yelp stars", STAR_STEPS, "minStars", "stars");
    const syncReviews = segment("Minimum Yelp reviews", REVIEW_STEPS, "minReviews", "reviews");
    const ranked = h("input", { type: "checkbox" });
    ranked.addEventListener("change", () => { S.rankedOnly = ranked.checked; update(); });
    dd.panel.append(
      h("label", { class: "fdrop-check" }, ranked,
        h("span", null, h("strong", null, "Ranked in the report only"),
          h("span", { class: "fdrop-hint" },
            `The ${D.meta.ranked} open Seafood, Cajun/Creole and Southern restaurants with ` +
            `${D.meta.min_eligible_reviews}+ reviews from experienced reviewers`))),
      panelFoot(() => { S.minStars = 0; S.minReviews = 0; S.rankedOnly = false; }));
    dd.sync = () => {
      syncStars();
      syncReviews();
      ranked.checked = S.rankedOnly;
      setBadge(dd, (S.minStars > 0) + (S.minReviews > 0) + S.rankedOnly);
    };
    return dd;
  }

  const dropdowns = {};
  for (const k of DIM_KEYS) {
    dropdowns[k] = makeDimDropdown(k);
    bar.append(dropdowns[k].wrap);
  }
  const ratingDD = makeRatingDropdown();
  bar.append(ratingDD.wrap);

  const openCb = h("input", { type: "checkbox", role: "switch", checked: true });
  openCb.addEventListener("change", () => { S.openOnly = openCb.checked; update(); });
  bar.append(
    h("label", { class: "fswitch", title: `Open as of the Yelp snapshot (${D.meta.last_review})` },
      openCb, h("span", { class: "fswitch-track", "aria-hidden": "true" }), h("span", null, "Open only")),
    h("button", { type: "button", class: "finder-reset", onclick: resetAll }, "Reset"));

  // Status line: match count, removable filter chips, zoom button
  const countEl = h("strong");
  const countOf = h("span");
  const chipsEl = h("div", { class: "finder-chips" });
  const fitBtn = h("button", { type: "button", class: "finder-fit", onclick: fitToResults }, "Zoom map to results");
  const status = h("div", { class: "finder-status" },
    h("div", { class: "finder-count", "aria-live": "polite" }, countEl, countOf), chipsEl, fitBtn);

  // Map and results list
  const mapEl = h("div", { class: "finder-map", role: "region", "aria-label": "Map of matching restaurants" });
  const listEl = h("ol", { class: "finder-results" });
  const moreBtn = h("button", { type: "button", class: "finder-more", hidden: true, onclick: () => renderList(false) });
  const sortSel = h("select", { class: "finder-sort", "aria-label": "Sort results" },
    Object.entries(SORTS).map(([k, s]) => h("option", { value: k }, s.label)));
  sortSel.addEventListener("change", () => { S.sort = sortSel.value; renderList(true); });
  const scrollEl = h("div", { class: "finder-scroll" }, listEl, moreBtn);
  const side = h("div", { class: "finder-side", role: "region", "aria-label": "Matching restaurants" },
    h("div", { class: "finder-side-head" }, h("span", { class: "finder-side-title" }, "Results"),
      h("label", { class: "finder-sort-wrap" }, "Sort by", sortSel)),
    scrollEl);

  root.append(bar, status,
    h("div", { class: "finder-main" }, h("div", { class: "finder-map-wrap" }, mapEl), side));

  // ---------- Map ----------
  // One canvas renderer draws the boundaries and the dots; `tolerance` makes
  // each dot easier to hover and click than its painted size.
  const renderer = L.canvas({ padding: 0.3, tolerance: 6 });
  const map = L.map(mapEl, { renderer, zoomSnap: 0.5, minZoom: 10, maxZoom: 19, scrollWheelZoom: false });
  // Esri's light gray basemap (no API key needed). Street and place labels
  // sit in their own pane, above the base but below the boundaries and dots.
  const ESRI = "https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/";
  map.createPane("labels").style.zIndex = 350;
  map.getPane("labels").style.pointerEvents = "none";
  L.tileLayer(ESRI + "World_Light_Gray_Base/MapServer/tile/{z}/{y}/{x}", {
    maxNativeZoom: 16, maxZoom: 19,
    attribution: 'Tiles &copy; <a href="https://www.esri.com">Esri</a> &mdash; Esri, HERE, Garmin, ' +
                 '&copy; OpenStreetMap contributors',
  }).addTo(map);
  L.tileLayer(ESRI + "World_Light_Gray_Reference/MapServer/tile/{z}/{y}/{x}", {
    maxNativeZoom: 16, maxZoom: 19, pane: "labels",
  }).addTo(map);
  // Scroll-wheel zoom only after the reader clicks the map, so scrolling the
  // page never gets trapped inside it.
  map.on("click focus", () => map.scrollWheelZoom.enable());
  mapEl.addEventListener("mouseleave", () => map.scrollWheelZoom.disable());

  L.geoJSON(GEO.city, {
    interactive: false,
    style: { color: INK, weight: 1.5, opacity: 0.55, dashArray: "5 5", fill: false },
  }).addTo(map);

  // Boundary layers. Clicking an area adds it to (or removes it from) the filter.
  const AREAS = {
    zip: { label: "ZIP codes", geo: GEO.zip, prop: "zcta" },
    ward: { label: "Wards", geo: GEO.ward, prop: "ward" },
    hood: { label: "Neighborhoods", geo: GEO.hood, prop: "neighborhood" },
    none: { label: "None" },
  };
  const AREA_IDLE = { color: INK, weight: 1, opacity: 0.4, fill: true, fillColor: GOLD, fillOpacity: 0 };
  const AREA_PICKED = { color: "#8a6d12", weight: 2.2, opacity: 0.95, fill: true, fillColor: GOLD, fillOpacity: 0.18 };
  let areaKey = "zip";
  let areaLayer = null;
  let areaBtns = [];
  let infoEl = null;
  let lastPopupClose = 0;

  const areaValue = (layer) => String(layer.feature.properties[AREAS[areaKey].prop]);
  const areaStyle = (v) => (S[areaKey] && S[areaKey].has(v) ? AREA_PICKED : AREA_IDLE);

  function setAreaLayer(key) {
    if (areaLayer) map.removeLayer(areaLayer);
    areaLayer = null;
    areaKey = key;
    areaBtns.forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.k === key)));
    resetInfo();
    const cfg = AREAS[key];
    if (!cfg.geo) return;
    areaLayer = L.geoJSON(cfg.geo, {
      style: (f) => areaStyle(String(f.properties[cfg.prop])),
      onEachFeature: (f, layer) => {
        const v = String(f.properties[cfg.prop]);
        layer.on("mouseover", () => { layer.setStyle({ weight: 2.6, opacity: 0.95 }); showInfo(key, v); });
        layer.on("mouseout", () => layer.setStyle(areaStyle(v)));
        layer.on("click", () => {
          if (Date.now() - lastPopupClose < 400) return; // that click only closed a popup
          S[key].has(v) ? S[key].delete(v) : S[key].add(v);
          update();
          showInfo(key, v);
        });
      },
    }).addTo(map);
    areaLayer.bringToBack();
  }
  function styleAreas() {
    if (areaLayer) areaLayer.eachLayer((l) => l.setStyle(areaStyle(areaValue(l))));
  }
  function resetInfo() {
    if (!infoEl) return;
    infoEl.textContent = areaKey === "none" ? "Boundaries are hidden." : "Hover over an area to see its name. Click it to filter.";
  }
  function showInfo(key, v) {
    if (!infoEl) return;
    const dim = DIMS[key];
    let n = 0;
    for (const r of R) if (passes(r, key) && dim.values(r).includes(v)) n++;
    const hint = dim.hint ? dim.hint(v) : null;
    infoEl.textContent = "";
    infoEl.append(h("strong", null, dim.name(v)), hint ? h("span", { class: "finder-info-hint" }, hint) : null,
      h("span", { class: "finder-info-n" },
        `${fmt(n)} matching restaurant${n === 1 ? "" : "s"} · click to ${S[key].has(v) ? "remove the filter" : "filter"}`));
  }

  const areaCtl = L.control({ position: "topright" });
  areaCtl.onAdd = () => {
    areaBtns = Object.entries(AREAS).map(([k, cfg]) =>
      h("button", { type: "button", class: "fseg-btn", "data-k": k, "aria-pressed": String(k === areaKey),
                    onclick: () => setAreaLayer(k) }, cfg.label));
    infoEl = h("div", { class: "finder-info" });
    const div = h("div", { class: "finder-mapctl" }, h("div", { class: "fdrop-label" }, "Boundaries"),
      h("div", { class: "fseg fseg-sm", role: "group", "aria-label": "Boundaries shown on the map" }, areaBtns), infoEl);
    L.DomEvent.disableClickPropagation(div);
    L.DomEvent.disableScrollPropagation(div);
    return div;
  };
  areaCtl.addTo(map);
  mapEl.addEventListener("mouseleave", resetInfo);

  const legend = L.control({ position: "bottomleft" });
  legend.onAdd = () => h("div", { class: "finder-legend" },
    h("div", { class: "fdrop-label" }, "Yelp stars"),
    RAMP.slice().reverse().map((c, j) => h("div", { class: "lg-item" },
      h("span", { class: "lg-dot", style: "background:" + c }), RAMP_LABELS[RAMP.length - 1 - j])),
    h("div", { class: "lg-item lg-closed" }, h("span", { class: "lg-dot hollow" }), "Closed"));
  legend.addTo(map);

  // Restaurant dots (drawn lowest-rated first, so the best sit on top)
  let activeR = null;
  function dotStyle(r, hi) {
    const c = RAMP[bucket(r.stars)];
    return {
      radius: hi ? 9 : 6, weight: hi ? 3 : 2, opacity: 1,
      color: hi ? INK : r.open ? "#ffffff" : c,
      fillColor: c, fillOpacity: r.open ? 1 : 0.25,
    };
  }
  function highlight(r, on) {
    if (!on && r === activeR) return;
    r.marker.setStyle(dotStyle(r, on));
    if (on) r.marker.bringToFront();
    if (r.item) r.item.classList.toggle("is-hover", on);
  }
  const dotLayer = L.layerGroup().addTo(map);
  for (const r of R) {
    const m = L.circleMarker([r.lat, r.lng], dotStyle(r, false));
    m.bindTooltip(() => h("span", null, h("strong", null, r.name), ` · ★ ${r.stars.toFixed(1)}`),
                  { direction: "top", offset: [0, -7], className: "finder-tip" });
    // Top padding keeps an open popup clear of the "Boundaries" box
    m.bindPopup(() => popupContent(r), {
      maxWidth: 300, minWidth: 250, className: "finder-popup",
      autoPanPaddingTopLeft: [20, 150], autoPanPaddingBottomRight: [20, 20],
    });
    m.on("mouseover", () => highlight(r, true));
    m.on("mouseout", () => highlight(r, false));
    m.on("popupopen", () => {
      if (activeR && activeR !== r) { const prev = activeR; activeR = null; highlight(prev, false); }
      activeR = r;
      m.closeTooltip();
      highlight(r, true);
      if (r.item) r.item.classList.add("is-active");
    });
    m.on("popupclose", () => {
      lastPopupClose = Date.now();
      if (activeR === r) activeR = null;
      highlight(r, false);
      if (r.item) r.item.classList.remove("is-active");
    });
    r.marker = m;
    r.onMap = false;
  }

  const where = (r) => [r.hood, r.zip ? "ZIP " + r.zip : null, r.ward ? "Ward " + r.ward : null].filter(Boolean).join(" · ");
  const mapsUrl = (r) => "https://www.google.com/maps/search/?api=1&query=" +
    encodeURIComponent([r.name, r.address, "New Orleans, LA"].filter(Boolean).join(", "));

  function reportNote(r) {
    if (r.rank != null) {
      return h("div", { class: "fp-report" },
        h("strong", null, `#${r.rank} of ${D.meta.ranked}`), " in the report · adjusted score ",
        h("strong", null, signed(r.score)), ` stars, from ${fmt(r.elig)} reviews by experienced reviewers`);
    }
    if (r.group) {
      return h("div", { class: "fp-report muted" }, "In the report's group but not ranked: " +
        (r.open ? `fewer than ${D.meta.min_eligible_reviews} reviews from experienced reviewers.` : "closed."));
    }
    return null;
  }
  function popupContent(r) {
    const chips = r.food.concat(r.cats.filter((c) => !FOOD.has(c))).slice(0, 8);
    return h("div", { class: "fp" },
      h("div", { class: "fp-name" }, r.name),
      h("div", { class: "fp-meta" }, h("span", { class: "fp-stars" }, `★ ${r.stars.toFixed(1)}`),
        ` · ${fmt(r.reviews)} Yelp reviews · `,
        h("span", { class: r.open ? "fp-open" : "fp-closed" }, r.open ? "Open" : "Closed")),
      h("div", { class: "fp-addr" }, r.address ? `${r.address}, New Orleans` : "New Orleans"),
      h("div", { class: "fp-where" }, where(r)),
      chips.length ? h("div", { class: "fp-chips" },
        chips.map((c) => h("span", { class: "fp-chip" + (FOCUS.has(c) ? " focus" : "") }, c))) : null,
      reportNote(r),
      h("a", { class: "fp-link", href: mapsUrl(r), target: "_blank", rel: "noopener" }, "Open in Google Maps ↗"));
  }

  // ---------- Results list ----------
  let filtered = [];
  let sorted = [];
  let shown = 0;
  function listItem(r) {
    const btn = h("button", { type: "button", class: "fr-item" + (r === activeR ? " is-active" : "") },
      h("span", { class: "fr-dot" + (r.open ? "" : " closed"), style: "--dot:" + RAMP[bucket(r.stars)], "aria-hidden": "true" }),
      h("span", { class: "fr-body" },
        h("span", { class: "fr-top" }, h("span", { class: "fr-name" }, r.name),
          r.rank != null ? h("span", { class: "fr-badge" }, "Report #" + r.rank) : null,
          r.open ? null : h("span", { class: "fr-badge closed" }, "Closed")),
        h("span", { class: "fr-meta" }, h("span", { class: "fr-stars" }, `★ ${r.stars.toFixed(1)}`),
          ` · ${fmt(r.reviews)} reviews` + (r.food.length ? " · " + r.food.slice(0, 3).join(", ") : "")),
        h("span", { class: "fr-where" }, where(r))));
    btn.addEventListener("mouseenter", () => highlight(r, true));
    btn.addEventListener("mouseleave", () => highlight(r, false));
    btn.addEventListener("focus", () => highlight(r, true));
    btn.addEventListener("blur", () => highlight(r, false));
    btn.addEventListener("click", () => focusRestaurant(r));
    r.item = btn;
    return h("li", null, btn);
  }
  function renderList(reset) {
    if (reset) {
      for (const r of sorted) r.item = null;
      sorted = filtered.slice().sort(SORTS[S.sort].cmp);
      shown = 0;
      listEl.textContent = "";
      scrollEl.scrollTop = 0;
      if (!sorted.length) {
        listEl.append(h("li", { class: "finder-empty" }, "No restaurants match these filters. ",
          h("button", { type: "button", onclick: resetAll }, "Reset filters")));
      }
    }
    const next = sorted.slice(shown, shown + PAGE);
    const frag = document.createDocumentFragment();
    next.forEach((r) => frag.append(listItem(r)));
    listEl.append(frag);
    shown += next.length;
    const rest = sorted.length - shown;
    moreBtn.hidden = rest <= 0;
    moreBtn.textContent = `Show ${fmt(Math.min(PAGE, rest))} more of ${fmt(rest)}`;
  }
  function focusRestaurant(r) {
    if (window.matchMedia("(max-width: 960px)").matches) mapEl.scrollIntoView({ behavior: "smooth", block: "center" });
    const z = Math.max(map.getZoom(), 16);
    if (map.getZoom() >= 16 && map.getBounds().pad(-0.15).contains([r.lat, r.lng])) {
      r.marker.openPopup();
      return;
    }
    // Aim a little north of the restaurant: its popup opens upward, and this
    // leaves room for it below the "Boundaries" box.
    const target = map.unproject(map.project([r.lat, r.lng], z).subtract([0, 120]), z);
    map.once("moveend", () => r.marker.openPopup());
    map.flyTo(target, z, { duration: 0.7 });
  }
  function fitToResults() {
    if (!filtered.length) return;
    map.fitBounds(L.latLngBounds(filtered.map((r) => [r.lat, r.lng])), { padding: [40, 40], maxZoom: 16 });
  }

  // ---------- Status line and dropdown counts ----------
  function renderStatus() {
    countEl.textContent = fmt(filtered.length);
    countOf.textContent = ` of ${fmt(S.openOnly ? D.meta.open : D.meta.restaurants)} ${S.openOnly ? "open " : ""}restaurants`;
    chipsEl.textContent = "";
    const chip = (text, remove) => chipsEl.append(
      h("button", { type: "button", class: "fchip", "aria-label": "Remove filter: " + text,
                    onclick: () => { remove(); update(); } }, text, h("span", { class: "fchip-x", "aria-hidden": "true" }, "×")));
    if (S.q) chip(`“${S.q}”`, () => { S.q = ""; S.terms = []; searchInput.value = ""; });
    for (const k of DIM_KEYS) for (const v of S[k]) chip(DIMS[k].name(v), () => S[k].delete(v));
    if (S.minStars) chip(`${S.minStars}+ stars`, () => { S.minStars = 0; });
    if (S.minReviews) chip(`${fmt(S.minReviews)}+ reviews`, () => { S.minReviews = 0; });
    if (S.rankedOnly) chip("Ranked in the report", () => { S.rankedOnly = false; });
    fitBtn.disabled = !filtered.length;
  }
  function renderFacets() {
    for (const k of DIM_KEYS) {
      const counts = new Map();
      for (const r of R) {
        if (!passes(r, k)) continue;
        for (const v of DIMS[k].values(r)) counts.set(v, (counts.get(v) || 0) + 1);
      }
      dropdowns[k].rows.forEach((row, v) => {
        const n = counts.get(v) || 0;
        row.count.textContent = fmt(n);
        row.cb.checked = S[k].has(v);
        row.el.classList.toggle("is-empty", n === 0 && !S[k].has(v));
      });
      setBadge(dropdowns[k], S[k].size);
    }
    ratingDD.sync();
  }

  // ---------- Update everything from the filter state ----------
  function update() {
    filtered = [];
    let added = false;
    for (const r of R) {
      const ok = passes(r);
      if (ok) filtered.push(r);
      if (ok && !r.onMap) { dotLayer.addLayer(r.marker); r.onMap = true; added = true; }
      else if (!ok && r.onMap) { dotLayer.removeLayer(r.marker); r.onMap = false; }
    }
    if (added) filtered.forEach((r) => r.marker.bringToFront()); // keep best-rated on top
    if (activeR && !activeR.onMap) activeR = null;
    renderStatus();
    renderFacets();
    styleAreas();
    renderList(true);
  }
  function resetAll() {
    S = defaults();
    searchInput.value = "";
    openCb.checked = true;
    sortSel.value = S.sort;
    update();
  }

  let typing = null;
  searchInput.addEventListener("input", () => {
    clearTimeout(typing);
    typing = setTimeout(() => {
      S.q = searchInput.value.trim();
      S.terms = fold(S.q).split(/\s+/).filter(Boolean);
      update();
    }, 150);
  });

  // ---------- Start ----------
  setAreaLayer("zip");
  update();
  const quantile = (xs, p) => xs.slice().sort((a, b) => a - b)[Math.floor(p * (xs.length - 1))];
  const lats = R.map((r) => r.lat);
  const lngs = R.map((r) => r.lng);
  map.fitBounds([[quantile(lats, 0.02), quantile(lngs, 0.02)], [quantile(lats, 0.98), quantile(lngs, 0.98)]],
                { padding: [16, 16] });
  if ("ResizeObserver" in window) new ResizeObserver(() => map.invalidateSize()).observe(mapEl);
})();
