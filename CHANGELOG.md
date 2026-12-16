# Changelog

What changed in NutriDex, newest first, in words for people who use it. NutriDex has not had a public
release yet, so each date is the day that version was built.

**Keeping this up to date:** add a line under `## Unreleased` with every change someone can see. When you
bump the version in `package.json`, rename that section to `## <version> - <date>`. `npm test` fails if the
running version has no entry here.

## 0.12.0 - 2026-11-16

### Added

- Sign in on the iPhone, iPad and Mac apps with Apple, Google or an emailed code, from the new Account screen. What
  you unlock and the skin you wear follow your account to every device you sign in on.
- Sign out, or delete your account and everything on it, from the app's Account screen.
- Cook along with a recipe. Open a recipe and press Cook along to go through it a stage at a time: what to gather,
  each step with what it does to what is in the food, then "I cooked it". Saying so counts every food in it as had.
  The arrow keys and a sideways swipe move between stages.
- Recipes on iPhone, iPad and Mac. The apps now list the recipes NutriDex ships with, show each as its grid, and
  cook along with it. On the apps, "I cooked it" counts on that device and goes to your record with the next Upload.

### Changed

- The apps no longer share one passcode: uploading now asks you to sign in, and anything you marked before then
  goes up the moment you do. Signing out sends what is still waiting, then clears this device; if it cannot send
  something, it says how many foods would be lost and asks first.
- If your sign-in runs out, your Dex stays on the device until you sign back in. If someone else signs in there
  instead, they see nothing of yours, and are asked first when foods of yours were never uploaded.
- What the apps' notice says is stored about you now covers your account's email address and the sign-in this
  device keeps.
- Recipes no longer hide. A recipe shows even when it holds a food you have never had; that food is marked
  "Not had yet", and its entry opens once you have had it.
- NutriDex now keeps each time you have a food, not only the first. Nothing looks different yet; it is what
  research tiers will be worked out from. Downloading your data lists every one.

## 0.11.0 - 2026-11-16

### Added

- Sign in on the web with Google or Apple, beside the emailed code. The same email address is the same account
  whichever way you come in. Each button appears once that way in has been switched on for the site.

### Changed

- The notice you accept on first use says what signing in with Google or Apple shares, so it appears once more.

## 0.10.0 - 2026-11-16

### Added

- You can delete a recipe you saved, and open a copy of it in the builder to change it and save it as a new one.

### Fixed

- Without an account, a browser now holds about twice as many foods before it asks you to sign in: around 53
  where it was 27.
- Signing in keeps every food this browser was holding. Before, one food the Dex no longer had meant none of
  them were saved.
- A card you have not unlocked is black in the page itself, not only on screen, so viewing the page's source no
  longer shows the colours of what is behind it.
- The recipe builder no longer tells a food you have not found apart from one that does not exist, so a
  hand-written link cannot be used to check a hidden food's name.
- Without an account, marking something that is not a food in the Dex says so. Before, this browser kept it,
  and it took one of the places a real food could have had.
- Lists of what you have unlocked load faster: working out each card's evidence grade read every food in the Dex,
  and now reads only the foods on the list.

## 0.9.0 - 2026-11-12

### Added

- Recipes on the web. Build a recipe from the foods you have unlocked, with grams, how each is prepared and the
  steps, and watch its grid and its profile update as you go: what a serving holds, what the preparation costs,
  what helps or blocks absorption, cautions and effects. Building and previewing need no account; saving one
  needs you to be signed in, and a saved recipe is yours alone.

### Changed

- The notice you accept on first use says saved recipes are stored with your account, so it appears once more.
- Downloading your data includes your recipes, and deleting your account deletes them.

## 0.8.0 - 2026-11-12

### Added

- Accounts on the web. Sign in with a six-digit code sent to your email, with no password, and your Dex and your
  skin are saved to you and appear in any browser you sign in on. Signing in is optional: without it everything
  stays in that browser, as before.
- The wall. The home page shows every entry in the Dex in number order, 60 to a page: yours in colour, the rest as
  blacked-out shapes with only their number, until you have had them. Searching still looks through what you have
  unlocked, and "Unlocked only" shows just those.
- A Settings page: your skin, the email you are signed in with, sign out, download everything stored for your
  account, and delete your account with everything in it.

### Changed

- Signed in, a food you mark as had is saved and unlocks straight away. The upload passcode is gone from the
  web; the iPhone, iPad and Mac apps still use it.
- The notice you accept on first use says what an account stores, so it appears once more.

### Fixed

