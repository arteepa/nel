// X rules. Signed-in mobile web served the client with `data-testid` hooks on 2026-12-23; the other
// client's selectors stay as a fallback. No generated class names.
// "Seen live" means checked on a signed-in account that day. The rest are guesses.
(() => {
  const CELL = '[data-testid="cellInnerDiv"]';

  __nel.register('x', [
    // `data-pinned-timeline` exists in the public bundle of the new client. The legacy branch is unverified.
    {
      id: 'x.forYou.prefer', filter: 'x.forYou', on: ['home'], behavior: 'preferFollowing',
      curtain: ['main section'],
    },
    // The legacy form needs a second tab, and a first tab that is not a link to somewhere else.
    {
      id: 'x.forYou.tab', filter: 'x.forYou', on: ['home'], css: [
        '[data-pinned-timeline="for-you"]',
        '[role="tablist"] > [role="presentation"]:first-child:not(:only-child):not(:has(a[href]:not([href="/home"])))',
      ],
    },

    // Looked right to the user, signed in on the iPhone; not counted per selector. The Explore button and its search box stay; trends, news, posts and the section
    // tabs go. Suggestions while typing are a listbox. `/search` is another route class, so results stay.
    {
      id: 'x.explore.cells', filter: 'x.explore', on: ['explore'], css: [
        `main ${CELL}:not([role="listbox"] *):not(:has(input, [role="listbox"]))`,
        'main article:not([role="listbox"] *)',
        'main [data-testid="trend"]',
        'main [role="tablist"]:has(a[href^="/explore"]):not(:has(input, a[href="/home"]))',
        'main [role="progressbar"]:not([role="listbox"] *)',
      ],
    },

    // Seen live on a profile. `main:has(article)`: follower lists are UserCells too, but on pages without posts.
    {
      id: 'x.whoToFollow.cells', filter: 'x.whoToFollow', on: ['home', 'post', 'profile'], css: [
        `main:has(article) ${CELL}:has([data-testid="UserCell"])`,
        `main:has(article) ${CELL}:has(a[href^="/i/connect_people"])`,
        `main:has(article) ${CELL}:has(h2):has(+ ${CELL} [data-testid="UserCell"])`,
      ],
    },
    // Unverified, new client. In the legacy client the nearest <section> is the whole timeline, hence the exclusion.
    {
      id: 'x.whoToFollow.unit', filter: 'x.whoToFollow', on: ['home', 'post', 'profile'],
      match: `a[href^="/i/connect_people"]:not(${CELL} *)`, up: 'section, li, article', maxArticles: 0,
      unless: CELL,
    },

    // Seen live in Home.
    {
      id: 'x.promoted.cell', filter: 'x.promoted', on: ['home', 'post', 'profile', 'search'],
      css: [`${CELL}:has([data-testid="placementTracking"] article)`],
    },
    // Unverified, English and Spanish only. Post text (`lang`), names and links are not labels.
    {
      id: 'x.promoted.label', filter: 'x.promoted', on: ['home', 'post', 'profile', 'search'],
      match: 'article :is(span, div):not([lang]):not(article [lang] *):not(a *):not([data-testid="User-Name"] *)',
      up: 'article', text: ['Ad', 'Anuncio', 'Promoted', 'Promocionado'],
    },

    // Seen live. In the signed-in player the path never changes, so the URL pin in Swift cannot help there.
    { id: 'x.immersive.pin', filter: 'x.immersive', on: ['media'], behavior: 'pinVideo' },

    // Live, `BottomBar` was an empty box and the navigation was elsewhere. Both bottom-bar hooks may also be the signed-in navigation, which must stay.
    {
      id: 'x.nags.bar', filter: 'x.nags', on: '*', css: [
        '[data-testid="BottomBar"]:not(nav):not([role="navigation"]):not(:has(nav, [role="tablist"], a[href="/home"], a[href="/notifications"], a[href^="/messages"]))',
      ],
    },
    {
      id: 'x.nags.app', filter: 'x.nags', on: '*',
      match: 'a[href*="apps.apple.com"]', up: '[role="dialog"], [data-bottom-bar]',
      unless: 'nav, [role="tablist"], a[href="/home"], a[href="/notifications"], a[href^="/messages"], a[href^="/i/chat"]',
    },
  ], {
    pinVideo: (ctx) => ctx.pinPager(ctx.report),

    // Selects the Following tab: at most 3 clicks in the 3 s after the timeline first appears.
    preferFollowing(ctx) {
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
    },
  });
})();
