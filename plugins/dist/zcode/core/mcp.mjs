/**
 * Shared MCP connector.
 *
 * Every host that can load an MCP server (StepCode, ZCode, MiniMax Code) gets
 * the same stdio JSON-RPC loop; a plugin only declares its tools.
 */
export function startMcpServer({ name, version, tools = [] }) {
  const byName = new Map(tools.map((tool) => [tool.name, tool]));

  function send(message) {
    process.stdout.write(JSON.stringify(message) + "\n");
  }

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
        reply(id, { content: [{ type: "text", text: String(error) }], isError: true });
      }
      return;
    }
    if (id !== undefined) replyError(id, -32601, "Unknown method: " + method);
  }

  const MAX_LINE = 4 * 1024 * 1024;
  let input = "";
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (chunk) => {
    input += chunk;
    if (input.length > MAX_LINE && input.indexOf("\n") < 0) {
      // Unterminated line: drop it instead of growing without bound.
      input = "";
      return;
    }
    let newline;
    while ((newline = input.indexOf("\n")) >= 0) {
      const line = input.slice(0, newline).trim();
      input = input.slice(newline + 1);
      if (!line) continue;
      if (line.length > MAX_LINE) continue;
      let message;
      try {
        message = JSON.parse(line);
      } catch {
        continue;
      }
      void handle(message);
    }
  });
}
