// Instagram rules. No generated class names: hrefs, roles and tags only.
// UNVERIFIED unless stated: selectors for signed-in pages are guesses until counted in Diagnostics.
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
], {
  pinReel: (ctx) => ctx.pinPager(ctx.report),
  quiet: (ctx) => ctx.quietVideos(),
});
