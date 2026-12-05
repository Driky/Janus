// Where the tool reports what it does. Warnings and errors become GitHub
// Actions annotations (workflow commands), which the run's summary lists.
export type Log = {
  info(message: string): void;
  warning(message: string): void;
  error(message: string): void;
};

export function annotationLog(write: (line: string) => void): Log {
  return {
    info: (message) => write(message),
    warning: (message) => write(`::warning::${escapeData(message)}`),
    error: (message) => write(`::error::${escapeData(message)}`),
  };
}

// A workflow command ends at the end of its line, so its message escapes
// line breaks, and the percent sign that starts an escape.
function escapeData(message: string): string {
  return message.replaceAll("%", "%25").replaceAll("\r", "%0D").replaceAll("\n", "%0A");
}
