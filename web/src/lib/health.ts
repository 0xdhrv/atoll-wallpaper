export interface HealthPayload {
  status: "ok";
  name: string;
}

export function healthPayload(name: string): HealthPayload {
  return { status: "ok", name };
}
