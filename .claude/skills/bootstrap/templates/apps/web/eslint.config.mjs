import { defineConfig, globalIgnores } from "eslint/config";
import nextVitals from "eslint-config-next/core-web-vitals";
import nextTs from "eslint-config-next/typescript";
import { plugin as shadcn } from "@shadcn/lint";
import tailwind from "eslint-plugin-better-tailwindcss";

const useTheIndex =
  "Import a module through its index.ts (@/domain/<module>). What several modules or screens share with no product knowledge goes in src/lib.";
const pastTheIndex = { group: ["@/domain/*/**", "**/domain/*/**"], message: useTheIndex };
// Matches `../other-module/file`. A module imports its own files by relative path (./key-cipher).
const besideTheModule = { regex: "^\\.\\./[^./][^/]*/.+", message: useTheIndex };

const folder = (name) => [`@/${name}`, `@/${name}/**`, `**/${name}`, `**/${name}/**`];

// A later block for the same rule replaces an earlier one, so each block lists every pattern for its files.
const mayNotImport = (files, folders, message, ...more) => ({
  files,
  rules: { "no-restricted-imports": ["error", { patterns: [{ group: folders.flatMap(folder), message }, ...more] }] },
});

// Reports every file the block matches, by selecting its Program node.
const misplaced = (files, ignores, message) => ({
  files,
  ignores,
  rules: { "no-restricted-syntax": ["error", { selector: "Program", message }] },
});

const useTheClient =
  "Call outboundFetch in src/lib/outbound, which sets a time limit. fetch itself may only ask one of the app's own routes, by a path such as /api/races.";

// One leading slash ("/api/races", `/api/races?query=${text}`) is the app's own server; "//host" is another host.
const ownRoute = (node) => {
  const start = node?.type === "Literal" ? node.value : node?.type === "TemplateLiteral" ? node.quasis[0].value.cooked : null;
  return typeof start === "string" && start.startsWith("/") && !start.startsWith("//");
};

// Only outboundFetch may call an external service, so none is called without a timeout; fetch may
// call the app's own routes (ARCHITECTURE.md, "External services"; decisions S688a). A selector
// cannot tell the global fetch from a variable of that name, so this rule resolves each reference.
const outboundOnly = {
  rules: {
    "fetch-own-routes-only": {
      meta: { type: "problem", schema: [], messages: { outbound: useTheClient } },
      create: (context) => ({
        "Program:exit"(program) {
          const global = context.sourceCode.getScope(program);
          // A global the config declares, as the browser's are, resolves to it; an undeclared one stays in `through`.
          const references = [...(global.set.get("fetch")?.references ?? []), ...global.through.filter(({ identifier }) => identifier.name === "fetch")];
          for (const { identifier } of references) {
            const call = identifier.parent;
            if (call.type === "CallExpression" && call.callee === identifier && ownRoute(call.arguments[0])) continue;
            context.report({ node: identifier, messageId: "outbound" });
          }
        },
      }),
    },
  },
};

// A caller cannot name a type written inline in an exported signature (ARCHITECTURE.md, "Types are the contract").
const inlineObjectType = {
  selector:
    ":matches(ExportNamedDeclaration > FunctionDeclaration, ExportNamedDeclaration > VariableDeclaration > VariableDeclarator > ArrowFunctionExpression) > :matches(.params, .returnType) TSTypeLiteral",
  message: "An exported function of a module takes and returns named types. Declare this object type in the module's types.ts.",
};

