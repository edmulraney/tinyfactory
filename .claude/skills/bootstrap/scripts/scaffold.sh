#!/usr/bin/env bash
# Scaffolds the monorepo in the current directory: a Next.js app with shadcn/ui on a closed grey-scale theme,
# the factory's own files and the seed docs. Then checks that it lints, typechecks, passes the app's tests and builds.
# Safe to re-run: each part that exists is skipped, and an app an earlier run left half-made is made again.
# Usage: scaffold.sh [name]   (name defaults to the directory name)
set -euo pipefail

name="${1:-$(basename "$PWD")}"
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/present.sh"
templates="$here/../templates"
manifest="$here/../manifest.txt"
factory_root="$(cd "$here/../../../.." && pwd)"   # the repo this skill lives in is the factory's source

# copy_files <from> <paths>: copies each path, one on each line, from the folder <from> to the same path here.
# One tar for them all: a cp for each file, with its mkdir and dirname, made each scaffold start 2,400 processes.
# -o gives each copy to whoever runs the scaffold, as cp did, where tar run by root would keep the archive's owner.
# -P lets macOS's bsdtar write through a folder that is a symlink, as cp did, where it would refuse.
copy_files() {
  [ -n "$2" ] || return 0
  printf '%s' "$2" | (cd "$1" && tar -cf - -T -) | tar -xoPf -
}

# install_factory_files [overwrite]: copies the files manifest.txt lists from the factory's repo into this project.
# "overwrite" replaces files a generator just wrote; the default keeps whatever already exists.
install_factory_files() {
  local mode="${1:-keep}" path file files from from_root="" from_templates=""
  [ "$factory_root" != "$PWD" ] || return 0
  while IFS= read -r path; do
    case "$path" in '' | '#'*) continue ;; esac
    # A factory file inside apps/ comes from this repo when this repo has an app, and from the templates when it has
    # none.
    from="$factory_root"
    case "$path" in apps/*) [ -e "$factory_root/$path" ] || from="$templates" ;; esac
    if [ ! -e "$from/$path" ]; then
      # A listed folder under .tinyfactory/ may be empty, and git keeps no empty folder (.tinyfactory/free-tier before its first entry).
      # check-inventory.sh still catches a mistyped .tinyfactory/ path, as the file it meant then has no owner. That check reads
      # nothing outside .tinyfactory/, so any other missing path stops the scaffold rather than build a project without the file.
      case "$path" in .tinyfactory/*) continue ;; esac
      echo "scaffold: manifest.txt lists '$path', which is not in $from. Correct or remove the line." >&2
      exit 1
    fi
    # A command substitution, as set -e ignores a failed find inside a process substitution.
    files="$(cd "$from" && find "$path" -type f 2>/dev/null)"
    while IFS= read -r file; do
      # What only tinyfactory's own repository uses: scaffold.yml tests the published package, and release.sh publishes it.
      case "$file" in
        '' | .tinyfactory/workflows/scaffold.yml | .tinyfactory/scripts/release.sh | .tinyfactory/scripts/release-notes.sh \
          | .tinyfactory/tests/release.test.sh | .tinyfactory/tests/release-notes.test.sh) continue ;;
      esac
      if [ "$mode" = overwrite ] || [ ! -e "$file" ]; then
        if [ "$from" = "$factory_root" ]; then from_root+="$file"$'\n'; else from_templates+="$file"$'\n'; fi
      fi
    done <<< "$files"
  done < "$manifest"
  copy_files "$factory_root" "$from_root"
  copy_files "$templates" "$from_templates"
  # .github/workflows holds copies of the sources just installed. They are copied here, not listed in the manifest, so
  # each workflow lives once in the factory's repo and a new project starts with the two folders matching, as
  # check-inventory.sh requires. Afterwards only install-workflows.yml changes them, after a change to a source merges.
  local workflows=()
  mkdir -p .github/workflows
  for file in .tinyfactory/workflows/*; do
    if [ "$mode" = overwrite ] || [ ! -e ".github/workflows/${file##*/}" ]; then
      workflows+=("$file")
    fi
  done
  [ "${#workflows[@]}" -eq 0 ] || cp "${workflows[@]}" .github/workflows/
}

