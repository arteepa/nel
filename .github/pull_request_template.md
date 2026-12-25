## What changes

<!-- One or two sentences. Link the issue if there is one. -->

## How it was checked

<!-- Tests, and for filters: seen on the real site? Signed in? Which language? "Unverified" is fine, say so. -->

## Checklist

- [ ] `cd Packages/NelCore && swift test` passes
- [ ] A filter change has a hand-written fixture and a test, passes `nel-filters validate` and `lint`, and leaves `version` and `filters.json.sig` alone
- [ ] No markup, text or addresses copied from the sites or from an account
- [ ] No personal data (team ID, device ID, account names)
- [ ] New interface text is in English and Spanish
- [ ] No new dependency and no network code
