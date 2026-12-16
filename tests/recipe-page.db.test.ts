// The recipe screens themselves, opened by someone who has had none of the foods: a recipe never hides.
import { afterAll, expect, test, vi } from "vitest";
import { sql } from "../lib/db/client.ts";

vi.mock("next/headers", () => ({ cookies: async () => ({ get: () => undefined, set: () => {}, delete: () => {} }), headers: async () => new Headers() }));

const { default: RecipePage } = await import("../app/recipes/[slug]/page.tsx");
const { default: CookPage } = await import("../app/recipes/[slug]/cook/page.tsx");
const open = (screen: typeof RecipePage | typeof CookPage, slug: string) => screen({ params: Promise.resolve({ slug }) });

afterAll(() => sql.end());

test("a recipe holding foods never had opens, and so does cooking along with it", async () => {
  await expect(open(RecipePage, "juice")).resolves.toBeTruthy();
  await expect(open(CookPage, "juice")).resolves.toBeTruthy();
});

test("a recipe that does not exist is missing", async () => {
  await expect(open(RecipePage, "no-such-recipe")).rejects.toThrow(/NEXT_HTTP_ERROR_FALLBACK;404/);
});
