export async function resolve(specifier, context, next) {
  if (specifier.endsWith("/lib/server.mjs") && !(context.parentURL || "").includes("/tests/store/")) {
    return { url: new URL("./webhook-fake.mjs", import.meta.url).href, shortCircuit: true };
  }
  return next(specifier, context);
}
