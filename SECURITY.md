# Security

nel runs its filters inside pages where people are signed in, so a flaw here can expose someone's account. Reports are welcome.

## Report a problem

Use [Report a vulnerability](https://github.com/arteepa/nel/security/advisories/new) on GitHub. It opens a private conversation with the maintainer. Please do not open a public issue for a security problem.

Say what you found, how to reproduce it, and which version or commit you used. One person maintains nel in their spare time: expect a first answer within a week or so.

## What counts

- nel reading, storing, logging or sending credentials, cookies, messages or page content.
- A page, or a site other than Instagram, X and TikTok, getting nel's script to run, or sending messages the app accepts.
- A filter that could act for the user, or hide a sign-in or security prompt.
- A navigation rule that sends the user somewhere they did not choose.
- nel accepting a filter file with no valid signature, with an older version, or outside the limits in section 17 of [`docs/PLAN.md`](docs/PLAN.md).
- A filter file that passes those limits and still does more than hide things and block or redirect pages within the same site.
- A way to get a filter file signed or published without the maintainer, or any sign that a signing key has leaked.
- The update check sending anything about the person or the sites they use.

A filter that stopped hiding something is a normal bug: open a regular issue.

## Supported versions

Only the latest commit on `main`.
