# A usage event is one database call (`convex/http.test.ts`)

An accepted event runs `logEvent` and no other function, a replay included, and still leaves one stored row and one count per request.
The test records every function the sink runs by name, so a second call fails it wherever it is added.
A refused property bag counts toward the ceiling: a flood of them is answered `400` up to the ceiling and `429` past it, with nothing stored.
The stand-in that throws, for the `500` branch, takes the arguments the action sends, and the test reads the deployment log to show that the stand-in's own failure was answered.
That a request over a ceiling stores nothing is held by the per-install and source-address ceiling tests that were there before.
