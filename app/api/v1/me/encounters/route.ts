import { caller, json, sent, signInFirst } from "../../../../../lib/api/v1.ts";
import { ownedFoods, parseCatchItems, recordEncounters } from "../../../../../lib/db/encounters.ts";
import { whileSignedIn } from "../../../../../lib/db/sessions.ts";

/** Stores each time a food was had, and answers with which foods were new and the whole record after it. */
export async function POST(request: Request): Promise<Response> {
  const who = await caller(request);
  if (who instanceof Response) return who;
  const items = parseCatchItems((await sent(request)).encounters);
  if (!items) return json(400, { error: "send { encounters: [{ food, encounteredAt, form }] }; form is optional: raw, juiced or cooked; recipe is optional: the slug of the recipe it was in" });
  const recorded = await whileSignedIn(who.owner, (tx) => recordEncounters(items, who.owner, tx));
  if (!recorded) return signInFirst();
  const { added, unknown, misplaced } = recorded;
  // The lists let an app send the rest again, so one refused food never holds up the others.
  if (unknown.length > 0) return json(422, { error: `not foods in the Dex: ${unknown.join(", ")}`, unknown, misplaced: [] });
  if (misplaced.length > 0) {
    const refused = items.filter((i) => misplaced.includes(`${i.food} in ${i.recipe}`)).map(({ food, recipe }) => ({ food, recipe }));
    return json(422, { error: `not in a recipe this record holds: ${misplaced.join(", ")}`, unknown: [], misplaced: refused });
  }
  return json(200, { new: added, foods: await ownedFoods(who.owner) });
}
