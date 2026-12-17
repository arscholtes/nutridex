// Anything saved while its account is being deleted is refused, from the apps and from the web, and leaves nothing behind.
import { afterAll, afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { POST as saveRecipeRoute } from "../app/api/v1/me/recipes/route.ts";
import { PUT as putSkin } from "../app/api/v1/me/skin/route.ts";
import { sql } from "../lib/db/client.ts";
import { recordEncounters } from "../lib/db/encounters.ts";
import { startSession } from "../lib/db/sessions.ts";
import { PENDING_COOKIE, SESSION_COOKIE } from "../lib/encounter-cookies.ts";
import { localDatabaseUrl } from "./local-database.ts";

localDatabaseUrl("this test writes to the database");

const jar = new Map<string, string>();
const cookies = {
  get: (name: string) => (jar.has(name) ? { name, value: jar.get(name)! } : undefined),
  set: (name: string, value: string) => void jar.set(name, value),
  delete: (name: string) => void jar.delete(name),
};
vi.mock("next/headers", () => ({ cookies: async () => cookies, headers: async () => new Headers() }));
vi.mock("next/cache", () => ({ revalidatePath: () => {} }));

const { chooseSkin, saveRecipeAction } = await import("../app/actions.ts");
const { beginSession } = await import("../lib/auth/begin-session.ts");

const IVY = "abababab-abab-4bab-8bab-abababababab";
const draft = { name: "Ivy's carrots", servings: 1, ingredients: [{ food: "carrot", grams: 100, prepMethod: "raw" }], steps: [] };
const call = (method: string, token: string, body: unknown) =>
  new Request("http://dex.test/api/v1", { method, headers: { authorization: `Bearer ${token}` }, body: JSON.stringify(body) });

const clear = async () => {
  for (const table of ["encounter", "preference", "recipe", "session"]) await sql`delete from ${sql(table)} where owner_id = ${IVY}`;
};
const rowsLeft = async () =>
  (await sql`select (select count(*) from preference where owner_id = ${IVY})::int as skins, (select count(*) from recipe where owner_id = ${IVY})::int as recipes,
    (select count(*) from encounter where owner_id = ${IVY})::int as foods`)[0];

/** Saves while a deletion that has already cleared the account's rows has yet to finish. */
async function whileDeleting<T>(save: () => Promise<T>): Promise<T> {
  let saving!: Promise<T>;
  await sql.begin(async (tx) => {
    for (const table of ["session", "encounter", "preference", "recipe"]) await tx`delete from ${tx(table)} where owner_id = ${IVY}`;
    saving = save();
    saving.catch(() => {});
    await new Promise((done) => setTimeout(done, 80));
  });
  return saving;
}

beforeEach(async () => {
  jar.clear();
  await clear();
  jar.set(SESSION_COOKIE, await startSession(IVY, "ivy@example.com"));
  await recordEncounters([{ food: "carrot", encounteredAt: "2026-11-01T12:00:00.000Z" }], IVY);
});
afterEach(clear);
afterAll(() => sql.end());

describe("saving while the account is being deleted", () => {
  test("a skin from an app", async () => {
    const token = jar.get(SESSION_COOKIE)!;
    expect((await whileDeleting(() => putSkin(call("PUT", token, { skin: "arcade" })))).status).toBe(401);
    expect(await rowsLeft()).toEqual({ skins: 0, recipes: 0, foods: 0 });
  });

  test("a recipe from an app", async () => {
    const token = jar.get(SESSION_COOKIE)!;
    expect((await whileDeleting(() => saveRecipeRoute(call("POST", token, { recipe: draft })))).status).toBe(401);
    expect(await rowsLeft()).toEqual({ skins: 0, recipes: 0, foods: 0 });
  });

  test("a skin from the web", async () => {
    await whileDeleting(() => chooseSkin("arcade"));
    expect(await rowsLeft()).toEqual({ skins: 0, recipes: 0, foods: 0 });
  });

  test("a recipe from the web says you were signed out", async () => {
    expect(await whileDeleting(() => saveRecipeAction(draft))).toEqual({ problems: [expect.stringMatching(/signed out/)] });
    expect(await rowsLeft()).toEqual({ skins: 0, recipes: 0, foods: 0 });
  });
});

describe("with the account in place, the same saves go through", () => {
  test("from an app and from the web", async () => {
    const token = jar.get(SESSION_COOKIE)!;
    expect((await putSkin(call("PUT", token, { skin: "arcade" }))).status).toBe(200);
    expect((await saveRecipeRoute(call("POST", token, { recipe: draft }))).status).toBe(201);
    await chooseSkin("new-age");
    expect(await saveRecipeAction({ ...draft, name: "Ivy's other carrots" })).toHaveProperty("slug");
    expect(await rowsLeft()).toEqual({ skins: 1, recipes: 2, foods: 1 });
  });

  test("a recipe with something wrong still says what, and saves nothing", async () => {
    const res = await saveRecipeRoute(call("POST", jar.get(SESSION_COOKIE)!, { recipe: { ...draft, name: "" } }));
    expect(res.status).toBe(422);
    expect(await rowsLeft()).toMatchObject({ recipes: 0 });
  });

  test("signing in on the web moves what the browser held onto the account", async () => {
    jar.set(PENDING_COOKIE, JSON.stringify([{ food: "kale", encounteredAt: "2026-11-02T12:00:00.000Z" }]));
    await beginSession(cookies as never, { id: IVY, email: "ivy@example.com" });
    expect(await rowsLeft()).toMatchObject({ foods: 2 });
  });
});
