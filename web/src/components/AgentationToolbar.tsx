import { Agentation } from "agentation";

/** Dev-only visual feedback toolbar. Synced to the local agentation-mcp server. */
export default function AgentationToolbar() {
  return <Agentation endpoint="http://localhost:4747" />;
}