# This file exists while a run makes the app; a run that finds it deletes the half-made app and makes it again.
unfinished=apps/web.unfinished
[ ! -e "$unfinished" ] || rm -rf apps/web

fresh=no
if [ ! -d apps/web ]; then
  fresh=yes
  mkdir -p apps  # create-next-app fails to run if the parent folder is missing
  touch "$unfinished"
  pnpm create next-app@latest apps/web \
    --ts --eslint --app --src-dir --tailwind --import-alias "@/*" \
    --use-pnpm --skip-install --disable-git --yes

  # create-next-app assumes a standalone app, so its workspace settings move to the root.
  # factory, .claude and .github hold nothing to build: each is a package, through the package.json the manifest gives
  # it, so that Vercel builds nothing for a change inside one.
  # vitest and drizzle-kit bring in esbuild, whose build script pnpm 11 and later stop the install on until
  # allowBuilds rules on it. create-next-app writes an allowBuilds map on those versions, so esbuild joins that map.
  {
    printf 'packages:\n  - apps/*\n  - .tinyfactory\n  - .claude\n  - .github\n\n'
    { [ ! -f apps/web/pnpm-workspace.yaml ] || cat apps/web/pnpm-workspace.yaml; } \
      | awk '{ print } /^allowBuilds:$/ { print "  esbuild: true"; found = 1 } END { if (!found) printf "allowBuilds:\n  esbuild: true\n" }'
  } > pnpm-workspace.yaml
  # The starter page is replaced by the factory's seed page, which uses the design tokens.
  rm -f apps/web/pnpm-workspace.yaml apps/web/README.md apps/web/src/app/page.tsx
  # create-next-app titles every page "Create Next App", which a visitor reads in the tab and in a shared link.
  # Every page also renders Vercel's Analytics, which reports each visit to the Web Analytics that vercel.sh turns on,
  # inside the QueryProvider that client components read data through (ARCHITECTURE.md, "Structure"), and the factory
  # console's badge (ARCHITECTURE.md, "Factory console").
  python3 - "$name" apps/web/src/app/layout.tsx <<'PY'
import json, pathlib, re, sys
name, layout = sys.argv[1], pathlib.Path(sys.argv[2])
text = layout.read_text()
for old, new in (
    ('title: "Create Next App"', "title: " + json.dumps(name)),
    ('description: "Generated by create next app"', 'description: "Something new is taking shape here."'),
):
    assert text.count(old) == 1, f"create-next-app's `{old}` was not found in {layout}"
    text = text.replace(old, new)
badge = (
    "          {/* No fallback: the badge shows only once the browser has read what waits. The path it reads is known only at run time. */}\n"
    "          <Suspense>\n            <FactoryBadge />\n          </Suspense>\n"
)
text, found = re.subn(r">\s*\{children\}\s*</body>", ">\n        <QueryProvider>\n          {children}\n" + badge + "        </QueryProvider>\n        <Analytics />\n      </body>", text)
assert found == 1, f"create-next-app's `{{children}}</body>` was not found in {layout}"
layout.write_text(
    'import { Analytics } from "@vercel/analytics/next";\nimport { Suspense } from "react";\n'
    'import { FactoryBadge } from "@/app/_components/factory-badge";\nimport { QueryProvider } from "@/lib/query/query-provider";\n' + text
)
PY

  (
    cd apps/web
    npm pkg delete packageManager
    # Next.js generates global types such as LayoutProps; tsc fails on a clean checkout without next typegen.
    npm pkg set scripts.typecheck="next typegen && tsc --noEmit" \
      scripts.test="vitest run" scripts.test:e2e="playwright test"
    # The build applies the migrations before it builds the app (ARCHITECTURE.md, "Database").
    npm pkg set scripts.build="node src/db/migrate.mts && next build" scripts.db:generate="drizzle-kit generate"
    # A local run makes its developer's database branch, then applies the migrations to it (ARCHITECTURE.md, "Environments").
    npm pkg set scripts.dev="node src/db/dev-branch.mts && node --env-file=.env.development.local src/db/migrate.mts && next dev"
    printf '\n# test output\n/test-results/\n/playwright-report/\n/blob-report/\n' >> .gitignore
  )
