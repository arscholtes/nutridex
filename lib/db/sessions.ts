// Who is signed in, and everything one signed-in person owns. Reading and writing sessions happens only here.
import { createHash, randomBytes } from "node:crypto";
import { sql } from "./client.ts";
import { catchRows, encounterRows, type CatchRow, type EncounterRow } from "./encounters.ts";
import { savedSkin } from "./preferences.ts";
import { ownedRecipes, type RecipeDraft } from "./recipes.ts";
import type { Skin } from "../skins.ts";

type Sql = typeof sql;

export type Session = { owner: string; email: string };

export const SESSION_DAYS = 90;

// The browser holds the token and the database holds only its hash, so a copy of this table signs nobody in.
const hashOf = (token: string) => createHash("sha256").update(token).digest("hex");

/**
 * @param owner [string] the person, as the sign-in service knows them
 * @param email [string] the address they just proved
 * @return [Promise<string>] the token for this browser to keep
 */
export async function startSession(owner: string, email: string, q: Sql = sql): Promise<string> {
  const token = randomBytes(32).toString("base64url");
  await q`insert into session (token_hash, owner_id, email, expires_at) values (${hashOf(token)}, ${owner}, ${email}, now() + make_interval(days => ${SESSION_DAYS}))`;
  return token;
}

/** @return [Promise<Session | null>] who a browser's token belongs to, or null when it is missing, ended or expired */
export async function sessionFor(token: string | undefined, q: Sql = sql): Promise<Session | null> {
  if (!token) return null;
  const [row] = await q<Session[]>`select owner_id as owner, email from session where token_hash = ${hashOf(token)} and expires_at > now()`;
  return row ?? null;
}

/** Signs one browser out. */
export async function endSession(token: string, q: Sql = sql): Promise<void> {
  await q`delete from session where token_hash = ${hashOf(token)}`;
}

export type OwnerRecord = { encounters: EncounterRow[]; catches: CatchRow[]; skin: Skin | null; recipes: (RecipeDraft & { slug: string })[] };

/** @return [Promise<OwnerRecord>] everything stored for one person */
export async function ownerRecord(owner: string, q: Sql = sql): Promise<OwnerRecord> {
  return { encounters: await encounterRows(owner, q), catches: await catchRows(owner, q), skin: await savedSkin(owner, q), recipes: await ownedRecipes(owner, q) };
}

/**
 * Runs a write for someone only while their account exists, as one transaction. It holds their sessions until the
 * write is done, so deleting the account waits for it and then removes what it wrote.
 * @param owner [string] the signed-in person
 * @param work [(tx: Sql) => Promise<T>] the write
 * @return [Promise<T | null>] what the write returned, or null when the account is gone and nothing ran
 */
export async function whileSignedIn<T>(owner: string, work: (tx: Sql) => Promise<T>): Promise<T | null> {
  const done = await sql.begin(async (tx) => {
    const held = await tx`select 1 from session where owner_id = ${owner} for share`;
    return { result: held.length === 0 ? null : await work(tx as unknown as Sql) };
  });
  return done.result as T | null;
}

/**
 * Removes every row one person owns, signs them out everywhere, and removes them from the sign-in service,
 * whose users live in this database's auth schema. All of it happens or none of it does.
 */
export async function eraseOwner(owner: string, q: Sql = sql): Promise<void> {
  await q.begin(async (tx) => {
    // First, so it waits for any write `whileSignedIn` is holding the account open for, and the rest removes its rows.
    await tx`delete from session where owner_id = ${owner}`;
    await tx`delete from encounter where owner_id = ${owner}`;
    await tx`delete from preference where owner_id = ${owner}`;
    await tx`delete from recipe where owner_id = ${owner}`;
    await tx`delete from auth.users where id = ${owner}`;
  });
}
