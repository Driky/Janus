// Reading fields out of parsed JSON answers without trusting their shape.

export function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

// The field's value, or undefined when `value` is not an object.
export function field(value: unknown, name: string): unknown {
  return isRecord(value) ? value[name] : undefined;
}
