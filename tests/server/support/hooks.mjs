/**
 * Lets a test import the real routes and services.
 *
 * Next's bundler resolves `@/…` and extensionless imports; plain Node does
 * not. These hooks do that, compile TypeScript the way the bundler would, and
 * swap exactly three modules: the database driver (an in-process Postgres, see
 * `neon.mjs`), the browser session, and the Google Calendar push. Nothing here
 * reads an env file or opens a network connection.
 */
import { existsSync, readFileSync, statSync } from "node:fs";
import { registerHooks } from "node:module";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import ts from "typescript";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const SRC = path.resolve(HERE, "../../../src");

const STUBS = {
  "@neondatabase/serverless": "neon.mjs",
  "@/lib/api-auth": "api-auth.mjs",
  "@/lib/google/push-sync": "push-sync.mjs",
};

function asFile(base) {
  for (const candidate of [base, `${base}.ts`, `${base}.tsx`, `${base}/index.ts`]) {
    if (existsSync(candidate) && statSync(candidate).isFile()) return candidate;
  }
  return null;
}

registerHooks({
  resolve(specifier, context, next) {
    const stub = STUBS[specifier];
    if (stub && !context.parentURL?.endsWith(`/support/${stub}`)) {
      return next(pathToFileURL(path.join(HERE, stub)).href, context);
    }
    if (specifier === "next/server") return next("next/server.js", context);
    if (specifier.startsWith("@/")) {
      const file = asFile(path.join(SRC, specifier.slice(2)));
      if (file) return next(pathToFileURL(file).href, context);
    }
    if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) {
      const from = path.dirname(fileURLToPath(context.parentURL));
      const file = asFile(path.resolve(from, specifier));
      if (file) return next(pathToFileURL(file).href, context);
    }
    return next(specifier, context);
  },
  load(url, context, next) {
    if (!url.startsWith("file:") || !url.endsWith(".ts")) return next(url, context);
    const file = fileURLToPath(url);
    const { outputText } = ts.transpileModule(readFileSync(file, "utf8"), {
      fileName: file,
      compilerOptions: {
        module: ts.ModuleKind.ESNext,
        target: ts.ScriptTarget.ES2023,
        verbatimModuleSyntax: false,
      },
    });
    return { format: "module", source: outputText, shortCircuit: true };
  },
});
