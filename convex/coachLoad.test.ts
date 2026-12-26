// @vitest-environment node
import { build } from "esbuild";
import { expect, test } from "vitest";

/**
 * What a Coach call makes Convex load (`docs/implementation-log/2026-12-25-coach-without-certificate-library.md`).
 *
 * Convex bundles each file under `convex/` with esbuild and loads everything that file imports before it
 * runs one of its functions, so an import adds to the wait of every call. The files are read from the
 * bundle itself, not from the source text, so an import through another file counts too.
 */

/** The packages that check the certificate chain in Apple's signed data. */
const CERTIFICATE_LIBRARY = ["asn1js", "pkijs"];

/** The certificate library's packages in the bundle of one file under `convex/`. */
async function certificatePackages(entry: string): Promise<string[]> {
  const { metafile } = await build({
    entryPoints: [entry],
    bundle: true,
    format: "esm",
    platform: "browser",
    conditions: ["convex", "module"],
    write: false,
    metafile: true,
  });
  const files = Object.values(metafile.outputs).flatMap((output) => Object.keys(output.inputs));
  return CERTIFICATE_LIBRARY.filter((name) => files.some((file) => file.includes(`node_modules/${name}/`)));
}

test("a Coach call does not load the library that checks Apple's certificates", async () => {
  expect(await certificatePackages("convex/coach.ts")).toEqual([]);
  // The file that does check them, so a renamed package cannot make the line above pass for nothing.
  expect(await certificatePackages("convex/appStoreJws.ts")).toEqual(CERTIFICATE_LIBRARY);
});
