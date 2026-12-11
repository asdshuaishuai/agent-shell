/**
 * Line-delimited input with a hard cap per line.
 *
 * `readline` buffers a line until its newline arrives, with no upper bound: an
 * agent that prints a huge progress line, or writes something that is not text
 * at all, would grow the bridge's memory for as long as it keeps going. Past
 * the cap the line is dropped and everything up to its end is discarded, so
 * the next real message is not glued to the remains of the dropped one.
 */
export function readLines(stream, onLine, { maxLine = 4 * 1024 * 1024 } = {}) {
  let buffer = "";
  let discarding = false;
  stream.setEncoding("utf8");
  stream.on("data", (chunk) => {
    buffer += chunk;
    let newline;
    while ((newline = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, newline);
      buffer = buffer.slice(newline + 1);
      if (discarding || line.length > maxLine) {
        discarding = false;
        continue;
      }
      if (line.trim()) onLine(line);
    }
    if (buffer.length > maxLine) {
      buffer = "";
      discarding = true;
    }
  });
  return {
    get buffered() {
      return buffer.length;
    },
  };
}
