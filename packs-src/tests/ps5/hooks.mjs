// Redirect the function's ../lib/server.mjs import to the fake above.
export async function resolve(specifier, context, next) {
  if (specifier.endsWith("/lib/server.mjs") && !(context.parentURL || "").includes("/tests/ps5/")) {
    return { url: new URL("./fake-server-lib.mjs", import.meta.url).href, shortCircuit: true };
  }
  return next(specifier, context);
}
