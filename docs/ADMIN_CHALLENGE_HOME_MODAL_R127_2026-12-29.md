# PLATO LAND – Admin Challenge Home Modal R127 – 2026-12-29
## Owner request
Opening Admin Challenge on the homepage must not expand the card or push active tournaments down. Provide a clear close (×) control and restore the original homepage.
## Scope
- Keep the compact homepage wheel preview and tournament layout stable; open the existing challenge content in a native modal dialog, with independent scrolling and a persistent accessible close button.
- Close with × or Escape, restore page position and focus, and clear unconfirmed reroll prompts without taking action. Existing selected opponents, spin outcomes and server state remain intact.
- Responsive mobile and desktop constraints, black/gold style, background interaction locked while open. Standalone and owner views retain their existing layouts.
- No changes to database, reward rules, points, existing results, authorization, APIs or costs. IR only.
## Verification
Browser test covers 320/390/768/1280px, layout preservation, background isolation, close/reopen, keyboard Escape, selected opponent preservation, explicit reroll cost and existing result/role flows. Release only after required CI and IR permanent release gate pass. Actual iPhone Safari acceptance remains for owner.