- On the hosted site, marking a food as had no longer breaks every page. The server could not find the creature
  drawings and category stand-ins it cuts silhouettes from, so the unlock screen, Skins, search and every entry failed
  after your first food.
- The Skins page opens in about a second on the hosted site. It used to read every food in the Dex to find one
  of yours for the previews, which took around ten.
- Pages open faster once you have unlocked something. Opening a food took over a second just to find which food is
  richest in each of its nutrients, and the home page counted every food for every compound twice per visit.

## 0.7.0 - 2026-11-08

### Added

- Every food lists USDA's household measures, so a medium carrot is 61 g and a cup of chopped carrot is 128 g,
  on the web, iPhone, iPad and Mac. 14,449 measures across 7,533 foods; a food USDA gives none for says so.
- The whole USDA Table of Nutrient Retention Factors is on record: 270 ways of cooking 26 nutrients, 7,018 rows,
  and each food knows which family it cooks like, so a boiled carrot loses what USDA measured for boiled roots
  and boiled kale what USDA measured for boiled greens. Where USDA has no factor, nothing is invented.
- Daily reference intakes for adults, from Health Canada's tables: the RDA or AI and the upper limit for 23
  vitamins and minerals, for men and women in four age bands. Each upper limit records what it counts, so a
  carrot is never flagged for vitamin A and spinach never for magnesium. No calorie or protein target is stored.

## 0.6.0 - 2026-11-06

### Added

- Every food in USDA's SR Legacy database is its own entry on the web, 7,793 in all, so dried bananas and raw
  bananas are separate things to find.
- The iPhone, iPad and Mac apps can hold every one of those foods. They open each entry only when you look at it.

### Changed

- Search on iPhone, iPad and Mac ranks results the same way the website does.
- The notice you accept first now lists everything NutriDex keeps about you, including the cookie that remembers
  your passcode and the host's records of each visit. It no longer says NutriDex checks supplements, which it does not.

### Fixed

- A drink over 1.2% alcohol shows no health claims, unlocks no effects and earns no grade from a claim, as EU law
  requires. Its page says why.
- On the web, marking a food once this browser holds as many as it can before an upload, about 30, says so. It used
  to do nothing.
- A food without its own drawing wears a grey creature for its category, so none shows the wrong colour: a red
  pepper is no longer green. The background still shows the category.
- On iPhone and iPad running iOS 27, opening any entry but the first showed the first, and Next or the keyboard
  did not move at all, while the entry's number said you were where you asked to be.

## 0.5.0 - 2026-11-02

### Added

- Ten skins to choose from: New age, Iridescent, Yellow version, Nutrition label, Field guide, Seed packet,
  Sticker book, Deep sea, Receipt and Arcade. They work on the web, iPhone, iPad and Mac.
- Your skin follows you between devices that share an upload passcode.
- A food's page opens with what it does, as tiles sized by how much of the daily reference value 100 g supplies.
- Swipe sideways to move between entries on a touch screen.

### Changed

- New age, a clean white look, is now the default.
- "What did you have?" sits at the bottom of the screen, under your thumb.

## 0.4.0 - 2026-11-02

### Added

- NutriDex is now a collection game. Nothing shows until you have encountered it: say what you had, upload it,
  and watch it unlock.
- Native iPhone and iPad apps, built in SwiftUI.
- A Mac app, the home database. It shows everything, blacks out what you have not unlocked, plays new arrivals
  and compares foods side by side.
- Vitamins and minerals say what they do, in the wording EU regulation allows.

## 0.3.0 - 2026-11-01

### Added

- Every entry has a number, neighbours you can step through, and a share of each stat.
- A handheld look for the Dex.

### Changed

- The app is now called NutriDex. It was Foodi Dex.

## 0.2.0 - 2026-10-29

### Added

- The Dex: home, food, compound, effect and sources screens, with search that forgives misspellings
  ("tumeric" finds turmeric).
- The engine that works out what a recipe gives you: compounds per serving, how prep changes them, what helps
  or blocks absorption, cautions, effects, goal scores and which gut microbes it would feed. It has no screen yet.
- One sourced finding can reach a whole chemical class, and every flag says whether it was measured or
  reached by class.
- 456 creature drawings.
- A 30-nutrient panel on each food's page, with USDA's gaps shown as missing.
- A disclaimer that appears before anything else, and again after each update.

### Security

- Next.js 16.4.3, which patches two critical remote-code-execution flaws.

## 0.1.0 - 2026-10-12

### Added

- The foundation: database schema, local Postgres, seed data and USDA import.
