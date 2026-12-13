import { Server, routePartykitRequest, type Connection, type WSMessage } from "partyserver";

// DRIFT multiplayer server (PartyServer on Cloudflare Workers).
// Each room = one match. Max 2 players.
// First to connect = p1 (floats up). Second = p2 (falls down).
// Relays gameplay messages from one client to the other.
//
// The server is also the authority for the shared random seed: when the
// match becomes ready (and on every rematch) it generates ONE seed and
// broadcasts it to BOTH players so their piece-sequence PRNGs stay in
// lockstep (same pieces, same order, on both phones).

function makeSeed(): number {
  // 32-bit unsigned seed.
  return (Math.floor(Math.random() * 0xffffffff) >>> 0);
}

export class DriftServer extends Server {
  // Connection ids of the (up to 2) REAL players, in join order. A rejected
  // third+ connection is never added here, so its later close does NOT trigger
  // an "opponent_left" to the two players. Held in memory: PartyServer does not
  // hibernate unless asked, so it lasts as long as the match's sockets.
  players: string[] = [];

  private sendTo(id: string, payload: string) {
    this.getConnection(id)?.send(payload);
  }

  onConnect(conn: Connection) {
    // Third+ player: reject immediately and do NOT register as a player.
    if (this.players.length >= 2) {
      conn.send(JSON.stringify({ type: "error", message: "room_full" }));
      conn.close();
      return;
    }

    // Register and assign role by join order.
    const role = this.players.length === 0 ? "p1" : "p2";
    this.players.push(conn.id);
    conn.send(JSON.stringify({ type: "role", role }));

    // Second player joined: notify both that match is ready, with a shared seed.
    if (this.players.length === 2) {
      const seed = makeSeed();
      const payload = JSON.stringify({ type: "ready", seed });
      for (const id of this.players) this.sendTo(id, payload);
    }
  }

  onClose(conn: Connection) {
    // Only a REAL player's departure notifies the opponent. A rejected extra
    // connection closing is ignored (it was never a player).
    if (!this.players.includes(conn.id)) return;
    this.players = this.players.filter((id) => id !== conn.id);
    const payload = JSON.stringify({ type: "opponent_left" });
    for (const id of this.players) this.sendTo(id, payload);
  }

  onMessage(sender: Connection, message: WSMessage) {
    // Ignore traffic from non-players (shouldn't happen -- they're closed).
    if (!this.players.includes(sender.id) || typeof message !== "string") return;

    // Rematch: a player requests a fresh match. The SERVER mints a new shared
    // seed and broadcasts it to BOTH players (including the requester) so both
    // boards reset to the same new piece sequence.
    let parsed: any = null;
    try { parsed = JSON.parse(message); } catch (_) { parsed = null; }

    if (parsed && parsed.type === "rematch_request") {
      const seed = makeSeed();
      const payload = JSON.stringify({ type: "rematch", seed });
      for (const id of this.players) this.sendTo(id, payload);
      return;
    }

    // All other messages: relay to the OTHER player only.
    for (const id of this.players) {
      if (id !== sender.id) this.sendTo(id, message);
    }
  }
}

// The client connects to /parties/main/<code>; "Main" is the Durable Object
// binding in wrangler.jsonc.
export default {
  async fetch(request: Request, env: Record<string, unknown>): Promise<Response> {
    return (await routePartykitRequest(request, env)) ?? new Response("DRIFT game server OK");
  },
};