fi

if [ ! -f package.json ]; then
  # The version is read before the redirect below creates an empty package.json, which pnpm fails on.
  pnpm_version=$(pnpm -v)
  # packageManager carries the registry's checksum for that version, so Corepack rejects a download that does not match.
  if ! integrity=$(npm view "pnpm@$pnpm_version" dist.integrity) || [[ "$integrity" != sha512-* ]]; then
    echo "scaffold: could not read the sha512 checksum of pnpm@$pnpm_version from the npm registry (npm view pnpm@$pnpm_version dist.integrity). Check the network and run the scaffold again." >&2
    exit 1
  fi
  pnpm_checksum=$(python3 -c 'import base64, sys; print(base64.b64decode(sys.argv[1]).hex())' "${integrity#sha512-}")
  cat > package.json <<JSON
{
  "name": "$name",
  "private": true,
  "packageManager": "pnpm@$pnpm_version+sha512.$pnpm_checksum",
  "scripts": {
    "dev": "pnpm --filter web dev",
    "build": "pnpm -r build",
    "lint": ".tinyfactory/scripts/lint.sh && pnpm -r lint",
    "typecheck": "pnpm -r typecheck",
    "test": ".tinyfactory/scripts/test-factory.sh && pnpm -r test",
    "test:e2e": "pnpm --filter web test:e2e",
    "runner": ".tinyfactory/scripts/runner.sh"
  }
}
JSON
fi

if [ ! -f .gitignore ]; then
  printf 'node_modules\n.DS_Store\n.env*\n.vercel\n*.tsbuildinfo\n' > .gitignore
fi

# Seed files are copied from the templates once; a project edits its copies afterwards. The app's seeds go only into
# an app this run made, since a project may have replaced them.
(cd "$templates" && find . -type f | sed 's|^\./||') | while IFS= read -r seed; do
  case "$seed" in
    apps/*) [ "$fresh" = yes ] || continue ;;
    # sign-in.sh copies these, and only into a product with accounts.
    accounts/*) continue ;;
  esac
  if [ ! -e "$seed" ]; then
    mkdir -p "$(dirname "$seed")"
    sed "s/{{name}}/$name/g" "$templates/$seed" > "$seed"
  fi
done

# The design foundation (DESIGN.md): shadcn/ui's components on its default grey-scale theme of named tokens, with
# Tailwind's palette removed so no other colour exists. The only design choice added to shadcn's defaults is the page background.
design_foundation() {
  local css=apps/web/src/app/globals.css
  if [ ! -f apps/web/components.json ]; then
    (cd apps/web && pnpm dlx shadcn@latest init -d -y --no-monorepo --no-rtl \
      button input label card badge table breadcrumb textarea sheet </dev/null)
  fi
  # Each helper in src/lib is a folder (ARCHITECTURE.md, "Structure"). `@/lib/utils` names the
  # folder's index as it named the file, so nothing that imports it changes.
  if [ -f apps/web/src/lib/utils.ts ]; then
    mkdir -p apps/web/src/lib/utils
    mv apps/web/src/lib/utils.ts apps/web/src/lib/utils/index.ts
  fi
  grep -q -- '--color-\*: initial' "$css" && return 0
  python3 - "$css" apps/web/src/app/layout.tsx <<'PY'
import pathlib, sys
css = pathlib.Path(sys.argv[1]); text = css.read_text()
marker = "@theme inline {\n"
assert text.count(marker) == 1, "shadcn's theme block was not found in globals.css"
text = text.replace(marker, """/* The palette is closed: Tailwind's default colours are removed, so the only colours that exist
   are the named tokens below (see DESIGN.md). A class like bg-blue-500 produces nothing and
   fails lint. Adding a colour means adding a token here, which is a design decision. */
