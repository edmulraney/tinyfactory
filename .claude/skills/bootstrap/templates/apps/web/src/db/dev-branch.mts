import { execFileSync, type StdioOptions } from "node:child_process";
import { randomBytes } from "node:crypto";
import { cpSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir, userInfo } from "node:os";
import { basename, join, resolve } from "node:path";
import { parseEnv } from "node:util";

// Run by `pnpm dev`, before the migrations and the app (ARCHITECTURE.md, "Environments"). Writes the
// Vercel project's Development variables to the file only `next dev` reads, with the developer's
// own Neon branch in place of production's database.
const ENV_FILE = ".env.development.local";
const OWN_ENV_FILE = ".env.local";
const ROOT = resolve("../..");
const VERCEL = ["--yes", "vercel@latest"];
const NEONCTL = ["--yes", "neonctl@latest"];
// Set by Neon's integration, for production's database, or by Vercel itself (decisions S717j).
const PLATFORM_VARIABLE = /^(DATABASE_URL|PG|POSTGRES_|NEON_|VITE_NEON_|VERCEL)/;

// Once the file exists, neither Vercel nor Neon is called (decisions S717d).
if (!existsSync(ENV_FILE)) {
  // The pulled file holds production's password, and is deleted with this directory (decisions S717e).
  const directory = mkdtempSync(join(tmpdir(), "vercel-"));
  let development: NodeJS.Dict<string>;
  try {
    // The link setup wrote, or in a clone without one, the directory's name (decisions S717f).
    const link = ".vercel/project.json";
    const linked = existsSync(join(ROOT, link));
    if (linked) cpSync(join(ROOT, link), join(directory, link));
    // The child inherits the terminal, so the developer can sign in to Vercel.
    execFileSync(
      "npx",
      [...VERCEL, "env", "pull", "development.env", "--yes", "--environment", "development", ...(linked ? [] : ["--project", basename(ROOT)])],
      { cwd: directory, stdio: "inherit" },
    );
    development = parseEnv(readFileSync(join(directory, "development.env"), "utf8"));
  } finally {
    rmSync(directory, { recursive: true });
  }
  const project = development.NEON_PROJECT_ID;
  if (!project) throw new Error("The Vercel project's Development variables hold no NEON_PROJECT_ID");

  // neonctl signs in with NEON_API_KEY when the Development variables hold one, and through the
  // browser otherwise (decisions S717h). `me` is its only command that never starts a sign-in.
  const key = development.NEON_API_KEY;
  const env = { ...process.env, ...(key ? { NEON_API_KEY: key } : {}) };
  const neonctl = (args: string[], stdio: StdioOptions) => execFileSync("npx", [...NEONCTL, ...args], { encoding: "utf8", stdio, env });
  try {
    neonctl(["me"], "ignore");
  } catch {
    console.log("Approve the Neon sign-in in the browser.");
    neonctl(["auth"], "inherit");
  }

  // The child inherits stderr, so the developer sees its error.
  const neon = (...args: string[]) => neonctl([...args, "--project-id", project], ["inherit", "pipe", "inherit"]).trim();
  const name = `dev/${userInfo().username}`;
  const branches: { name: string }[] = JSON.parse(neon("branches", "list", "--output", "json"));
  if (!branches.some((branch) => branch.name === name)) neon("branches", "create", "--name", name);

  const branch: Record<string, string | undefined> = { DATABASE_URL: neon("connection-string", name) };
  // Development holds this address only when production's branch has Neon Auth (decisions S717g).
  if (development.NEON_AUTH_BASE_URL) {
    // `enable` returns the auth a branch already has: one record, or an array of one.
    const auth: { base_url?: string } = [JSON.parse(neon("neon-auth", "enable", "--branch", name, "--output", "json"))].flat()[0];
    branch.NEON_AUTH_BASE_URL = auth.base_url;
    branch.NEON_AUTH_COOKIE_SECRET = randomBytes(32).toString("base64");
  }
  // The file is written only once, so never with a value missing.
  const missing = Object.keys(branch).filter((variable) => !branch[variable]);
  if (missing.length > 0) throw new Error(`Neon gave no value for ${missing.join(", ")}, so ${ENV_FILE} was not written`);

  // `next dev` reads this file before `.env.local`, so a variable the developer set there is left out (decisions S717i).
  const own = existsSync(OWN_ENV_FILE) ? parseEnv(readFileSync(OWN_ENV_FILE, "utf8")) : {};
  const copied = Object.entries(development).filter(([variable]) => !PLATFORM_VARIABLE.test(variable) && !(variable in own));
  writeFileSync(ENV_FILE, [...copied, ...Object.entries(branch)].map(([variable, value]) => `${variable}="${value}"\n`).join(""));
  console.log(`${ENV_FILE} holds the Vercel project's Development variables and the addresses of the database branch ${name}.`);
}
