# Coach calls stop loading the certificate library (2026-12-25)

Convex loads everything a function's file imports before it runs the function.
`convex/coach.ts` needs one small read, whether the account has Premium, and took it from `convex/entitlements.ts`, which also checks purchases.
So every Coach call loaded `pkijs` and `asn1js`, the library that checks the certificates in Apple's signed data, although only a purchase and Apple's notifications use it.
- **What moved.** `premiumState` and its two helpers, word for word, into `convex/premiumState.ts`; the Coach and `entitlements.ts` both read it there.
  No function name, argument, answer or stored row changes, so installed apps notice nothing and the change can be deployed before or after any app version.
- **What it saves.** A Coach call loads 193.6 KB of code instead of 765.9 KB.
  On a local Convex server with a stand-in for the model, a message took 18.4 ms instead of 26.1 ms as the first call after a restart, and 6.7 ms instead of 8.6 ms when repeated (middle values).
  A real reply waits seconds for the model, so this removes waste rather than a wait anyone will feel.
- **What stays.** `entitlements:status` still loads the library, and it is the first call when the Coach tab opens, so the tab opens no faster.
  Loading the library only when a purchase needs it would take a dynamic `import()`, which Convex's documentation says its default runtime does not support, and a purchase should not rest on that.
- **Evidence.** `convex/coachLoad.test.ts`.
