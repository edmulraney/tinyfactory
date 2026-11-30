import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir, userInfo } from "node:os";
import { dirname, join } from "node:path";
import { parseEnv } from "node:util";
import { afterEach, beforeEach, expect, it, vi } from "vitest";

// A fake `npx`: its Vercel holds one project's Development variables, and its Neon that project's branches.
const execFileSync = vi.hoisted(() => vi.fn());
vi.mock("node:child_process", () => ({ execFileSync }));

const ENV_FILE = ".env.development.local";
const branch = `dev/${userInfo().username}`;
let vercel: { id: string; name: string };
let development: Record<string, string>;
let neon: { signedIn: boolean; branches: string[]; auth: (branch: string) => object };
let calls: string[];
let pulledInto: string;
let root: string;
const startedIn = process.cwd();

const toEnv = (variables: Record<string, string>) => Object.entries(variables).map(([variable, value]) => `${variable}="${value}"\n`).join("");
const valueOf = (args: string[], option: string) => args[args.indexOf(option) + 1];

beforeEach(() => {
  vercel = { id: "prj_1", name: "shop" };
  development = { DATABASE_URL: "postgres://production.example/app", NEON_PROJECT_ID: "quiet-wood-1" };
  neon = { signedIn: true, branches: ["main"], auth: (name) => ({ base_url: `https://auth.example/${name}` }) };
  calls = [];
  root = join(mkdtempSync(join(tmpdir(), "project-")), vercel.name);
  mkdirSync(join(root, "apps/web"), { recursive: true });
  process.chdir(join(root, "apps/web"));

  execFileSync.mockReset().mockImplementation((_npx: string, [, tool, ...args]: string[], options: { cwd: string; env: NodeJS.ProcessEnv }) => {
    const command = args.join(" ");
    calls.push(`${tool} ${command}`);
    if (tool === "vercel@latest") {
      // As Vercel's CLI resolves it: the project the directory is linked to, or the one `--project` names.
      const link = join(options.cwd, ".vercel/project.json");
      const asked = existsSync(link) ? JSON.parse(readFileSync(link, "utf8")).projectId : valueOf(args, "--project");
      if (asked !== vercel.id && asked !== vercel.name) throw new Error("Project not found");
      pulledInto = options.cwd;
      writeFileSync(join(pulledInto, "development.env"), toEnv(development));
      return "";
    }
    if (command === "auth") neon.signedIn = true;
    else if (!neon.signedIn && !options.env.NEON_API_KEY) throw new Error("Not signed in");
    else if (command.startsWith("branches list")) return JSON.stringify(neon.branches.map((name) => ({ name })));
    else if (command.startsWith("branches create")) neon.branches.push(valueOf(args, "--name"));
    else if (command.startsWith("connection-string")) return `postgres://${args[1]}.example/app\n`;
    else if (command.startsWith("neon-auth enable")) return JSON.stringify(neon.auth(valueOf(args, "--branch")));
    return "";
  });
});

afterEach(() => {
  process.chdir(startedIn);
  rmSync(dirname(root), { recursive: true });
});

const linkProject = () => {
  mkdirSync(join(root, ".vercel"));
  writeFileSync(join(root, ".vercel/project.json"), JSON.stringify({ projectId: vercel.id, orgId: "team_1" }));
};
const runScript = () => {
  vi.resetModules();
  return import("./dev-branch.mjs");
};
const written = () => parseEnv(readFileSync(ENV_FILE, "utf8"));

it("writes the address of the developer's own branch, for the project setup linked", async () => {
  linkProject();
  vercel.name = "named-unlike-the-directory";
  await runScript();
  expect(neon.branches).toEqual(["main", branch]);
  expect(written().DATABASE_URL).toBe(`postgres://${branch}.example/app`);
});

it("finds the project by the directory's name in a clone with no link", async () => {
  await runScript();
  expect(written().DATABASE_URL).toBe(`postgres://${branch}.example/app`);
});

it("leaves only its file in the project, and deletes the variables it pulled", async () => {
  linkProject();
  await runScript();
  expect(readdirSync(".")).toEqual([ENV_FILE]);
  expect(readdirSync(root).sort()).toEqual([".vercel", "apps"]);
  expect(existsSync(pulledInto)).toBe(false);
});

it("omits the variables Neon's integration and Vercel set", async () => {
  Object.assign(development, {
    DATABASE_URL_UNPOOLED: "postgres://production.example/app",
    POSTGRES_URL: "postgres://production.example/app",
    PGHOST: "production.example",
    VITE_NEON_AUTH_URL: "https://auth.example/main",
    VERCEL_OIDC_TOKEN: "token",
  });
  await runScript();
  expect(Object.keys(written())).toEqual(["DATABASE_URL"]);
});

it("copies the project's other Development variables, except one the developer's .env.local holds", async () => {
  Object.assign(development, { MODEL_KEY: "the project's", MAP_KEY: "the project's" });
  writeFileSync(".env.local", toEnv({ MODEL_KEY: "the developer's" }));
  await runScript();
  expect(written()).toMatchObject({ MAP_KEY: "the project's" });
  expect(written()).not.toHaveProperty("MODEL_KEY");
});

it("enables the branch's own Neon Auth when production's branch has it", async () => {
  development.NEON_AUTH_BASE_URL = "https://auth.example/main";
  await runScript();
  expect(written().NEON_AUTH_BASE_URL).toBe(`https://auth.example/${branch}`);
  expect(Buffer.from(written().NEON_AUTH_COOKIE_SECRET ?? "", "base64")).toHaveLength(32);
});

it("enables no Neon Auth when production's branch has none", async () => {
  await runScript();
  expect(Object.keys(written())).toEqual(["DATABASE_URL"]);
  expect(calls.join("\n")).not.toContain("neon-auth");
});

it("reuses the branch an earlier run created, when the file was deleted", async () => {
  neon.branches.push(branch);
  await runScript();
  expect(neon.branches).toEqual(["main", branch]);
  expect(written().DATABASE_URL).toBe(`postgres://${branch}.example/app`);
});

it("calls neither Vercel nor Neon once the file exists", async () => {
  writeFileSync(ENV_FILE, toEnv({ DATABASE_URL: "postgres://kept.example/app" }));
  await runScript();
  expect(calls).toEqual([]);
  expect(written().DATABASE_URL).toBe("postgres://kept.example/app");
});

it("signs in to Neon through the browser when nobody is signed in", async () => {
  neon.signedIn = false;
  await runScript();
  expect(calls).toContain("neonctl@latest auth");
  expect(written().DATABASE_URL).toBe(`postgres://${branch}.example/app`);
});

it("signs in to Neon with the key the Development variables hold, and starts no browser sign-in", async () => {
  neon.signedIn = false;
  development.NEON_API_KEY = "key";
  await runScript();
  expect(calls).not.toContain("neonctl@latest auth");
  expect(written().DATABASE_URL).toBe(`postgres://${branch}.example/app`);
});

it("throws before calling Neon, and writes no file, when the Development variables hold no Neon project", async () => {
  delete development.NEON_PROJECT_ID;
  await expect(runScript()).rejects.toThrow("NEON_PROJECT_ID");
  expect(calls).toHaveLength(1);
  expect(existsSync(ENV_FILE)).toBe(false);
});

it("throws, and writes no file, when Neon returns no auth address", async () => {
  development.NEON_AUTH_BASE_URL = "https://auth.example/main";
  neon.auth = () => ({});
  await expect(runScript()).rejects.toThrow("NEON_AUTH_BASE_URL");
  expect(existsSync(ENV_FILE)).toBe(false);
});
