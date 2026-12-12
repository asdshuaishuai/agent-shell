import { redactText } from "./redact.mjs";

/** A string worth saying, or null. */
function said(value) {
  return typeof value === "string" && value !== "" ? value : null;
}

/**
 * What may be said of a provider, whatever its configuration holds.
 *
 * A provider's entry names where its models are served from and how to
 * authenticate to it. Only the first part leaves: the file it comes from
 * holds credentials, as literals, environment references or shell commands,
 * and none of them is a client's to see.
 */
export function publicProvider(provider) {
  if (!provider || typeof provider !== "object" || Array.isArray(provider)) {
    return null;
  }
  const models = Array.isArray(provider.models) ? provider.models : [];
  const baseUrl = said(provider.baseUrl);
  return {
    id: said(provider.id),
    baseUrl: baseUrl === null ? null : redactText(baseUrl),
    api: said(provider.api),
    models: models
      .map((model) => said(model && typeof model === "object" ? model.id : model))
      .filter((id) => id !== null),
  };
}

/**
 * Answers `/models` for the hub: where an agent's models are served from.
 *
 * `providersOf(entry)` gives the agent's providers as its plugin knows them,
 * or an empty list for an agent that says nothing about it. What reaches the
 * client is cut down by [publicProvider], whatever the plugin handed over.
 */
export function modelRoutes({ providersOf, log = () => {} }) {
  return async (url, entry) => {
    if (url.pathname !== "/models") return null;
    let known = [];
    try {
      known = (await providersOf(entry)) ?? [];
    } catch (error) {
      log("models: " + String(error?.code ?? error));
      return { status: 500, body: { ok: false, error: "internal error" } };
    }
    return {
      body: {
        ok: true,
        agent: entry.adapter ? entry.adapter.id : entry.link.agent.id,
        providers: known.map(publicProvider).filter(Boolean),
      },
    };
  };
}
