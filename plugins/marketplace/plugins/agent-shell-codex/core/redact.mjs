/**
 * Credential redaction for everything the bridge writes to a log or returns
 * as a diagnostic.
 *
 * Agent stderr, proxy errors and URL fragments regularly carry tokens, so
 * the patterns are deliberately broad: a false positive only blanks part of a
 * log line, a false negative puts a secret in a terminal scrollback or an
 * issue report.
 *
 * The order matters: `Authorization: Bearer <token>` has to lose the token,
 * not just the word "Bearer" that a plain `key: value` rule stops at.
 */
const STEPS = [
  [/(\bBasic|\bBearer|\bToken)\s+[A-Za-z0-9._~+/=-]{8,}/gi, "$1 ***"],
  [/\bsk-[A-Za-z0-9_-]{8,}/gi, "sk-***"],
  [/\bgh[pousr]_[A-Za-z0-9]{20,}/gi, "***"],
  [/\bgithub_pat_[A-Za-z0-9_]{20,}/gi, "***"],
  [/\bAKIA[0-9A-Z]{16}/g, "***"],
  [/\bAIza[0-9A-Za-z_-]{35}/g, "***"],
  [/\bxox[baprs]-[A-Za-z0-9-]{10,}/gi, "***"],
  [/\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/g, "***"],
  [
    /("?(?:token|api[_-]?key|secret|password|passwd|authorization|access_token|refresh_token|cookie|set-cookie)"?\s*[:=]\s*"?)([^",\s}\\]+)/gi,
    "$1***",
  ],
  [
    /((?:token|key|secret|code|password|passwd|authorization|api_key|apikey|access_token|refresh_token)\s*[=:]\s*)[^&\s"']+/gi,
    "$1***",
  ],
];

export function redactText(value) {
  let text = String(value ?? "");
  for (const [pattern, replacement] of STEPS) {
    text = text.replace(pattern, replacement);
  }
  return text;
}
