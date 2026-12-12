import { open, readdir, realpath, stat } from "node:fs/promises";
import { isAbsolute, join, relative, resolve, sep } from "node:path";

/**
 * The workspace of an agent as the client's file browser reads it.
 *
 *   GET /files?agent=<id>&cwd=<abs>&path=<rel>   one folder's entries
 *   GET /file?agent=<id>&cwd=<abs>&path=<rel>    one file's text
 *
 * Both are read-only, and both stay inside a folder the agent's catalog
 * advertises: not above it, not through a link that leads out of it, and not
 * into what is nobody's to read from a phone, such as `.git` or a file made
 * to hold credentials.
 */

/** The most of a file one answer carries. */
export const MAX_FILE_BYTES = 1024 * 1024;
const MAX_ENTRIES = 2000;

/** Folders a workspace is not browsed through: what the tools keep to themselves. */
export const SKIPPED_DIRS = new Set([
  ".git",
  ".svn",
  ".hg",
  "node_modules",
  "bower_components",
  "Pods",
  ".symlinks",
  "__pycache__",
  ".dart_tool",
  ".gradle",
  ".cxx",
]);

const SKIPPED_FILES = new Set([".DS_Store", "Thumbs.db"]);

/** A file that is made to hold credentials, wherever it was put. */
const SECRET_NAME = [
  /^id_(rsa|dsa|ecdsa|ed25519)(\.pub)?$/,
  /^\.env(\..*)?$/,
  /^\.npmrc$/,
  /^\.netrc$/,
  /^\.htpasswd$/,
  /^\.git-credentials$/,
  /^credentials(\..*)?$/,
  /^service[-_ ]?account.*\.json$/,
  /^secrets?\..+$/,
  /\.(pem|key|p12|pfx|jks|keystore|kdbx|secret)$/,
];

/** What is named after a template rather than a secret, and may be read. */
const SECRET_TEMPLATE = /^\.env\.(example|sample|template|defaults?)$/;

/** Whether a file of this name is not shown. */
export function isSecretName(name) {
  const lower = String(name).toLowerCase();
  if (SECRET_TEMPLATE.test(lower)) return false;
  return SECRET_NAME.some((pattern) => pattern.test(lower));
}

/** Whether one of the parts of a path, each a name under the workspace, is not browsed. */
function isSkipped(parts) {
  return parts.some(
    (part) => SKIPPED_DIRS.has(part) || SKIPPED_FILES.has(part) || isSecretName(part),
  );
}

/** True of a path that leads above, or away from, the folder it is relative to. */
function leaves(relativePath) {
  return (
    isAbsolute(relativePath) ||
    relativePath === ".." ||
    relativePath.startsWith(".." + sep)
  );
}

/**
 * The folder `cwd` as a root to browse from, when it is one of [roots]. Null
 * when it is not: a client cannot pick a folder of its own.
 */
export async function rootFor(roots, cwd) {
  if (typeof cwd !== "string" || cwd === "" || cwd.includes("\0")) return null;
  const wanted = resolve(cwd);
  if (!(roots ?? []).some((root) => resolve(root) === wanted)) return null;
  return realpath(wanted).catch(() => null);
}

/**
 * Where [path] leads from [root], as it is on disk. Null when there is no
 * such thing, when it is not browsed, or when a link on the way would lead
 * out of the workspace.
 */
async function locate(root, path) {
  if (path === "") return root;
  if (typeof path !== "string" || path.includes("\0")) return null;
  const asked = relative(root, resolve(root, path));
  if (leaves(asked) || isSkipped(asked.split(sep))) return null;
  const real = await realpath(resolve(root, path)).catch(() => null);
  if (real === null) return null;
  const back = relative(root, real);
  if (leaves(back) || isSkipped(back.split(sep))) return null;
  return real;
}

const NOT_FOUND = { status: 404, body: { ok: false, error: "not found" } };

function kindOf(info) {
  if (!info) return null;
  if (info.isDirectory()) return "dir";
  if (info.isFile()) return "file";
  return null;
}

/** Lists the folder at [path] under [root]: folders first, each by name. */
export async function listDirectory(root, path = "") {
  const dir = await locate(root, path);
  const kind = kindOf(dir === null ? null : await stat(dir).catch(() => null));
  if (kind !== "dir") return NOT_FOUND;
  const seen = await readdir(dir, { withFileTypes: true }).catch(() => []);
  const entries = [];
  for (const entry of seen) {
    if (isSkipped([entry.name])) continue;
    let entryKind = kindOfDirent(entry);
    if (entry.isSymbolicLink()) {
      // A link is listed as what it leads to, as long as that is in the
      // workspace; one that leads out of it is not listed at all.
      const target = await locate(root, join(path, entry.name));
      if (target === null) continue;
      entryKind = kindOf(await stat(target).catch(() => null));
    }
    if (entryKind === null) continue;
    entries.push({ name: entry.name, kind: entryKind, size: 0 });
  }
  entries.sort((a, b) =>
    a.kind === b.kind ? a.name.localeCompare(b.name, "en") : a.kind === "dir" ? -1 : 1,
  );
  const shown = entries.slice(0, MAX_ENTRIES);
  await Promise.all(
    shown.map(async (entry) => {
      if (entry.kind !== "file") return;
      entry.size = (await stat(join(dir, entry.name)).catch(() => null))?.size ?? 0;
    }),
  );
  return {
    body: { ok: true, path, entries: shown, truncated: entries.length > shown.length },
  };
}

function kindOfDirent(entry) {
  if (entry.isDirectory()) return "dir";
  if (entry.isFile()) return "file";
  return null;
}

/** Reads the file at [path] under [root]: its text, or that it has none to show. */
export async function readFileUnder(root, path) {
  const file = await locate(root, path);
  if (file === null || path === "") return NOT_FOUND;
  const info = await stat(file).catch(() => null);
  if (kindOf(info) !== "file") return NOT_FOUND;
  const length = Math.min(info.size, MAX_FILE_BYTES);
  const handle = await open(file, "r");
  try {
    const buffer = Buffer.alloc(length);
    let read = 0;
    while (read < length) {
      const { bytesRead } = await handle.read(buffer, read, length - read, read);
      if (bytesRead === 0) break;
      read += bytesRead;
    }
    const chunk = buffer.subarray(0, read);
    // What has a NUL byte in its first part is not text, whatever it is called.
    const binary = chunk.includes(0);
    return {
      body: {
        ok: true,
        path,
        size: info.size,
        truncated: info.size > read,
        binary,
        content: binary ? "" : chunk.toString("utf8"),
      },
    };
  } finally {
    await handle.close();
  }
}

/**
 * Answers `/files` and `/file` for the hub.
 *
 * `rootsOf(entry)` gives the folders the agent's tasks run in: null when the
 * agent did not answer.
 */
export function fileRoutes({ rootsOf, log = () => {} }) {
  return async (url, entry) => {
    const reading = url.pathname === "/file";
    if (!reading && url.pathname !== "/files") return null;
    const known = await rootsOf(entry);
    if (known === null) {
      return { status: 504, body: { ok: false, error: "agent plugin did not answer" } };
    }
    const root = await rootFor(known, url.searchParams.get("cwd"));
    if (root === null) {
      return { status: 403, body: { ok: false, error: "not a workspace of this agent" } };
    }
    const path = url.searchParams.get("path") ?? "";
    try {
      return reading ? await readFileUnder(root, path) : await listDirectory(root, path);
    } catch (error) {
      log("files: " + String(error?.code ?? error));
      return { status: 500, body: { ok: false, error: "internal error" } };
    }
  };
}
