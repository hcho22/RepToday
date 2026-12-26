# What a Coach call loads

`convex/coachLoad.test.ts` - vitest, run by `npm test`; not XCTest.

Bundles `convex/coach.ts` with esbuild, the bundler Convex uses and installs, and reads which packages ended up in the bundle.
`asn1js` and `pkijs`, the library that checks Apple's certificates, must not be there, whichever file imports them.
The same reading of `convex/appStoreJws.ts`, which does need them, must find both, so the check cannot pass because a package was renamed.
That the Premium answer itself is unchanged is covered by `convex/entitlements.test.ts` and `convex/coach.test.ts`.
