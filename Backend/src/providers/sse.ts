/** Server-Sent Events reader (fetch stream -> parsed events). */
export interface SseFrame {
  event: string;
  data: string;
}

export async function* iterateSse(body: ReadableStream<Uint8Array>): AsyncGenerator<SseFrame> {
  const reader = body.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  let event = "message";
  const dataLines: string[] = [];

  try {
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      buffer += decoder.decode(value, { stream: true });
      let idx: number;
      while ((idx = buffer.indexOf("\n")) >= 0) {
        const line = buffer.slice(0, idx).replace(/\r$/, "");
        buffer = buffer.slice(idx + 1);
        if (line === "") {
          if (dataLines.length > 0) {
            yield { event, data: dataLines.join("\n") };
            dataLines.length = 0;
          }
          event = "message";
          continue;
        }
        if (line.startsWith(":")) continue;
        if (line.startsWith("event:")) event = line.slice(6).trim();
        else if (line.startsWith("data:")) dataLines.push(line.slice(5).trimStart());
        else dataLines.push(line);
      }
    }
    if (dataLines.length > 0) yield { event, data: dataLines.join("\n") };
  } finally {
    reader.releaseLock();
  }
}

export function sseJson(frame: SseFrame): unknown {
  try {
    return JSON.parse(frame.data);
  } catch {
    return null;
  }
}
