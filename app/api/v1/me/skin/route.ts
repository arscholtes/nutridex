import { caller, json, sent, signInFirst } from "../../../../../lib/api/v1.ts";
import { saveSkin } from "../../../../../lib/db/preferences.ts";
import { whileSignedIn } from "../../../../../lib/db/sessions.ts";
import { parseSkin } from "../../../../../lib/skins.ts";

/** Remembers the signed-in person's skin for every device. */
export async function PUT(request: Request): Promise<Response> {
  const who = await caller(request);
  if (who instanceof Response) return who;
  const skin = parseSkin((await sent(request)).skin);
  if (!skin) return json(400, { error: "that is not a skin NutriDex has" });
  const saved = await whileSignedIn(who.owner, async (tx) => {
    await saveSkin(skin, who.owner, tx);
    return { skin };
  });
  return saved ? json(200, saved) : signInFirst();
}
