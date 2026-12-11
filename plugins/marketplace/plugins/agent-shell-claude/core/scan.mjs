import { open, readdir, stat } from "node:fs/promises";
import { isAbsolute as pathIsAbsolute, join } from "node:path";

/** Newest JSONL files under a bounded directory tree. */
export async function recentJsonlFiles(root, { limit = 200, depth = 4 } = {}) {
  const files = [];
  async function walk(dir, level) {
    let entries;
    try {
      entries = await readdir(dir, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      const full = join(dir, entry.name);
      if (entry.isDirectory()) {
        if (level > 0) await walk(full, level - 1);
      } else if (entry.name.endsWith(".jsonl")) {
        try {
          const info = await stat(full);
          files.push({ path: full, mtimeMs: info.mtimeMs });
        } catch {
          // gone
        }
      }
    }
  }
  await walk(root, depth);
  files.sort((a, b) => b.mtimeMs - a.mtimeMs);
  return files.slice(0, limit);
}

/** Reads the first `bytes` of a file as UTF-8. */
export async function readHead(file, bytes = 96 * 1024) {
  let handle;
  try {
    const info = await stat(file);
    const length = Math.min(info.size, bytes);
    handle = await open(file, "r");
    const buffer = Buffer.alloc(length);
    if (length > 0) await handle.read(buffer, 0, length, 0);
    return buffer.toString("utf8");
  } catch {
    return "";
  } finally {
    await handle?.close().catch(() => {});
  }
}

/**
 * The workspace of a Claude Code session, taken only from a parsed top-level
 * `cwd`. A regex over the raw head would also match a prompt that happens to
 * contain `"cwd":"..."`, which would let prompt text advertise an arbitrary
 * directory as a workspace.
 */
export function claudeSessionCwd(head, { isAbsolute = pathIsAbsolute } = {}) {
  for (const line of head.split("\n")) {
    if (!line.trim()) continue;
    let entry;
    try {
      entry = JSON.parse(line);
    } catch {
      continue;
    }
    if (typeof entry?.cwd === "string" && isAbsolute(entry.cwd)) return entry.cwd;
  }
  return null;
}

/** Pulls the first user-facing text out of a Claude Code JSONL head. */
export function claudeFirstUserText(text) {
  for (const line of text.split("\n")) {
    if (!line.trim()) continue;
    let entry;
    try {
      entry = JSON.parse(line);
    } catch {
      continue;
    }
    if (entry?.type !== "user" || entry?.message?.role !== "user") continue;
    const content = entry.message.content;
    if (typeof content === "string") {
      const clean = content.replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
      if (clean) return clean.slice(0, 140);
    } else if (Array.isArray(content)) {
      const block = content.find((item) => item?.type === "text");
      const clean = block?.text?.replace(/\s+/g, " ").trim();
      if (clean) return clean.slice(0, 140);
    }
  }
  return null;
}

/** Pulls the first user message out of a Codex rollout JSONL head. */
export function codexFirstUserText(text) {
  for (const line of text.split("\n")) {
    if (!line.trim()) continue;
    let entry;
    try {
      entry = JSON.parse(line);
    } catch {
      continue;
    }
    if (entry?.type === "event_msg" && entry?.payload?.type === "user_message") {
      const message = entry.payload.message;
      if (typeof message === "string" && message.trim()) {
        return message.replace(/\s+/g, " ").trim().slice(0, 140);
      }
    }
    if (entry?.type === "response_item" && entry?.payload?.role === "user") {
      const content = entry.payload.content;
      const block = Array.isArray(content)
        ? content.find((item) => item?.type === "input_text" || item?.type === "text")
        : null;
      const clean = (typeof content === "string" ? content : block?.text)
        ?.replace(/\s+/g, " ")
        .trim();
      if (clean) return clean.slice(0, 140);
    }
  }
  return null;
}
