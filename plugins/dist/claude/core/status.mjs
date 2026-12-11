/** Shared hub queries for every plugin's MCP tools and status commands. */

import { loadBridgeToken } from "./auth.mjs";
import { redactText } from "./redact.mjs";

const QUERY_TIMEOUT_MS = 5000;

function queryHeaders() {
  const { token } = loadBridgeToken();
  return {
    accept: "application/json",
    ...(token ? { authorization: "Bearer " + token } : {}),
  };
}

function timeoutSignal() {
  return AbortSignal.timeout(QUERY_TIMEOUT_MS);
}

export function hubAddress({ host, port } = {}) {
  const bindHost = host ?? process.env.AGENT_SHELL_BRIDGE_HOST ?? "127.0.0.1";
  const bindPort = Number(port ?? process.env.AGENT_SHELL_BRIDGE_PORT ?? 8790);
  const probe = bindHost === "0.0.0.0" || bindHost === "::" ? "127.0.0.1" : bindHost;
  return {
    host: bindHost,
    port: bindPort,
    base: "http://" + probe + ":" + bindPort,
    endpoint: "ws://" + bindHost + ":" + bindPort,
  };
}

export async function statusText(options = {}) {
  const { base, endpoint } = hubAddress(options);
  try {
    const response = await fetch(base + "/health", {
      headers: queryHeaders(),
      signal: timeoutSignal(),
    });
    const body = await response.json();
    if (!response.ok) {
      return "Agent Shell bridge rejected the status query (HTTP " + response.status + ").";
    }
    const lines = [
      "Agent Shell bridge " + body.version + " on " + body.endpoint + " (" + body.clients + " client(s))",
    ];
    for (const [id, agent] of Object.entries(body.agents ?? {})) {
      const hosts = agent.hosts?.length ?? 0;
      lines.push(
        "- " + id + " (" + agent.title + ", " + agent.protocol + ") at " + agent.path + ": " + hosts + "/" + (agent.maxHosts ?? "?") + " host(s)",
      );
    }
    return lines.join("\n");
  } catch (error) {
    return "Agent Shell bridge is not reachable on " + endpoint + " (" + redactText(error) + ")";
  }
}

export async function workspacesText(agent, options = {}) {
  const { base, endpoint } = hubAddress(options);
  try {
    const query = agent ? "?agent=" + encodeURIComponent(agent) : "";
    const response = await fetch(base + "/workspaces" + query, {
      headers: queryHeaders(),
      signal: timeoutSignal(),
    });
    const body = await response.json();
    if (!response.ok) {
      return (body.error ?? "unknown agent") + "; available: " + (body.agents ?? []).join(", ");
    }
    const workspaces = Array.isArray(body.workspaces) ? body.workspaces : [];
    if (workspaces.length === 0) return "No workspaces found for " + body.agent + ".";
    const lines = workspaces.map((workspace) => {
      const updated = workspace.updatedAt ? " · " + workspace.updatedAt : "";
      return "- " + workspace.name + " (" + workspace.sessionCount + " task(s)" + updated + ")\n  " + workspace.cwd;
    });
    return [
      workspaces.length + " workspace(s) for " + body.agent + "; " + (body.maxHosts ?? 2) + " host(s) max.",
      ...lines,
    ].join("\n");
  } catch (error) {
    return "Agent Shell bridge is not reachable on " + endpoint + " (" + redactText(error) + ")";
  }
}
