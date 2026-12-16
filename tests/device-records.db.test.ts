// Two devices on one account at once, and what the server says when it refuses part of an upload.
import { afterAll, afterEach, describe, expect, test } from "vitest";
import { DELETE as deleteMe } from "../app/api/v1/me/route.ts";
import { POST as upload } from "../app/api/v1/me/encounters/route.ts";
import { sql } from "../lib/db/client.ts";
import { ownedFoods, recordEncounters } from "../lib/db/encounters.ts";
import { eraseOwner, startSession, whileSignedIn } from "../lib/db/sessions.ts";
import { withSignInService } from "./helpers/db.ts";
import { localDatabaseUrl } from "./local-database.ts";

localDatabaseUrl("this test writes to the database");

const HAL = "99999999-9999-4999-8999-999999999999";
const at = (minute: number) => new Date(Date.UTC(2026, 10, 1, 0, minute)).toISOString();
const call = (method: string, token: string, body?: unknown) =>
  new Request("http://dex.test/api/v1", { method, headers: { authorization: `Bearer ${token}` }, body: body === undefined ? undefined : JSON.stringify(body) });

afterEach(async () => {
  await sql`delete from encounter where owner_id = ${HAL}`;
  await sql`delete from session where owner_id = ${HAL}`;
});
afterAll(() => sql.end());

describe("two devices at once", () => {
  test("a food arriving while the record is read does not break the answer", async () => {
    await recordEncounters([{ food: "carrot", encounteredAt: at(0) }], HAL);
    let reads = 0;
    const whileAnotherDeviceUploads = (async (strings: TemplateStringsArray, ...values: never[]) => {
      const rows = await sql(strings, ...values);
      reads += 1;
      if (reads === 1) await recordEncounters([{ food: "kale", encounteredAt: at(1) }], HAL);
      return rows;
    }) as unknown as typeof sql;

    const foods = await ownedFoods(HAL, whileAnotherDeviceUploads);

    expect(reads).toBeGreaterThan(0);
    expect(foods.map((f) => f.food)).toContain("carrot");
    expect(await ownedFoods(HAL)).toHaveLength(2);
  });

  test("deleting an account waits for an upload under way, then removes what it wrote", async () => {
    await withSignInService([HAL], async () => {
      await startSession(HAL, "hal@example.com");
      const order: string[] = [];
      let finish = () => {};
      let wrote = () => {};
      const written = new Promise<void>((done) => (wrote = done));
      const uploading = whileSignedIn(HAL, async (tx) => {
        await recordEncounters([{ food: "carrot", encounteredAt: at(0) }], HAL, tx);
        wrote();
        await new Promise<void>((done) => (finish = done));
        order.push("uploaded");
        return true;
      });
      await written;
      const deleting = eraseOwner(HAL).then(() => order.push("deleted"));
      await new Promise((done) => setTimeout(done, 50));
      expect(order).toEqual([]);
      finish();
      expect(await uploading).toBe(true);
      await deleting;
      expect(order).toEqual(["uploaded", "deleted"]);
      expect((await sql`select count(*)::int as n from encounter where owner_id = ${HAL}`)[0].n).toBe(0);
    });
  });

  test("an upload that starts after the account is gone is refused and keeps nothing", async () => {
    await withSignInService([HAL], async () => {
      const token = await startSession(HAL, "hal@example.com");
      const [deleted, uploaded] = await Promise.all([deleteMe(call("DELETE", token)), upload(call("POST", token, { encounters: [{ food: "carrot", encounteredAt: at(0) }] }))]);
      expect(deleted.status).toBe(204);
      expect([200, 401]).toContain(uploaded.status);
      expect(await whileSignedIn(HAL, async () => "ran")).toBeNull();
    });
    expect((await sql`select count(*)::int as n from encounter where owner_id = ${HAL}`)[0].n).toBe(0);
  });

  test("two devices uploading the same foods in opposite orders both succeed", async () => {
    const token = await startSession(HAL, "hal@example.com");
    const slugs = (await sql<{ slug: string }[]>`select slug from ingredient order by slug`).map((r) => r.slug);
    expect(slugs.length).toBeGreaterThan(10);
    for (let round = 0; round < 5; round++) {
      const send = (foods: string[], minute: number) => upload(call("POST", token, { encounters: foods.map((food) => ({ food, encounteredAt: at(minute) })) }));
      const answers = await Promise.all([send(slugs, round * 2), send([...slugs].reverse(), round * 2 + 1)]);
      expect(answers.map((a) => a.status)).toEqual([200, 200]);
    }
  });
});

describe("an upload the server refuses part of", () => {
  test("names the recipes that do not hold, so the app can send those foods without them", async () => {
    const token = await startSession(HAL, "hal@example.com");
    const res = await upload(call("POST", token, { encounters: [{ food: "carrot", encounteredAt: at(0), recipe: "moon-soup" }, { food: "kale", encounteredAt: at(0) }] }));
    expect(res.status).toBe(422);
    expect(await res.json()).toMatchObject({ unknown: [], misplaced: [{ food: "carrot", recipe: "moon-soup" }] });
    expect(await ownedFoods(HAL)).toEqual([]);
  });

  test("names the foods the Dex does not have, so the app can send the rest", async () => {
    const token = await startSession(HAL, "hal@example.com");
    const res = await upload(call("POST", token, { encounters: [{ food: "moon-rock", encounteredAt: at(0) }, { food: "kale", encounteredAt: at(0) }] }));
    expect(res.status).toBe(422);
    expect(await res.json()).toMatchObject({ unknown: ["moon-rock"], misplaced: [] });
  });
});
