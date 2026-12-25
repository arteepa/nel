// Instagram rules. No generated class names: hrefs, roles and tags only.
// UNVERIFIED unless stated: selectors for signed-in pages are guesses until counted in Diagnostics.
// Whether this document has already opened "Log in" from the signed-out front page. Once only, so
// Back from the sign-in page does not bounce.
let openedLogIn = false;

__nel.register('instagram', [
  // Seen once on a signed-in profile page (Android user agent); not checked on iOS.
  { id: 'ig.reels.tab', filter: 'ig.reels', on: '*', css: ['a[href="/reels/"]'] },

  // Unverified. The URL pin in Swift is the backstop.
  { id: 'ig.reels.pin', filter: 'ig.reels', on: ['reel'], behavior: 'pinReel' },

  // Unverified.
  { id: 'ig.feedReels.unit', filter: 'ig.feedReels', on: ['home'], css: ['article:has(a[href*="/reel/"])'] },

  // Seen signed in on iOS. Tiles go, and the spinner that would otherwise turn forever below them;
  // the search field and account results stay.
  {
    id: 'ig.explore.tiles', filter: 'ig.explore', on: ['explore'],
    css: ['main a[href*="/p/"]', 'main a[href*="/reel/"]', 'main [role="progressbar"]'],
  },

  // Unverified. maxArticles 0: a wrapper that also holds posts is the feed, not the unit.
  {
    id: 'ig.suggested.accounts', filter: 'ig.suggested', on: ['home'],
    match: 'a[href^="/explore/people"]', up: 'article, section, li', maxArticles: 0,
  },

  // Unverified, and dependent on the interface language (English and Spanish only).
  {
    id: 'ig.suggested.posts', filter: 'ig.suggested', on: ['home'],
    match: 'article :is(span, div, h2, h3, h4):not(a *)', up: 'article',
    text: ['Suggested for you', 'Suggested posts', 'Sugerencias para ti', 'Publicaciones sugeridas'],
  },

  // The label under the account name; "Ad" seen in Home on the iPhone. Languages other than English and
  // Spanish are not covered, and the Spanish labels are guesses.
  {
    id: 'ig.ads.label', filter: 'ig.ads', on: ['home'],
    match: 'article :is(span, div, a)', up: 'article',
    text: ['Ad', 'Sponsored', 'Anuncio', 'Publicidad', 'Patrocinado'],
  },

  // Unverified on signed-in pages. Not in messages (section 6, rule 1). In stories one unmute lasts
  // until the person leaves them.
  { id: 'ig.mute.videos', filter: 'ig.mute', on: '*', behavior: 'quiet' },

  // Unverified. `unless` keeps headers and sheets that also carry real navigation.
  {
    id: 'ig.nags.app', filter: 'ig.nags', on: '*',
    match: 'a[href*="apps.apple.com"], a[href*="itunes.apple.com"], a[href^="instagram://"]',
    up: '[role="dialog"], [role="banner"]',
    unless: 'nav, a[href="/"], a[href^="/direct/"], a[href^="/notifications"], a[href^="/accounts/activity"]',
  },

  // Seen signed in on iOS: a bar above the tab bar with a "Use the app" button (not a link) and Close.
  // The English label is verified; the Spanish ones are guesses.
  {
    id: 'ig.nags.bar', filter: 'ig.nags', on: '*',
    match: 'button, button *, [role="button"], [role="button"] *',
    up: 'div:has([aria-label="Close"], [aria-label="Cerrar"])',
    unless: 'a[href], article, video', maxArticles: 0,
    text: ['Use the app', 'Usar la app', 'Usar la aplicación'],
  },
  // The signed-out front page, seen on iOS 2026-12-25 (English): a large "Open Instagram" button that
  // tries to leave for the app, which nel refuses, above a small "Log in". The only rule that restyles
  // instead of hiding (PLAN section 19). The Spanish labels are guesses.
  { id: 'ig.nags.landing', filter: 'ig.nags', on: ['home'], behavior: 'landing' },
], {
  pinReel: (ctx) => ctx.pinPager(ctx.report),
  quiet: (ctx) => ctx.quietVideos(),

  // Hides the button that opens the app and gives its look to "Log in". Reads two short labels and
  // computed styles; writes inline styles on those two elements and the line around "Log in", and puts
  // them back on stop.
  landing(ctx) {
    const OPEN = ['Open Instagram', 'Abrir Instagram'];
    const LOGIN = ['Log in', 'Iniciar sesión', 'Entrar'];
    const touched = new Map(); // element -> its style attribute before
    let open = null, login = null;

    const BUTTON = 'button, [role="button"], a';
    // The element holding the label, and the button around it.
    function find(labels) {
      const leaf = ctx.labelled(`main :is(${BUTTON}), main :is(${BUTTON}) *`, labels);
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
      // The front page is only a step before signing in: take it for the person, once (section 19).
      if (login && !openedLogIn) { openedLogIn = true; login.click(); }
    }
    poke();
    return { poke, stop: restore, count: () => (open ? 1 : 0) };
  },
});
