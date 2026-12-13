// Protocol test against a running server:  npm run dev  (then)  npm test
// Point it elsewhere with SERVER=wss://host npm test
import assert from "node:assert/strict";

const SERVER = process.env.SERVER || "ws://127.0.0.1:8787";
const code = () => String(Math.floor(1000 + Math.random() * 9000));
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

async function join(room) {
  const ws = new WebSocket(`${SERVER}/parties/main/${room}`);
  const got = [];
  ws.onmessage = (e) => got.push(JSON.parse(e.data));
  await new Promise((ok, fail) => { ws.onopen = ok; ws.onerror = () => fail(new Error("cannot connect to " + SERVER)); });
  await wait(300);
  return { ws, got, take: () => got.splice(0) };
}

const room = code();
const a = await join(room);
assert.deepEqual(a.take(), [{ type: "role", role: "p1" }]);
const b = await join(room);
const bMsgs = b.take(), aMsgs = a.take();
assert.deepEqual(bMsgs[0], { type: "role", role: "p2" });
assert.equal(aMsgs[0].type, "ready");
assert.equal(bMsgs[1].seed, aMsgs[0].seed);
console.log("ok  roles assigned, both get the same seed");

const other = await join(code() + "0");
a.ws.send(JSON.stringify({ k: "mv", x: 3 }));
await wait(300);
assert.deepEqual(b.take(), [{ k: "mv", x: 3 }]);
assert.deepEqual(a.take(), []);
assert.deepEqual(other.take(), [{ type: "role", role: "p1" }]);
console.log("ok  relay reaches the opponent only, rooms are separate");

b.ws.send(JSON.stringify({ type: "rematch_request" }));
await wait(300);
const [ra] = a.take(), [rb] = b.take();
assert.equal(ra.type, "rematch");
assert.equal(ra.seed, rb.seed);
console.log("ok  rematch sends both a new shared seed");

const third = await join(room);
assert.deepEqual(third.take(), [{ type: "error", message: "room_full" }]);
await wait(300);
assert.deepEqual(a.take(), []);
assert.deepEqual(b.take(), []);
console.log("ok  third player is turned away without disturbing the match");

b.ws.close();
await wait(500);
assert.deepEqual(a.take(), [{ type: "opponent_left" }]);
console.log("ok  leaving notifies the opponent");

a.ws.close();
await wait(300);
const again = await join(room);
assert.deepEqual(again.take(), [{ type: "role", role: "p1" }]);
console.log("ok  an emptied room can be reused");
for (const c of [again, other, third]) c.ws.close();
process.exit(0);
