// Filter engine. Runs in an isolated content world at document start, on the site's own hosts only.
// Every failure path ends in "not hidden". Reads no page data beyond tier-3 label comparison.
window.__nel = (() => {
  'use strict';

  // Route classes that never receive a rule unless the rule names them; the first group, not even then.
  const NEVER = ['auth', 'settings', 'other'];
  const ONLY_IF_NAMED = ['dm'];

  const PROTECTED = 'main, [role="main"], nav, form, input, textarea, select, [contenteditable]';
  const FORBIDDEN_TYPES = ['html', 'body', 'main', 'nav', 'form', 'input', 'textarea', 'select', '*'];
  const BLOCK_CURTAIN_MS = 1500;
  const FALLBACK_LIFT_MS = 3000;
  const FALLBACK_EVERY_MS = 10000;
  const MAX_CURTAIN_MS = 15000;
  const WATCHDOG_MS = [4000, 12000];
  const MIN_MAIN_HEIGHT = 50;
  const STATS_EVERY_MS = 3000;
  const UNMUTE_MS = 1000;
  const MIN_VIDEO_PX = 40;
  const FEED_WAIT_MS = 500;      // between two requests for more posts
  const FEED_MAX_IDLE = 10;      // requests in a row that brought nothing
  const FEED_MAX_HIDDEN = 12;    // batches in a row with only hidden posts
  const GONE = 'display: none !important';
  // Instagram measures its posts to place the rest and to drop the ones far away. One without a box is never
  // measured, so a hidden post keeps a box of one pixel (section 24).
  const COLLAPSED = 'visibility: hidden !important; height: 1px !important; min-height: 0 !important; '
    + 'margin: 0 !important; padding: 0 !important; border: 0 !important; overflow: hidden !important';
  const FEED_ITEM = ':is(article, div:has(> article) > *)';
  const CARRY_SOUND = ['stories']; // one unmute lasts while these pages follow one another

  const packs = {};
  let config = null;
  let routes = [];
  let enabled = new Set();
  let sheet = null;

  let key = null;            // pathname + search of the current route
  let path = '';
  let cls = 'other';
  let blocked = false;
  let lifted = false;        // blocked-route curtain given up for this route
  let paused = false;
  let watchdogOff = false;   // the user resumed filters after a trip on this route
  let soundCarried = false;  // the user turned the sound on in a CARRY_SOUND route

  let domRules = [];         // tier 2 and 3 rules active on this route
  const running = new Map(); // rule id -> { rule, handle }
  const curtains = new Map(); // filter -> timer
  const dead = new Set();
  const errors = new Map();
  const marks = new WeakMap(); // hidden element -> Map(rule id -> { rule, match })

  let blockTimer = 0;
  let watchdogTimers = [];
  let lastFallback = -Infinity;
  let lastStats = '';
  let lastStatsAt = 0;

  // ---- Messages: five shapes, pathnames only ----

  function post(message) {
    try { webkit.messageHandlers.nel.postMessage({ v: 1, ...message }); } catch (_) { /* no host */ }
  }
  const pathname = () => location.pathname.slice(0, 256);
  const trip = (reason, rule = null) => post({ type: 'tripped', path: pathname(), reason, rule });

  function ruleFailed(rule) {
    const n = (errors.get(rule.id) || 0) + 1;
    errors.set(rule.id, n);
    if (n >= 2) kill(rule, 'ruleError');
  }
  function kill(rule, reason) {
    if (dead.has(rule.id)) return;
    dead.add(rule.id);
    domRules = domRules.filter((r) => r !== rule);
    stopBehavior(rule.id);
    trip(reason, rule.id);
  }

  // ---- Rule validation ----

  // Splits a selector list at top-level commas and finds each selector's subject (last compound),
  // leaving out whatever is inside functional pseudo-classes.
  function parse(list) {
    const out = [];
    let full = '', subject = '', round = 0, square = 0, quote = '', gap = false;
    const push = () => { out.push({ full: full.trim(), subject }); full = subject = ''; gap = false; };
    for (let i = 0; i < list.length; i++) {
      const c = list[i];
      if (c === '\\') { full += c + (list[++i] || ''); if (!round) subject += '\\_'; continue; }
      if (quote) { if (c === quote) quote = ''; }
      else if (c === '"' || c === "'") quote = c;
      else if (c === '[') square++;
      else if (c === ']') { square--; full += c; if (!round) subject += c; continue; }
      else if (c === '(') round++;
      else if (c === ')') { round--; full += c; continue; }
      else if (!round && !square) {
        if (c === ',') { push(); continue; }
        if (/[\s>+~]/.test(c)) { full += c; gap = true; continue; }
      }
      full += c;
      if (round) continue;
      if (gap) { subject = ''; gap = false; }
      subject += c;
    }
    push();
    return out;
  }
  function isSafeSubject(subject) {
    const type = (subject.match(/^[\w*-]+/) || [''])[0].toLowerCase();
    if (FORBIDDEN_TYPES.includes(type)) return false;
    if (!type && !/[[.#]/.test(subject)) return false;
    return !/:(is|where|root|matches)\b|\[\s*contenteditable|\[\s*role\s*[*^$~|]?=\s*["']?main/i.test(subject);
  }
  const isSafe = (selector) => parse(selector).every((s) => s.full && isSafeSubject(s.subject));

  function register(site, rules) {
    const pack = packs[site] || (packs[site] = { rules: [], rejected: [] });
    for (const rule of rules) {
      const hides = [].concat(rule.css || [], rule.up || [], rule.curtain || []);
      const ok = rule.id && rule.filter && rule.on && hides.every(isSafe) && (!rule.match || rule.up);
      (ok ? pack.rules : pack.rejected).push(rule);
    }
  }

  // ---- CSS ----

  function scope(rule) {
    const classes = rule.on === '*'
      ? `:not(${[...NEVER, ...ONLY_IF_NAMED, 'blocked'].map((c) => `[data-nel-r="${c}"]`).join(', ')})`
      : `:is(${rule.on.filter((c) => !NEVER.includes(c)).map((c) => `[data-nel-r="${c}"]`).join(', ') || '[data-nel-none]'})`;
    return `html[data-nel-f~="${rule.filter}"][data-nel-r]${classes}:not([data-nel-paused])`;
  }
  function insert(text) {
    sheet.insertRule(text, sheet.cssRules.length);
  }
  // A constructed sheet leaves no node for the page to remove or trip over, and CSP does not apply to it.
  function buildSheet() {
    sheet = new CSSStyleSheet();
    insert('html[data-nel-r="blocked"]:not([data-nel-paused]) body { visibility: hidden !important }');
    const live = 'html[data-nel-r]:not([data-nel-paused])';
    insert(`:is(${live}, ${live} *)[data-nel-lock] { overflow-y: hidden !important }`);
    insert(`${live} [data-nel-veil] { visibility: hidden !important }`);
    const { rules } = packs[config.site];
    const measured = config.site === 'instagram';
    for (const filter of new Set(rules.map((r) => r.filter))) {
      const mark = `${scope({ filter, on: '*' })} [data-nel-hide~="${filter}"]`;
      insert(`${mark}${measured ? `:not(${FEED_ITEM})` : ''} { ${GONE} }`);
      if (measured) insert(`${mark}${FEED_ITEM} { ${COLLAPSED} }`);
    }
    // Instagram corrects the scroll position itself. With posts of one pixel WebKit's own correction comes on
    // top of that, and the page goes back in a loop.
    if (measured) insert(`${live}[data-nel-r="home"] main { overflow-anchor: none !important }`);
    for (const rule of rules) {
      const add = (list, prefix, body) => {
        for (const { full, subject } of parse(list)) {
          const style = body === GONE && measured && /^article(?![\w-])/i.test(subject) ? COLLAPSED : body;
          try { insert(`${prefix} ${full} { ${style} }`); } catch (_) { trip('ruleError', rule.id); }
        }
      };
      for (const s of rule.css || []) add(s, scope(rule), GONE);
      for (const s of rule.curtain || []) add(s, `${scope(rule)}[data-nel-curtain~="${rule.filter}"]`, 'visibility: hidden !important');
    }
  }

  function setAttr(name, value) {
    const el = document.documentElement;
    if (!el || el.getAttribute(name) === value) return;
    if (value === null) el.removeAttribute(name); else el.setAttribute(name, value);
  }
  // Also repairs what the page may have dropped (replaced <html>, reassigned adoptedStyleSheets).
  function ensureState() {
    if (!document.adoptedStyleSheets.includes(sheet)) {
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
    }
    setAttr('data-nel-f', [...enabled].join(' '));
    setAttr('data-nel-r', blocked && !lifted ? 'blocked' : cls);
    setAttr('data-nel-curtain', curtains.size ? [...curtains.keys()].join(' ') : null);
    setAttr('data-nel-paused', paused ? '' : null);
  }

  // ---- Tiers 2 and 3 ----

  function applies(rule) {
    if (paused || blocked || dead.has(rule.id) || !enabled.has(rule.filter) || NEVER.includes(cls)) return false;
    return rule.on === '*' ? !ONLY_IF_NAMED.includes(cls) : rule.on.includes(cls);
  }

  function isMatch(rule, el) {
    if (!el.matches(rule.match)) return false;
    if (!rule.text) return true;
    if (el.childElementCount) return false;
    const text = el.textContent;
    return text.length < 60 && rule.text.includes(text.trim());
  }

  // 'ok', 'skip' (not this element, no fault) or 'refuse' (too much would disappear).
  function judge(rule, el, checkFocus) {
    if (rule.unless && (el.matches(rule.unless) || el.querySelector(rule.unless))) return 'skip';
    if (el === document.documentElement || el === document.body) return 'refuse';
    if (el.matches(PROTECTED) || el.querySelector(PROTECTED)) return 'refuse';
    if (checkFocus && document.activeElement !== document.body && el.contains(document.activeElement)) return 'refuse';
    if (el.querySelectorAll('article').length > (rule.maxArticles ?? 3)) return 'refuse';
    return 'ok';
  }

  function writeMark(el, entries) {
    const filters = new Set([...entries.values()].map((e) => e.rule.filter));
    if (filters.size) el.setAttribute('data-nel-hide', [...filters].join(' '));
    else { el.removeAttribute('data-nel-hide'); marks.delete(el); }
  }

  function consider(rule, el) {
    if (!isMatch(rule, el)) return;
    const target = el.closest(rule.up);
    if (!target) return;
    const entries = marks.get(target) || new Map();
    if (entries.has(rule.id)) return;
    const verdict = judge(rule, target, true);
    if (verdict === 'refuse') kill(rule, 'guard');
    if (verdict !== 'ok') return;
    entries.set(rule.id, { rule, match: el });
    marks.set(target, entries);
    writeMark(target, entries);
  }

  function guarded(rule, work) {
    try { work(); } catch (_) { ruleFailed(rule); }
  }
  function scan(root) {
    for (const rule of domRules) {
      guarded(rule, () => {
        if (root.nodeType === 1) consider(rule, root);
        for (const el of root.querySelectorAll(rule.match)) {
          if (dead.has(rule.id)) break;
          consider(rule, el);
        }
      });
    }
  }

  // Something changed inside a hidden element: it may have been recycled for other content, or grown.
  function recheck(el) {
    const entries = marks.get(el);
    if (!entries) return;
    for (const [id, { rule, match }] of entries) {
      let verdict = 'skip';
      guarded(rule, () => {
        if (el.contains(match) && isMatch(rule, match)) verdict = judge(rule, el, false);
      });
      if (verdict !== 'ok') entries.delete(id);
      if (verdict === 'refuse') kill(rule, 'guard');
    }
    writeMark(el, entries);
  }

  function clearMarks() {
    for (const el of document.querySelectorAll('[data-nel-hide]')) {
      el.removeAttribute('data-nel-hide');
      marks.delete(el);
    }
  }

  // ---- Behaviours ----

  function dropCurtain(filter) {
    clearTimeout(curtains.get(filter));
    if (curtains.delete(filter)) ensureState();
  }
  function startBehavior(rule) {
    guarded(rule, () => {
      const handle = BEHAVIORS[rule.behavior]({
        report: (ok) => post({ type: 'behavior', id: rule.filter, ok }),
        // Always timed: the timer exists before the curtain does.
        curtain: (ms) => {
          clearTimeout(curtains.get(rule.filter));
          curtains.set(rule.filter, setTimeout(() => dropCurtain(rule.filter), Math.min(ms, MAX_CURTAIN_MS)));
          ensureState();
        },
        lift: () => dropCurtain(rule.filter),
      });
      running.set(rule.id, { rule, handle });
    });
    if (!running.has(rule.id)) dropCurtain(rule.filter);
  }
  function stopBehavior(id) {
    const entry = running.get(id);
    if (!entry) return;
    running.delete(id);
    dropCurtain(entry.rule.filter);
    try { entry.handle.stop?.(); } catch (_) { /* already stopping */ }
  }
  function pokeBehaviors() {
    for (const { rule, handle } of [...running.values()]) guarded(rule, () => handle.poke?.());
  }

  // Holds a vertical pager of full-height videos on the item being watched. Does nothing unless it finds
  // at least two stacked pages, so a single post with comments below it scrolls normally. Taps, horizontal
  // drags, form controls, and anything that scrolls inside the pinned item keep working.
  // Two kinds of pager: one that scrolls, with the video inside its pages (Instagram, X), and a stack of
  // slides of one size that the page moves by script, with a single player apart from them (TikTok).
  function pinPager(report) {
    let pager = null, list = null, item = null, isOther = null, offset = 0, start = null, lastTry = 0, reported = false;
    const doc = () => document.scrollingElement || document.documentElement;
    const viewTop = () => (pager === doc() ? 0 : pager.getBoundingClientRect().top);

    function scrollsY(el) {
      if (el.scrollHeight <= el.clientHeight + 10) return false;
      return el === doc() || /auto|scroll/.test(getComputedStyle(el).overflowY);
    }
    function currentVideo() {
      let best = null, most = 0;
      for (const v of document.querySelectorAll('video')) {
        const r = v.getBoundingClientRect();
        const seen = Math.min(r.bottom, innerHeight) - Math.max(r.top, 0);
        if (r.width > 0 && seen > most) { best = v; most = seen; }
      }
      return best;
    }
    function isPage(el, reference, height, snaps) {
      if (el === reference || el.offsetHeight < height * 0.6 || el.matches('[role="dialog"]')) return false;
      const apart = Math.abs(el.getBoundingClientRect().top - reference.getBoundingClientRect().top);
      return apart >= height * 0.5 && (snaps || !!el.querySelector('video'));
    }
    const snapsY = (el) => /^(y|block|both) mandatory/.test(getComputedStyle(el).scrollSnapType);

    function find() {
      const video = currentVideo();
      if (!video) return;
      let scroller = video.parentElement;
      while (scroller && !(scrollsY(scroller) && scroller.clientHeight >= innerHeight * 0.5)) scroller = scroller.parentElement;
      const height = scroller ? scroller.clientHeight : innerHeight;
      const snaps = !!scroller && snapsY(scroller);
      for (let c = video; c.parentElement && c !== scroller; c = c.parentElement) {
        const p = c.parentElement;
        if ([...p.children].some((k) => isPage(k, c, height, snaps))) {
          return pin(c, p, scroller || p, (k) => isPage(k, item, pager.clientHeight || innerHeight, snapsY(pager)));
        }
      }
      findStack(video);
    }
    // A slide as tall as most of the screen, under the middle of the video, with a sibling of exactly its
    // size one slide away. A post with comments under it has no such sibling.
    function isSlide(k, c) {
      if (k === c || k.matches('[role="dialog"]')) return false;
      if (Math.abs(k.offsetHeight - c.offsetHeight) > 2 || Math.abs(k.offsetWidth - c.offsetWidth) > 2) return false;
      return Math.abs(k.getBoundingClientRect().top - c.getBoundingClientRect().top) >= c.offsetHeight * 0.9;
    }
    function findStack(video) {
      const r = video.getBoundingClientRect();
      for (const hit of document.elementsFromPoint(r.left + r.width / 2, Math.min(r.top + r.height / 2, innerHeight - 1))) {
        for (let c = hit; c.parentElement && c !== document.body; c = c.parentElement) {
          const p = c.parentElement;
          if (c.offsetHeight < innerHeight * 0.6 || p.matches(PROTECTED)) continue;
          if ([...p.children].some((k) => isSlide(k, c))) return pin(c, p, p, (k) => isSlide(k, item));
        }
      }
    }
    function pin(c, p, scroller, other) {
      item = c; list = p; pager = scroller; isOther = other;
      offset = item.getBoundingClientRect().top - viewTop();
      pager.setAttribute('data-nel-lock', '');
      addEventListener('touchstart', onStart, { capture: true, passive: true });
      addEventListener('touchmove', onMove, { capture: true, passive: false });
      addEventListener('wheel', onWheel, { capture: true, passive: false });
      addEventListener('scroll', hold, { capture: true, passive: true });
      veil();
      if (!reported) { reported = true; report(true); }
    }
    // Neighbours stay in the layout: removing them would keep the page's "load more" sentinel in view.
    function veil() {
      for (const k of list.children) {
        if (!k.hasAttribute('data-nel-veil') && isOther(k)) k.setAttribute('data-nel-veil', '');
      }
    }
    // The page may still scroll by script (auto-advance, arrow buttons).
    function hold(e) {
      if (e.target !== pager && !(e.target === document && pager === doc())) return;
      const drift = item.getBoundingClientRect().top - viewTop() - offset;
      if (Math.abs(drift) > 2) pager.scrollTo({ top: pager.scrollTop + drift, behavior: 'instant' });
    }
    function isFree(target) {
      if (!(target instanceof Element) || !pager.contains(target)) return true;
      if (target.closest('input, textarea, select, [contenteditable]')) return true;
      for (let el = target; el && el !== pager; el = el.parentElement) {
        if (scrollsY(el) || el.matches('[role="dialog"]')) return true;
      }
      return false;
    }
    function stopEvent(e) {
      if (e.cancelable) e.preventDefault();
      e.stopImmediatePropagation();
    }
    function onStart(e) {
      const t = e.touches[0];
      start = e.touches.length === 1 && !isFree(e.target) ? { x: t.clientX, y: t.clientY, axis: '' } : null;
    }
    function onMove(e) {
      if (!start || e.touches.length !== 1) return;
      if (!start.axis) {
        const dx = Math.abs(e.touches[0].clientX - start.x), dy = Math.abs(e.touches[0].clientY - start.y);
        if (Math.max(dx, dy) < 3) return;
        start.axis = dy > dx ? 'y' : 'x';
      }
      if (start.axis === 'y') stopEvent(e);
    }
    function onWheel(e) {
      if (Math.abs(e.deltaY) > Math.abs(e.deltaX) && !isFree(e.target)) stopEvent(e);
    }
    function release() {
      if (!pager) return;
      removeEventListener('touchstart', onStart, { capture: true });
      removeEventListener('touchmove', onMove, { capture: true });
      removeEventListener('wheel', onWheel, { capture: true });
      removeEventListener('scroll', hold, { capture: true });
      pager.removeAttribute('data-nel-lock');
      for (const k of list.children) k.removeAttribute('data-nel-veil');
      pager = list = item = isOther = start = null;
    }
    return {
      poke() {
        if (pager && !(item.isConnected && item.parentElement === list && pager.contains(item))) release();
        if (pager) return veil();
        if (Date.now() - lastTry < 150) return; // find() forces layout
        lastTry = Date.now();
        find();
      },
      stop: release,
      count: () => (pager ? 1 : 0),
    };
  }

  // Keeps videos muted until the person turns the sound on. An unmute is theirs when it comes right after
  // a click, on a video that was already on the page before it, or from the system's full-screen player.
  // Anything else (a new video, a new page, the site's own memory of the last choice) is muted again.
  // It writes `muted` and nothing else, never clicks, and leaves <audio> and videos without a size alone:
  // those have no control on the page to turn them back on.
  function quietVideos() {
    const videos = document.getElementsByTagName('video');
    const met = new WeakMap();    // video -> when first met, or when it last took a new source
    const free = new WeakSet();   // videos the person unmuted
    const fights = new WeakMap(); // video -> { since, n }: the page keeps unmuting it
    let clickAt = -Infinity, count = 0;

    const carried = () => soundCarried && CARRY_SOUND.includes(cls);
    function sized(v) {
      const r = v.getBoundingClientRect();
      return r.width >= MIN_VIDEO_PX && r.height >= MIN_VIDEO_PX;
    }
    // Five times in a second means the page will not let go: leave it be instead of looping.
    function fought(v, now) {
      let f = fights.get(v);
      if (!f || now - f.since > 1000) fights.set(v, f = { since: now, n: 0 });
      return ++f.n > 5;
    }
    function hush(v) {
      const now = performance.now();
      if (!met.has(v)) met.set(v, now);
      if (v.muted || free.has(v) || carried()) return;
      const away = v.webkitPresentationMode && v.webkitPresentationMode !== 'inline';
      if (away || (now - clickAt < UNMUTE_MS && met.get(v) < clickAt)) {
        free.add(v);
        if (CARRY_SOUND.includes(cls)) soundCarried = true;
        return;
      }
      if (!sized(v)) return;
      if (fought(v, now)) { free.add(v); return; }
      v.muted = true;
      count++;
    }
    const sweep = () => { for (const v of videos) hush(v); };

    // A tap that opens a video changes the address before anything else notices: catch up first, which
    // replaces this instance with a new one that knows no click.
    const moved = () => location.pathname !== path && syncRoute(false);
    function onClick() {
      if (moved() || stepping) return; // a step past an ad is not the person's tap
      sweep();
      clickAt = performance.now();
    }
    function onMedia(e) {
      const v = e.target;
      if (!(v instanceof HTMLVideoElement) || moved()) return;
      if (e.type === 'emptied') { met.set(v, performance.now()); free.delete(v); fights.delete(v); }
      if (v.muted && free.has(v)) { free.delete(v); soundCarried = false; }
      hush(v);
    }
    const MEDIA = ['volumechange', 'play', 'playing', 'emptied', 'loadedmetadata'];
    addEventListener('click', onClick, { capture: true, passive: true });
    for (const type of MEDIA) document.addEventListener(type, onMedia, { capture: true, passive: true });
    sweep();
    return {
      poke: sweep,
      stop() {
        removeEventListener('click', onClick, { capture: true });
        for (const type of MEDIA) document.removeEventListener(type, onMedia, { capture: true });
      },
      count: () => count,
    };
  }

  // Selects the Following tab: at most 3 clicks in the 3 s after the timeline first appears.
  function preferFollowing(ctx) {
    const born = Date.now();
    let seen = 0, clicks = 0, lastClick = 0, done = false;

    function followingTab() {
      const known = document.querySelector('[data-pinned-timeline="following"]');
      if (known) return known.closest('[role="tab"]') || known.querySelector('[role="tab"]') || known;
      const tab = document.querySelector('[role="tablist"]')?.querySelectorAll('[role="tab"]')[1];
      const link = tab?.closest('a[href]');
      return !tab || (link && link.pathname !== '/home') ? null : tab;
    }
    function finish(ok) {
      done = true;
      ctx.lift();
      if (ok !== null) ctx.report(ok);
    }

    // Covers `main section` only, so it shows nothing blank until the timeline itself exists.
    ctx.curtain(15000);
    return {
      poke() {
        if (done) return;
        const now = Date.now();
        const tab = followingTab();
        if (tab?.getAttribute('aria-selected') === 'true') return finish(true);
        if (!seen && (tab || document.querySelector('main section'))) {
          seen = now;
          ctx.curtain(3000);
        }
        if (seen && now - seen >= 3000) return finish(false);
        if (!seen && now - born >= 15000) return finish(null); // not a timeline
        if (tab && clicks < 3 && now - lastClick >= 900) {
          clicks++;
          lastClick = now;
          tab.click();
        }
      },
      count: () => (followingTab() ? 1 : 0),
    };
  }

  // Instagram's signed-out front page (section 20): a large "Open Instagram" button that tries to leave for
  // the app, which nel refuses, above a small "Log in". Hides the first, gives its look to the second and
  // opens it once. The only behaviour that writes styles: inline, on the hidden button, "Log in" and its
  // descendants, and the line around it; `stop` puts them back. The Spanish labels are guesses.
  // Once per document, so Back from the sign-in page does not bounce.
  let openedLogIn = false;
  function landing() {
    const OPEN = ['Open Instagram', 'Abrir Instagram'];
    const LOGIN = ['Log in', 'Iniciar sesión', 'Entrar'];
    const touched = new Map(); // element -> its style attribute before
    let open = null, login = null;

    const BUTTON = 'button, [role="button"], a';
    // The element holding the label, and the button around it.
    function find(labels) {
      const match = `main :is(${BUTTON}), main :is(${BUTTON}) *`;
      // The same exact-text test as tier 3.
      const leaf = [...document.querySelectorAll(match)].find((el) => isMatch({ match, text: labels }, el));
      const el = leaf?.closest(BUTTON);
      return el && !el.closest('form, nav') && !el.querySelector('input, textarea, select') ? { el, leaf } : null;
    }
    function set(el, props) {
      if (!touched.has(el)) touched.set(el, el.getAttribute('style'));
      for (const [name, value] of Object.entries(props)) el.style.setProperty(name, value, 'important');
    }
    function restore() {
      for (const [el, style] of touched) {
        // WebKit can report an emptied inline style as "" where there was no attribute.
        if (style) el.setAttribute('style', style); else el.removeAttribute('style');
      }
      touched.clear();
      open = login = null;
    }
    function dress(from, leaf, to) {
      const box = from.getBoundingClientRect();
      const skin = [from, ...from.querySelectorAll('*')].map((el) => getComputedStyle(el))
        .find((s) => !/^(transparent|rgba\(.*, 0\))$/.test(s.backgroundColor));
      if (!skin || box.width < 1) return;
      const type = getComputedStyle(leaf);
      set(to, {
        display: 'flex', 'align-items': 'center', 'justify-content': 'center', 'box-sizing': 'border-box',
        width: `${box.width}px`, height: `${box.height}px`, padding: '0', margin: '0 auto', 'text-decoration': 'none',
        'background-color': skin.backgroundColor, 'border-radius': skin.borderRadius, color: type.color,
        'font-size': type.fontSize, 'font-weight': type.fontWeight, 'line-height': type.lineHeight,
      });
      for (const child of to.querySelectorAll('*')) set(child, { color: type.color });
      // What is left of the line ("or sign up") goes under the button, centred.
      const line = to.parentElement;
      if (line && !line.contains(from) && !line.matches('main, body')) set(line, { 'justify-content': 'center', 'text-align': 'center' });
    }
    function poke() {
      if (open?.isConnected && open.style.display === 'none' && login?.isConnected) return;
      restore();
      const from = find(OPEN);
      if (!from) return;
      const to = find(LOGIN)?.el;
      if (to && !from.el.contains(to) && !to.contains(from.el)) { dress(from.el, from.leaf, to); login = to; }
      set(from.el, { display: 'none' });
      open = from.el;
      // The front page is only a step before signing in: take it for the person, once (section 20).
      if (login && !openedLogIn) { openedLogIn = true; login.click(); }
    }
    poke();
    return { poke, stop: restore, count: () => (open ? 1 : 0) };
  }

  // Passes over an ad between stories, in the direction the person was going (section 22). An ad is a story
  // whose header holds one of the labels below. It uses the page's own Next or Previous button, or else a tap
  // near that edge of the screen, never on a link or a field. If the page does not move, it gives up and the
  // ad stays. Every story may be a new path, which restarts the behaviour, so what it remembers is in `story`.
  const newStory = () => ({
    start: null,          // where the finger went down; set while it is down
    backAt: -Infinity,    // last gesture towards the previous story
    gestureAt: -Infinity, // last gesture in either direction
    skipAt: -Infinity,    // last step taken here
    dir: 1, label: null, path: '', x: NaN, tries: 0, recent: [],
  });
  let story = newStory();
  let stepping = false; // our own click is being dispatched: not the person's
  function skipStoryAds(report) {
    const LABELS = ['Ad', 'Sponsored', 'Anuncio', 'Publicidad', 'Patrocinado'];
    const EDGE = { 1: ['Next', 'Siguiente'], '-1': ['Previous', 'Anterior'] };
    const BUTTON = 'button, [role="button"]';
    let timer = 0, count = 0;

    // Neighbouring stories may be in the page too: only a label on screen, near the top, counts.
    function findLabel() {
      const rule = { match: 'span, div, a', text: LABELS };
      for (const el of document.querySelectorAll(rule.match)) {
        if (!isMatch(rule, el)) continue;
        const r = el.getBoundingClientRect(), x = r.left + r.width / 2;
        if (r.width > 0 && r.height > 0 && x > 0 && x < innerWidth && r.top >= 0 && r.bottom < innerHeight * 0.3
          && el.checkVisibility({ opacityProperty: true, visibilityProperty: true })) return el;
      }
      return null;
    }
    // The person is writing, or has a menu open over the story.
    function busy(label) {
      if (story.start || document.activeElement?.matches('input, textarea, [contenteditable]')) return true;
      return [...document.querySelectorAll('[role="dialog"]')].some((d) => !d.contains(label) && d.getBoundingClientRect().height > 0);
    }
    function edgeButton(dir) {
      for (const el of document.querySelectorAll(EDGE[dir].map((l) => `[aria-label="${l}"]`).join())) {
        const button = el.closest(BUTTON), r = button?.getBoundingClientRect();
        if (!r || r.width === 0 || r.height === 0 || button.closest('a[href]')) continue;
        const x = r.left + r.width / 2;
        if (x > 0 && x < innerWidth && (x > innerWidth / 2) === (dir === 1)) return button;
      }
      return null;
    }
    // The events of a real tap, in order. As with a real one, a cancelled touch gives no click.
    function tap(dir) {
      const clientX = innerWidth * (dir === 1 ? 0.92 : 0.08), clientY = innerHeight / 2;
      const el = document.elementFromPoint(clientX, clientY);
      if (!el || el.closest('a[href], form, input, textarea, [contenteditable]')) return;
      const base = { bubbles: true, cancelable: true, composed: true, clientX, clientY };
      const pointer = { ...base, pointerId: 1, pointerType: 'touch', isPrimary: true };
      let click = true;
      const touch = (type) => {
        if (typeof Touch !== 'function' || typeof TouchEvent !== 'function') return;
        const at = [new Touch({ identifier: 1, target: el, clientX, clientY, pageX: clientX + scrollX, pageY: clientY + scrollY })];
        const on = type === 'touchstart' ? at : [];
        if (!el.dispatchEvent(new TouchEvent(type, { ...base, touches: on, targetTouches: on, changedTouches: at }))) click = false;
      };
      el.dispatchEvent(new PointerEvent('pointerdown', { ...pointer, buttons: 1 }));
      touch('touchstart');
      el.dispatchEvent(new PointerEvent('pointerup', pointer));
      touch('touchend');
      if (!click) return;
      for (const type of ['mousedown', 'mouseup', 'click']) el.dispatchEvent(new MouseEvent(type, { ...base, detail: 1 }));
    }
    function step(dir, tries) {
      const button = tries % 2 === 0 ? edgeButton(dir) : null; // every other try, in case the button does nothing
      stepping = true;
      try { if (button) button.click(); else tap(dir); } finally { stepping = false; }
    }

    function poke() {
      const label = findLabel();
      if (!label) { story.label = null; return; }
      const now = performance.now();
      const again = (ms) => { clearTimeout(timer); timer = setTimeout(poke, ms); };
      if (label !== story.label || location.pathname !== story.path) {
        const chained = story.skipAt > story.gestureAt && now - story.skipAt < 1500;
        story.dir = chained ? story.dir : now - story.backAt < 1500 ? -1 : 1;
        Object.assign(story, { label, path: location.pathname, x: NaN, tries: 0 });
      }
      // Still sliding in.
      const x = label.getBoundingClientRect().left;
      if (x !== story.x) { story.x = x; return again(120); }
      if (story.tries >= 5 || busy(label)) return;
      const rest = story.skipAt + (story.tries ? 900 : 500) - now;
      if (rest > 0) return again(rest + 10);
      // Whatever goes wrong, it cannot run through the stories by itself.
      story.recent = story.recent.filter((t) => now - t < 10000);
      if (story.recent.length >= 8) { story.tries = 5; return report(false); }
      story.recent.push(now);
      story.skipAt = now;
      step(story.dir, story.tries++);
      count++;
      if (story.tries === 5) report(false);
      again(910);
    }

    function gesture(dir) {
      story.gestureAt = performance.now();
      story.backAt = dir < 0 ? story.gestureAt : -Infinity;
    }
    // A tap on the left third goes back; so does a swipe to the right.
    const side = (x) => (x < innerWidth / 3 ? -1 : 1);
    function onTouch(e) {
      if (stepping) return;
      if (e.type === 'touchstart') { story.start = e.touches.length === 1 ? e.touches[0].clientX : null; return; }
      const from = story.start;
      story.start = null;
      if (e.type !== 'touchend' || from === null) return;
      const dx = e.changedTouches[0].clientX - from;
      gesture(Math.abs(dx) > 30 ? -Math.sign(dx) : side(from));
    }
    function onClick(e) {
      if (stepping) return;
      const name = e.target instanceof Element && e.target.closest(BUTTON);
      const says = (dir) => !!name && EDGE[dir].some((l) => name.matches(`[aria-label="${l}"]`) || name.querySelector(`[aria-label="${l}"]`));
      gesture(says(-1) ? -1 : says(1) ? 1 : side(e.clientX));
    }
    const TOUCH = ['touchstart', 'touchend', 'touchcancel'];
    for (const type of TOUCH) addEventListener(type, onTouch, { capture: true, passive: true });
    addEventListener('click', onClick, { capture: true, passive: true });
    return {
      poke,
      stop() {
        clearTimeout(timer);
        for (const type of TOUCH) removeEventListener(type, onTouch, { capture: true });
        removeEventListener('click', onClick, { capture: true });
      },
      count: () => count,
    };
  }

  // The only behaviours there are; rules ask for one by name. Keep in step with `Engine.behaviors` in Swift.
  const BEHAVIORS = { pinPager: (ctx) => pinPager(ctx.report), preferFollowing, quietVideos: () => quietVideos(), landing, skipStoryAds: (ctx) => skipStoryAds(ctx.report) };

  // ---- Routes ----

  function matchRoute() {
    return routes.find((r) => r.re.test(location.pathname));
  }

  // Returns true when it did a full rescan.
  function syncRoute(force) {
    const k = location.pathname + location.search;
    const moved = k !== key;
    if (!moved && !force) return false;
    const samePath = location.pathname === path;
    const before = `${cls} ${blocked}`;
    const route = matchRoute();
    key = k;
    path = location.pathname;
    cls = route ? route.cls : 'other';
    blocked = !!(route && route.blockedBy && enabled.has(route.blockedBy));
    if (!CARRY_SOUND.includes(cls)) soundCarried = false;
    if (cls !== 'stories') story = newStory();
    if (!samePath || !blocked) lifted = false;
    if (!samePath) {
      watchdogOff = false;
      for (const id of [...running.keys()]) stopBehavior(id);
    }
    armBlockCurtain();
    ensureState();
    if (moved || before !== `${cls} ${blocked}`) post({ type: 'route', path: pathname(), cls, blocked });
    refresh();
    if (!samePath || force) armWatchdog();
    return true;
  }

  function armBlockCurtain() {
    clearTimeout(blockTimer);
    if (!blocked || lifted || paused) return;
    const lift = () => { lifted = true; ensureState(); };
    blockTimer = setTimeout(() => {
      if (Date.now() - lastFallback < FALLBACK_EVERY_MS) return lift();
      lastFallback = Date.now();
      blockTimer = setTimeout(lift, FALLBACK_LIFT_MS); // in case the navigation is refused
      location.replace(config.home);
    }, BLOCK_CURTAIN_MS);
  }

  // Brings rules and behaviours in line with the route, the settings and the pause state.
  function refresh() {
    const { rules } = packs[config.site];
    clearMarks();
    domRules = rules.filter((r) => r.match && applies(r));
    for (const [id, { rule }] of [...running]) if (!applies(rule)) stopBehavior(id);
    scan(document);
    for (const rule of rules) if (rule.behavior && applies(rule) && !running.has(rule.id)) startBehavior(rule);
    pokeBehaviors();
  }

  // ---- Feed ----

  // Instagram asks for more posts only when the page scrolls. When most of a batch is hidden there is nothing to
  // scroll, and its spinner turns for good. Tells the page it scrolled, without moving it, while less than a
  // screen of posts is left below. Gives up when nothing comes; a real scroll starts the count again.
  const newFeed = () => ({ y: scrollY, count: 0, shown: null, askedAt: -Infinity, idle: 0, hidden: 0 });
  let feed = null;
  function keepFeedLoading() {
    if (config.site !== 'instagram' || cls !== 'home' || paused || blocked) { feed = null; return; }
    const posts = [...document.querySelectorAll('main article')];
    const shown = posts.filter((el) => el.offsetHeight > 1);
    if (!feed || Math.abs(scrollY - feed.y) > 1) feed = { ...newFeed(), askedAt: feed ? feed.askedAt : -Infinity };
    if (shown.length === posts.length) return; // nothing hidden: the page manages by itself
    const last = shown[shown.length - 1] || null;
    if (last && last.getBoundingClientRect().bottom > innerHeight * 2) { feed = newFeed(); return; }
    if (posts.length !== feed.count) { feed.count = posts.length; feed.idle = 0; feed.hidden++; }
    if (last !== feed.shown) { feed.shown = last; feed.hidden = 0; }
    const now = performance.now();
    if (now - feed.askedAt < FEED_WAIT_MS || feed.idle >= FEED_MAX_IDLE || feed.hidden > FEED_MAX_HIDDEN) return;
    feed.askedAt = now;
    feed.idle++;
    document.dispatchEvent(new Event('scroll', { bubbles: true }));
  }

  // ---- Watchdog ----

  function mainHeight() {
    const mains = document.querySelectorAll('main, [role="main"]');
    const els = mains.length ? [...mains] : [document.body];
    return Math.max(...els.map((el) => (el ? el.getBoundingClientRect().height : 0)));
  }
  function armWatchdog() {
    watchdogTimers.forEach(clearTimeout);
    watchdogTimers = WATCHDOG_MS.map((ms, i) => setTimeout(() => watch(i), ms));
  }
  function watch(i) {
    if (document.readyState !== 'complete') {
      watchdogTimers[i] = setTimeout(() => watch(i), 1000);
      return;
    }
    if (paused || blocked || watchdogOff || mainHeight() >= MIN_MAIN_HEIGHT) return;
    // An emptied explore grid or search page is the point, as long as its search box is still on screen.
    if (['explore', 'search'].includes(cls) && [...document.querySelectorAll('input')].some((el) => el.getBoundingClientRect().height > 0)) return;
    // Only our doing if the page has content without us.
    setAttr('data-nel-paused', '');
    const ours = mainHeight() >= MIN_MAIN_HEIGHT;
    setAttr('data-nel-paused', null);
    if (!ours) return;
    pause(true);
    trip('emptyMain');
  }

  // ---- Diagnostics ----

  function sendStats() {
    if (!config.debug || Date.now() - lastStatsAt < STATS_EVERY_MS) return;
    lastStatsAt = Date.now();
    const counts = {};
    for (const rule of packs[config.site].rules) {
      if (!applies(rule)) continue;
      if (rule.behavior) counts[rule.id] = running.get(rule.id)?.handle.count?.() || 0;
      else if (rule.match) counts[rule.id] = 0;
      else {
        counts[rule.id] = 0;
        for (const s of rule.css || []) {
          try { counts[rule.id] += document.querySelectorAll(s).length; } catch (_) { /* reported at boot */ }
        }
      }
    }
    for (const el of document.querySelectorAll('[data-nel-hide]')) {
      for (const id of (marks.get(el) || new Map()).keys()) if (id in counts) counts[id]++;
    }
    const text = path + JSON.stringify(counts);
    if (text === lastStats) return;
    lastStats = text;
    post({ type: 'stats', counts });
  }

  // ---- Observation ----

  function onMutations(records) {
    ensureState();
    if (!syncRoute(false) && domRules.length) {
      const added = new Set(), changed = new Set(), hosts = new Set();
      for (const r of records) {
        const target = r.target.nodeType === 1 ? r.target : r.target.parentElement;
        if (target) hosts.add(target);
        if (r.type !== 'childList') { if (target) changed.add(target); continue; }
        for (const n of r.addedNodes) {
          if (n.nodeType === 1) added.add(n);
          else if (n.nodeType === 3 && target) changed.add(target);
        }
      }
      const hidden = new Set();
      for (const el of hosts) { const h = el.closest('[data-nel-hide]'); if (h) hidden.add(h); }
      hidden.forEach(recheck);
      const covered = (el) => {
        for (let p = el.parentElement; p; p = p.parentElement) if (added.has(p)) return true;
        return false;
      };
      for (const el of added) if (el.isConnected && !covered(el)) scan(el);
      for (const el of changed) {
        if (!el.isConnected || added.has(el)) continue;
        for (const rule of domRules) guarded(rule, () => consider(rule, el));
      }
    }
    pokeBehaviors();
  }

  function tick() {
    ensureState();
    syncRoute(false);
    pokeBehaviors();
    keepFeedLoading();
    sendStats();
  }

  // ---- Entry points ----

  function read(next) {
    config = next;
    enabled = new Set(next.enabled);
    routes = [];
    for (const r of next.routes) {
      try { routes.push({ re: new RegExp(r.pattern), cls: r.cls, blockedBy: r.blockedBy }); } catch (_) { /* skip */ }
    }
  }
  function pause(on) {
    paused = on;
    armBlockCurtain();
    ensureState();
    refresh();
  }

  return {
    register,
    boot(next) {
      if (config || !packs[next.site]) return;
      read(next);
      buildSheet();
      post({ type: 'ready', path: pathname() });
      packs[next.site].rejected.forEach((r) => trip('ruleError', r.id || null));
      syncRoute(true);
      new MutationObserver(onMutations).observe(document, {
        childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ['href', 'aria-selected'],
      });
      for (const type of ['popstate', 'hashchange', 'pageshow']) addEventListener(type, tick);
      setInterval(tick, 400);
    },
    update(next) {
      if (!config || next.site !== config.site) return;
      read(next);
      syncRoute(true);
    },
    setPaused(on) {
      if (!config) return;
      if (!on) watchdogOff = true;
      pause(!!on);
    },
  };
})();
