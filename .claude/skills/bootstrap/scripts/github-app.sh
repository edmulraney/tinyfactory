#!/usr/bin/env bash
# Sourced by a setup step that makes a GitHub App: creates it from a manifest in the owner's browser, and has it installed on one repo alone.
# Usage: . "$(dirname "$0")/github-app.sh"   (after present.sh)
#        create_app <manifest> <what to click, one line>   sets slug, client_id, client_secret and pem
#        install_here <owner/repo> <manifest>             returns once the app is installed there alone, with the manifest's permissions
#        stored=1                                          once the caller has stored what it keeps of the app

# GitHub creates an app from a description posted by the browser of the person who will own it,
# then sends that browser back with a one-time code. So a page on this machine posts the
# description, and the same local server waits for the code. An app's name is unique across all
# of GitHub and at most 34 characters; GitHub's page lets the human change it if it is taken.
create_app() {
  local tool block code created
  for tool in python3 openssl curl; do
    command -v "$tool" >/dev/null || { echo "$tool not found; it is needed to create the app"; exit 1; }
  done
  block=$(printf '%s\n' "$2" "{start}" | owner_block)
  code=$(MANIFEST="$1" BLOCK="$block" python3 -u -c '
import html, http.server, json, os, secrets, sys, time, urllib.parse, webbrowser
state = secrets.token_hex(16)
result = {}
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def page(self, status, text):
        body = ("<!doctype html><meta charset=utf-8><body>%s</body>" % text).encode()
        self.send_response(status); self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        url = urllib.parse.urlparse(self.path); query = urllib.parse.parse_qs(url.query)
        if url.path == "/":
            manifest = json.loads(os.environ["MANIFEST"])
            manifest["redirect_url"] = "http://127.0.0.1:%d/created" % self.server.server_port
            self.page(200, "<form id=f method=post action=\"https://github.com/settings/apps/new?state=%s\">"
                "<input type=hidden name=manifest value=\"%s\"><button>Continue to GitHub</button></form>"
                "<script>document.getElementById(\"f\").submit()</script>" % (state, html.escape(json.dumps(manifest))))
        elif url.path == "/created" and query.get("state") == [state] and query.get("code"):
            result["code"] = query["code"][0]
            self.page(200, "The app is created. Go back to the terminal.")
        else:
            self.page(404, "Not found.")
server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
start = "http://127.0.0.1:%d/" % server.server_port
print(os.environ["BLOCK"].replace("{start}", start), file=sys.stderr, flush=True)
try: webbrowser.open(start)
except Exception: pass
deadline = time.time() + 600               # nobody clicked in 10 minutes
while "code" not in result and time.time() < deadline:
    server.timeout = max(1, deadline - time.time())
    server.handle_request()
if "code" not in result: sys.exit(1)
print(result["code"])
') || { echo "nobody created the app in time"; exit 1; }

  # From here until the caller stores what it keeps, an app exists whose credentials are held only
  # by this process, and no API deletes an app. Whatever stops the script, say exactly what to
  # delete: a retry would make a second app.
  slug=''
  stored=''
  trap leftover EXIT
  created=$(gh api -X POST "app-manifests/$code/conversions")
  slug=$(jq -r '.slug // empty' <<<"$created")
  client_id=$(jq -r '.client_id // empty' <<<"$created")
  client_secret=$(jq -r '.client_secret // empty' <<<"$created")
  pem=$(jq -r '.pem // empty' <<<"$created")
  [ -n "$slug" ] && [ -n "$client_id" ] && [ -n "$client_secret" ] && [ -n "$pem" ] \
    || { echo "GitHub's answer had no name, client id, client secret or key for the app"; exit 1; }
}

leftover() {
  [ -z "$stored" ] || return 0
  echo "AN APP IS LEFT ON GITHUB and its credentials are stored nowhere${slug:+: '$slug'}."
  echo "Delete it before re-running: https://github.com/settings/apps/${slug:+$slug/advanced}"
}

# An app proves who it is with a ten-minute pass signed by its key; that pass can ask where the
# app is installed and for an installation's token. Signing it here also proves the key works.
b64() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
pass() {
  local now head body
  now=$(date +%s)
  head=$(printf '{"alg":"RS256","typ":"JWT"}' | b64)
  body=$(printf '{"iat":%s,"exp":%s,"iss":"%s"}' "$((now - 60))" "$((now + 540))" "$client_id" | b64)
  printf '%s.%s.%s' "$head" "$body" "$(printf '%s.%s' "$head" "$body" | openssl dgst -sha256 -sign <(printf '%s\n' "$pem") | b64)"
}
as_app() { curl -sS -H "Authorization: Bearer $(pass)" -H 'Accept: application/vnd.github+json' "$@"; }

install_here() {
  local repo="$1" api="https://api.github.com" url installation='' warned='' deadline answer id reach token wanted granted
  url="https://github.com/apps/$slug/installations/new"
  owner_block <<STEPS
Install the app on $repo alone, in the browser.
$url
   choose   Only select repositories
   select   $repo
   click    Install
STEPS
  (open "$url" || xdg-open "$url") >/dev/null 2>&1 || true

  # Limited to this repo: installed on any other, the app's key could act on that one too.
  # "Only select repositories" can still hold several, so
  # the installation's own token is asked which repos it reaches. Getting that token also proves
  # the key works, before anything is stored. The token is given straight back.
  deadline=$(( $(date +%s) + 600 ))
  while [ "$(date +%s)" -lt "$deadline" ]; do
    answer=$(as_app "$api/repos/$repo/installation") || answer='{}'
    id=$(jq -r '.id // empty' <<<"$answer")
    if [ -n "$id" ]; then
      reach=''
      if [ "$(jq -r .repository_selection <<<"$answer")" = selected ]; then
        token=$(as_app -f -X POST "$api/app/installations/$id/access_tokens" | jq -r '.token // empty') || token=''
        [ -n "$token" ] || { echo "the new app could not get a token for $repo"; exit 1; }
        # Names are compared in lower case: GitHub ignores case in a repo's name, and the name
        # here comes from the folder.
        reach=$(curl -fsS -H "Authorization: Bearer $token" -H 'Accept: application/vnd.github+json' "$api/installation/repositories?per_page=2" \
          | jq -r '"\(.total_count) \(.repositories[0].full_name | ascii_downcase)"') || reach=''
        curl -fsS -X DELETE -H "Authorization: Bearer $token" "$api/installation/token" || true
        unset token
      fi
      if [ "$reach" = "1 $(tr '[:upper:]' '[:lower:]' <<<"$repo")" ]; then
        installation=$id
        break
      elif [ -z "$warned" ]; then
        warned=1
        owner_block <<STEPS
Change the app to 'Only select repositories' with only $repo: it is installed on more.
https://github.com/settings/installations/$id
STEPS
      fi
    fi
    perl -e 'select(undef, undef, undef, 5)'
  done
  [ -n "$installation" ] || { echo "the app was not installed on $repo alone within 10 minutes"; exit 1; }
  # Exactly the manifest's permissions (decisions S935e); GitHub gives every app read access to metadata, unasked.
  wanted=$(jq -cS '.default_permissions' <<<"$2")
  granted=$(jq -cS '.permissions | del(.metadata)' <<<"$answer")
  [ "$granted" = "$wanted" ] || { echo "the app was installed with the permissions $granted, where it asks for exactly $wanted"; exit 1; }
}