@theme {
  --color-*: initial;
  --color-black: #000;
  --color-white: #fff;
}

""" + marker)
# The one change to shadcn's theme: the page is the palette's lightest grey, so white cards read
# as raised. It is a token, not a one-off colour.
page = ":root {\n  --background: oklch(1 0 0);\n"
assert text.count(page) == 1, "shadcn's light background token was not found in globals.css"
text = text.replace(page, ":root {\n  /* The page is the palette's lightest grey (neutral-50) so that white cards read as raised. */\n  --background: oklch(0.985 0 0);\n")
# shadcn 4.23 points --font-sans at itself; the app's font is the variable the layout defines.
if "--font-geist-sans" in pathlib.Path(sys.argv[2]).read_text():
    text = text.replace("--font-sans: var(--font-sans);", "--font-sans: var(--font-geist-sans);")
    text = text.replace("--font-heading: var(--font-sans);", "--font-heading: var(--font-geist-sans);")
css.write_text(text)
PY
}

# A passing lint does not show the rule works, so a probe file that imports past a module's index.ts must fail it.
prove_domain_import_rule() {
  local probe=apps/web/src/app/import-past-index.tsx output status=0
  printf 'import "@/domain/health/index.test";\n' > "$probe"
  output=$(pnpm lint 2>&1) || status=$?
  rm -f "$probe"
  if [ "$status" -eq 0 ]; then
    echo "scaffold: pnpm lint passed a component that imports @/domain/health/index.test, a file inside a module's folder other than its index.ts. apps/web/eslint.config.mjs must fail that import." >&2
    exit 1
  fi
  if ! grep -qF 'Import a module through its index.ts' <<<"$output"; then
    printf '%s\n' "$output" >&2
    echo "scaffold: pnpm lint failed on a component that imports @/domain/health/index.test, but not with the message of the rule that keeps a module behind its index.ts. Its output is above." >&2
    exit 1
  fi
}

if [ "$fresh" = yes ]; then
  install_factory_files overwrite   # the factory's ESLint config replaces the generated one
  design_foundation
  # vitest needs Node 22+ types; create-next-app pins @types/node to 20.
  # The Tailwind and shadcn lint plugins and the accessibility scanner are what enforce DESIGN.md.
  # @shadcn/lint at the version the copied eslint.config.mjs was tested with.
  # happy-dom is the browser a test of a client component renders in, and the Testing Library packages render and use
  # the component there.
  pnpm --filter web add -D vitest happy-dom @testing-library/react @testing-library/dom @testing-library/user-event \
    @playwright/test "@types/node@^24" \
    eslint-plugin-better-tailwindcss "@shadcn/lint@0.2.5" @axe-core/playwright drizzle-kit
  # shadcn installs lucide-react for its components; the factory console's own files import it too. The console's
  # operator calls the Claude API with Anthropic's SDK, checks each tool input with zod, and renders its Markdown.
  pnpm --filter web add drizzle-orm @neondatabase/serverless @vercel/analytics server-only @tanstack/react-query lucide-react \
    @anthropic-ai/sdk zod react-markdown remark-gfm
  rm "$unfinished"
else
  install_factory_files
  # An app scaffolded before src/lib/query was copied lacks the package that folder imports.
  grep -q '"@tanstack/react-query"' apps/web/package.json || pnpm --filter web add @tanstack/react-query
fi

pnpm install
# The checks below list the project's files with `git ls-files`. A project that
# already has a commit is left as it is; github.sh makes a new one's first commit later.
git rev-parse --git-dir >/dev/null 2>&1 || git init -q -b main
git rev-parse --quiet --verify HEAD >/dev/null 2>&1 || git add -A
pnpm lint
prove_domain_import_rule
pnpm typecheck
# The app's tests alone: `pnpm test` also runs the factory's script tests, which take minutes and test the factory,
# not this project.
pnpm -r test
pnpm build
mark done "scaffold ok: $name"