// A selector cannot tell an imported function from a global such as setTimeout, so this rule resolves
// the name's declaration.
const namedContract = {
  rules: {
    "no-return-type-of-module": {
      meta: { type: "problem", schema: [], messages: { named: "Import the named type the module's function answers, not the ReturnType of the function." } },
      create: (context) => ({
        "TSTypeReference[typeName.name='ReturnType'] TSTypeQuery > Identifier.exprName"(node) {
          const declared = context.sourceCode.getScope(node).references.find((reference) => reference.identifier === node)?.resolved?.defs[0];
          if (declared?.type === "ImportBinding" && /^@\/domain\//.test(declared.parent.source.value)) context.report({ node, messageId: "named" });
        },
      }),
    },
  },
};

const eslintConfig = defineConfig([
  ...nextVitals,
  ...nextTs,
  // src/proxy.ts guards the screens, and Next.js requires it directly in src.
  mayNotImport(
    ["src/app/**", "src/proxy.ts"],
    ["db"],
    "A screen does not touch the database. Call a use case of a module in src/domain.",
    // A module's state.ts is pure and runs in the browser, where the index would bring the database's code.
    { group: [...pastTheIndex.group, "!@/domain/*/state"], message: useTheIndex },
  ),
  mayNotImport(
    ["src/components/**"],
    ["app", "domain", "db"],
    "The design system holds no product knowledge: it imports src/lib alone. A product component goes in src/app.",
  ),
  mayNotImport(["src/lib/**"], ["app", "components", "domain", "db"], "A helper in src/lib imports nothing of the product's."),
  mayNotImport(["src/db/**"], ["app", "components", "domain"], "The database's folder imports src/lib alone."),
  mayNotImport(
    ["src/domain/**"],
    ["app", "components"],
    "A module of src/domain imports no screen and no component.",
    pastTheIndex,
    besideTheModule,
  ),
  // A unit test has no database, so a module's test mocks the repository of each module its use cases call.
  mayNotImport(
    ["src/domain/**/*.test.ts"],
    ["app", "components"],
    "A module of src/domain imports no screen and no component.",
    { group: [...pastTheIndex.group, "!@/domain/*/repository"], message: useTheIndex },
    besideTheModule,
  ),
  {
    files: ["src/domain/**/*.ts"],
    ignores: ["src/domain/**/*.test.ts", "src/domain/*/index.ts"],
    rules: { "no-restricted-syntax": ["error", inlineObjectType] },
  },
  {
    files: ["src/**/*.{ts,tsx}"],
    plugins: { "named-contract": namedContract },
    rules: { "named-contract/no-return-type-of-module": "error" },
  },
  // A type or function re-exported from a repository or src/db would tie every caller to the table's shape.
  {
    files: ["src/domain/*/index.ts"],
    rules: {
      "no-restricted-syntax": [
        "error",
        {
          selector: ":matches(ExportNamedDeclaration, ExportAllDeclaration)[source.value=/^(@\\/db(\\/|$)|\\.\\/repository$)/]",
          message: "A module's index does not re-export from its repository or from src/db. Declare what a caller needs in the module.",
        },
        inlineObjectType,
      ],
    },
  },
  // One component per file, so a reader finds it by name (ARCHITECTURE.md, "Structure"). shadcn ships
  // several in a file, and its files stay as generated.
  {
    files: ["src/**/*.tsx"],
    ignores: ["src/components/ui/**"],
    rules: { "react/no-multi-comp": "error" },
  },
  misplaced(
    ["src/**"],
    ["src/{app,components,domain,lib,db}/**", "src/proxy.ts"],
    "src holds five folders (app, components, domain, lib, db) and the files Next.js requires loose in it. Move this file into one of the five.",
  ),
  misplaced(["src/domain/*"], [], "A file of src/domain belongs to a module: move it to src/domain/<module>."),
  misplaced(["src/lib/*"], [], "Each helper in src/lib is a folder: move this file to src/lib/<name>/index.ts."),
  // DESIGN.md as a check: src/app/globals.css defines the only colours and sizes, and a screen
  // composes shadcn's components without restyling them.
  {
    files: ["src/**/*.{ts,tsx}"],
    plugins: { shadcn, "better-tailwindcss": tailwind },
    settings: { "better-tailwindcss": { entryPoint: "src/app/globals.css" } },
    rules: {
      "shadcn/no-restyle": [
        "error",
        {
          // The screen owns a component's position and width; the component owns its colour,
          // type, spacing, shape, effects and motion.
          allow: ["layout"],
          // DESIGN.md: a raised surface is white. shadcn ships the tooltip in the page's grey.
          contracts: [{ pattern: "^ChartTooltipContent$", allow: ["layout", "bg-card"] }],
        },
      ],
      "shadcn/no-raw-colors": "error",
      "shadcn/no-arbitrary-values": "error",
      // Pass a runtime value as a custom property that a class reads, such as w-(--share).
      "shadcn/no-inline-styles": "error",
      "shadcn/no-unknown-classes": "error",
      // Tailwind never generates a class built from a variable, such as `m-${size}`.
      "shadcn/require-static-classes": "error",
      "better-tailwindcss/no-conflicting-classes": "error",
    },
  },
  // shadcn's CLI writes these with one-off values, inline styles and restyled nested components.
  // Leave them as generated.
  {
    files: ["src/components/ui/**"],
    rules: { "shadcn/no-restyle": "off", "shadcn/no-arbitrary-values": "off", "shadcn/no-inline-styles": "off" },
  },
  {
    files: ["src/**/*.{ts,tsx}"],
    ignores: ["src/lib/outbound/index.ts"],
    plugins: { outbound: outboundOnly },
    rules: {
      "outbound/fetch-own-routes-only": "error",
      "no-restricted-properties": [
        "error",
        ...["globalThis", "window", "self"].map((object) => ({ object, property: "fetch", message: useTheClient })),
      ],
    },
  },
  globalIgnores([
    ".next/**",
    "out/**",
    "build/**",
    "next-env.d.ts",
    "test-results/**",
    "playwright-report/**",
  ]),
]);

export default eslintConfig;
