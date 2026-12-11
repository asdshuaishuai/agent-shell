/**
 * Shared MCP connector.
 *
 * Every host that can load an MCP server (StepCode, ZCode, MiniMax Code) gets
 * the same stdio JSON-RPC loop; a plugin only declares its tools.
 */
import { readLines } from "./lines.mjs";
import { redactText } from "./redact.mjs";
export function startMcpServer({ name, version, tools = [] }) {
  const byName = new Map(tools.map((tool) => [tool.name, tool]));

  function send(message) {
    try {
      process.stdout.write(JSON.stringify(message) + "\n");
    } catch {
      // The host closed stdout; there is nobody left to answer.
    }
  }

  // A host that exits can close stdout while a reply is still being written.
  process.stdout.on("error", (error) => {
    if (error?.code === "EPIPE") process.exit(0);
  });

  function reply(id, result) {
    send({ jsonrpc: "2.0", id, result });
  }

  function replyError(id, code, message) {
    send({ jsonrpc: "2.0", id, error: { code, message } });
  }

  async function handle(message) {
    const id = message?.id;
    const method = message?.method;
    if (method === "initialize") {
      reply(id, {
        protocolVersion: message?.params?.protocolVersion ?? "2025-11-25",
        capabilities: { tools: {} },
        serverInfo: { name, version },
      });
      return;
    }
    if (method === "notifications/initialized") return;
    if (method === "ping") {
      reply(id, {});
      return;
    }
    if (method === "tools/list") {
      reply(id, {
        tools: tools.map((tool) => ({
          name: tool.name,
          description: tool.description,
          inputSchema: tool.inputSchema ?? { type: "object", properties: {} },
        })),
      });
      return;
    }
    if (method === "tools/call") {
      const tool = byName.get(message?.params?.name);
      if (!tool) {
        replyError(id, -32602, "Unknown tool: " + message?.params?.name);
        return;
      }
      try {
        const text = await tool.handler(message?.params?.arguments ?? {});
        reply(id, { content: [{ type: "text", text }] });
      } catch (error) {
        // A failure text reaches the agent's transcript; keep it free of
        // credentials the underlying client may have printed.
        reply(id, { content: [{ type: "text", text: redactText(error) }], isError: true });
      }
      return;
    }
    if (id !== undefined) replyError(id, -32601, "Unknown method: " + method);
  }

  readLines(process.stdin, (line) => {
    let message;
    try {
      message = JSON.parse(line);
    } catch {
      return;
    }
    void handle(message);
  });
}
