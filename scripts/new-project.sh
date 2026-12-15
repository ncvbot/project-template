#!/usr/bin/env bash
# new-project.sh - create a GitHub repo from the template, set up hosting
# (Firebase Hosting by default, or Cloudflare Pages, Netlify or Vercel through
# their GitHub integration), and apply repo settings, in one go.
#
# Usage:
#   ./scripts/new-project.sh <repo-name> [<firebase-project-id>] [public|private] [options]
#
# The <firebase-project-id> is required for --host firebase (the default).
# For cloudflare, netlify and vercel it is optional; if given, it is used as the
# host project name (default: the repo name, lowercased).
#
# Options:
#   --host HOST            firebase (default), cloudflare, netlify or vercel
#   --visibility V         public (default) or private; overrides the positional value
#   --sites a,b            extra Hosting site IDs (besides the default <firebase-project-id>)
#   --billing ID           billing account to link (XXXXXX-XXXXXX-XXXXXX)
#   --functions            enable Cloud Functions APIs and roles
#   --firestore            enable Firestore (database in nam5) and rules/index roles
#   --collaborators u1,u2  collaborators to invite with Write access
#   --display-name NAME    Firebase display name (default: repo name)
#   --secrets A,B          function secrets to set (you type each value at a hidden prompt)
#   --dir PATH             parent folder for the local clone (default: current folder)
#   --exe                  build a Windows EXE after each deploy (sets BUILD_EXE=true)
#   -h, --help             show this help
#
# Hosts:
#   firebase    GitHub Actions deploys with a service account key (needs gcloud).
#   cloudflare  Cloudflare Pages Git integration: push to main deploys, PRs get previews. No keys.
#   netlify     Netlify Git integration: push to main deploys, PRs get Deploy Previews. No keys.
#   vercel      Vercel Git integration: push to main deploys, PRs get previews. No keys.
#
# Visibility:
#   public      simple sites.
#   private     fuller apps. On a free org plan, branch protection on private
#               repos is not available (403); the script warns and continues.
#
# Every step checks whether the thing already exists and skips it if it does.
# Nothing existing is deleted or overwritten without asking.

set -euo pipefail

# ---- Defaults (edit here) ---------------------------------------------------
OWNER="ncvbot"
TEMPLATE_REPO="project-template"
DEFAULT_COLLABORATORS="rivacoit,fringe-create,wildblue-ai"
DEPLOY_SA_NAME="github-deploy"
DEFAULT_HOST="firebase"
DEFAULT_VISIBILITY="public"
FIRESTORE_LOCATION="nam5"
FIREBASE="npx --yes firebase-tools@latest"
# -----------------------------------------------------------------------------

WARNINGS=()
warn() { echo "WARNING: $*" >&2; WARNINGS+=("$*"); }
info() { echo "==> $*"; }
die()  { echo "ERROR: $*" >&2; exit 1; }

usage() { awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0" | sed 's/^# \{0,1\}//'; }

need() { command -v "$1" >/dev/null 2>&1 || die "$1 is not installed or not on PATH."; }

# ---- Arguments --------------------------------------------------------------
if [ $# -gt 0 ] && { [ "$1" = "-h" ] || [ "$1" = "--help" ]; }; then usage; exit 0; fi
[ $# -ge 1 ] || { usage; exit 1; }

POSITIONAL=()

SITES=""
BILLING=""
FUNCTIONS=no
FIRESTORE=no
COLLABORATORS="$DEFAULT_COLLABORATORS"
DISPLAY_NAME=""
FUNCTION_SECRETS=""
PARENT_DIR="."
HOST="$DEFAULT_HOST"
VISIBILITY_FLAG=""
BUILD_EXE=no

while [ $# -gt 0 ]; do
  case "$1" in
    --host)             HOST="${2:-}"; shift 2 ;;
    --host=*)           HOST="${1#*=}"; shift ;;
    --visibility)       VISIBILITY_FLAG="${2:-}"; shift 2 ;;
    --visibility=*)     VISIBILITY_FLAG="${1#*=}"; shift ;;
    --sites)            SITES="${2:-}"; shift 2 ;;
    --sites=*)          SITES="${1#*=}"; shift ;;
    --billing)          BILLING="${2:-}"; shift 2 ;;
    --billing=*)        BILLING="${1#*=}"; shift ;;
    --functions)        FUNCTIONS=yes; shift ;;
    --firestore)        FIRESTORE=yes; shift ;;
    --collaborators)    COLLABORATORS="${2:-}"; shift 2 ;;
    --collaborators=*)  COLLABORATORS="${1#*=}"; shift ;;
    --display-name)     DISPLAY_NAME="${2:-}"; shift 2 ;;
    --display-name=*)   DISPLAY_NAME="${1#*=}"; shift ;;
    --secrets)          FUNCTION_SECRETS="${2:-}"; shift 2 ;;
    --secrets=*)        FUNCTION_SECRETS="${1#*=}"; shift ;;
    --dir)              PARENT_DIR="${2:-}"; shift 2 ;;
    --exe)              BUILD_EXE=yes; shift ;;
    --dir=*)            PARENT_DIR="${1#*=}"; shift ;;
    -h|--help)          usage; exit 0 ;;
    -*) die "Unknown option: $1" ;;
    *) POSITIONAL+=("$1"); shift ;;
  esac
done

REPO="${POSITIONAL[0]:-}"
[ -n "$REPO" ] || { usage; exit 1; }
PROJECT_ID=""
VISIBILITY_POS=""
for arg in "${POSITIONAL[@]:1}"; do
  case "$arg" in
    public|private)
      [ -z "$VISIBILITY_POS" ] || die "Visibility given twice."
      VISIBILITY_POS="$arg" ;;
    *)
      [ -z "$PROJECT_ID" ] || die "Unexpected argument: $arg"
      PROJECT_ID="$arg" ;;
  esac
done
if [ -n "$VISIBILITY_FLAG" ] && [ -n "$VISIBILITY_POS" ] && [ "$VISIBILITY_FLAG" != "$VISIBILITY_POS" ]; then
  die "Visibility given as '$VISIBILITY_POS' and '--visibility $VISIBILITY_FLAG' conflict."
fi
VISIBILITY="${VISIBILITY_FLAG:-${VISIBILITY_POS:-$DEFAULT_VISIBILITY}}"

HOST="$(echo "$HOST" | tr '[:upper:]' '[:lower:]')"
case "$HOST" in
  firebase|cloudflare|netlify|vercel) ;;
  *) die "--host must be firebase, cloudflare, netlify or vercel." ;;
esac
if [ "$HOST" != firebase ] && [ -z "$PROJECT_ID" ]; then
  PROJECT_ID="$(echo "$REPO" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9-]/-/g')"
fi
[ -n "$PROJECT_ID" ] || die "Firebase project ID is required for --host firebase."

[ -n "$DISPLAY_NAME" ] || DISPLAY_NAME="$REPO"
case "$VISIBILITY" in public|private) ;; *) die "Visibility must be public or private." ;; esac
if [ "$HOST" = firebase ]; then
  [[ "$PROJECT_ID" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || die "Firebase project ID must be 6-30 chars: lowercase letters, digits, hyphens; start with a letter."
else
  [[ "$PROJECT_ID" =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]] || die "Project name must be lowercase letters, digits and hyphens."
  for f in "$SITES" "$BILLING"; do
    [ -z "$f" ] || die "--sites and --billing only apply to --host firebase."
  done
  if [ "$FUNCTIONS" = yes ] || [ "$FIRESTORE" = yes ] || [ -n "$FUNCTION_SECRETS" ]; then
    die "--functions, --firestore and --secrets only apply to --host firebase."
  fi
fi
[[ "$REPO" =~ ^[A-Za-z0-9._-]+$ ]] || die "Invalid repo name: $REPO"
case "$BILLING" in none|NONE) BILLING="" ;; esac

split_csv() { echo "$1" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' | grep -vi '^none$' || true; }
mapfile -t SITE_LIST < <(split_csv "$SITES")
mapfile -t COLLAB_LIST < <(split_csv "$COLLABORATORS")
mapfile -t SECRET_LIST < <(split_csv "$FUNCTION_SECRETS")

# ---- Preflight --------------------------------------------------------------
for c in gh git node npx curl; do need "$c"; done
if [ "$HOST" = firebase ]; then need gcloud; fi
gh auth status >/dev/null 2>&1 || die "gh is not logged in. Run: gh auth login"
if [ "$HOST" = firebase ]; then
GC_ACCOUNT="$(gcloud auth list --filter=status:ACTIVE --format='value(account)' 2>/dev/null | head -n1)"
[ -n "$GC_ACCOUNT" ] || die "gcloud is not logged in. Run: gcloud auth login"
FB_ACCOUNT="$($FIREBASE login:list 2>/dev/null | sed -n 's/^Logged in as //p' | head -n1)"
[ -n "$FB_ACCOUNT" ] || die "Firebase CLI is not logged in. Run: npx firebase-tools login"
if [ "$GC_ACCOUNT" != "$FB_ACCOUNT" ]; then
  die "gcloud ($GC_ACCOUNT) and Firebase ($FB_ACCOUNT) use different Google accounts. Log both into the same account first."
fi
info "Using Google account $GC_ACCOUNT; GitHub owner $OWNER."
else
  info "Host $HOST: no Google Cloud setup needed."
fi
info "Repo visibility: $VISIBILITY."
gh auth setup-git >/dev/null 2>&1 || true

FULL_REPO="$OWNER/$REPO"
REPO_DIR="$PARENT_DIR/$REPO"

# ---- PART C.1: repo ---------------------------------------------------------
if gh repo view "$FULL_REPO" >/dev/null 2>&1; then
  info "Repo $FULL_REPO already exists; not creating it."
  EXISTING_VIS="$(gh repo view "$FULL_REPO" --json visibility --jq .visibility 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)"
  if [ -n "$EXISTING_VIS" ] && [ "$EXISTING_VIS" != "$VISIBILITY" ]; then
    warn "$FULL_REPO is $EXISTING_VIS, but $VISIBILITY was requested. Not changing visibility; ask before changing it."
  fi
  if [ -d "$REPO_DIR/.git" ]; then
    info "Using existing local clone $REPO_DIR."
  else
    [ ! -e "$REPO_DIR" ] || die "$REPO_DIR exists but is not a git clone. Move it or use --dir."
    gh repo clone "$FULL_REPO" "$REPO_DIR"
  fi
else
  [ ! -e "$REPO_DIR" ] || die "$REPO_DIR already exists locally. Move it or use --dir."
  info "Creating $FULL_REPO from $OWNER/$TEMPLATE_REPO ($VISIBILITY)."
  gh repo create "$FULL_REPO" --template "$OWNER/$TEMPLATE_REPO" "--$VISIBILITY"
  # Template repos can take a few seconds to be ready to clone.
  for _try in 1 2 3 4 5 6; do
    gh repo clone "$FULL_REPO" "$REPO_DIR" >/dev/null 2>&1 && break
    sleep 5
  done
  [ -d "$REPO_DIR/.git" ] || die "Could not clone $FULL_REPO."
fi

cd "$REPO_DIR"

# Replace placeholders only where they are still present.
replace_placeholder() {
  local ph="$1" val="$2"
  local files
  files="$(git grep -l -I -F "$ph" -- . ':!scripts/new-project.sh' || true)"
  [ -n "$files" ] || return 0
  printf '%s\n' "$files" | PH="$ph" VAL="$val" node -e '
    const fs = require("fs");
    const files = fs.readFileSync(0, "utf8").split("\n").filter(Boolean);
    for (const f of files) {
      const s = fs.readFileSync(f, "utf8");
      fs.writeFileSync(f, s.split(process.env.PH).join(process.env.VAL));
    }
  '
  info "Replaced $ph with $val."
}
replace_placeholder "__PROJECT_ID__" "$PROJECT_ID"
replace_placeholder "__OWNER__" "$OWNER"

# ---- Host setup for cloudflare / netlify / vercel (Git integration, no keys) --
HOST_LINKED=no
if [ "$HOST" != firebase ]; then
  # Drop the Firebase deploy files; keep ci.yml and everything else.
  for f in .github/workflows/deploy.yml .firebaserc firebase.json; do
    if [ -e "$f" ]; then
      git rm -q -- "$f" 2>/dev/null || rm -f -- "$f"
      info "Removed $f (not used with $HOST)."
    fi
  done

  BUILD_CMD='bash scripts/host-build.sh'
  case "$HOST" in
    netlify)
      if [ -f netlify.toml ]; then
        info "netlify.toml already exists; leaving it."
      else
        printf '[build]\n  publish = "public"\n  # Runs npm ci && npm run build only if package.json has a build script.\n  command = "%s"\n' "$BUILD_CMD" > netlify.toml
        info "Added netlify.toml (publish = public)."
      fi ;;
    vercel)
      if [ -f vercel.json ]; then
        info "vercel.json already exists; leaving it."
      else
        printf '{\n  "framework": null,\n  "outputDirectory": "public",\n  "buildCommand": "%s"\n}\n' "$BUILD_CMD" > vercel.json
        info "Added vercel.json (outputDirectory = public)."
      fi ;;
    cloudflare)
      info "Cloudflare Pages build settings (set in the dashboard when connecting Git): build output directory = public; build command = empty, or 'npm ci && npm run build' if package.json has a build script." ;;
  esac

  # Build helper for Netlify/Vercel: builds only if package.json has a build script.
  if [ "$HOST" = netlify ] || [ "$HOST" = vercel ]; then
    if [ -f scripts/host-build.sh ]; then
      info "scripts/host-build.sh already exists; leaving it."
    else
      cat > scripts/host-build.sh <<'BUILD'
#!/usr/bin/env bash
# Used by netlify.toml / vercel.json. Runs the build only if package.json has a
# "build" script; otherwise the files in public/ are published as they are.
set -euo pipefail
if [ -f package.json ] && node -e 'const p = require("./package.json"); process.exit(p.scripts && p.scripts.build ? 0 : 1)'; then
  if [ -f package-lock.json ]; then npm ci; else npm install; fi
  npm run build
else
  echo "No build script; publishing public/ as is."
fi
BUILD
      chmod +x scripts/host-build.sh
      info "Added scripts/host-build.sh."
    fi
  fi

  # Add host cache/state folders to .gitignore if missing.
  for ig in .netlify .vercel .wrangler; do
    grep -qxF "$ig" .gitignore 2>/dev/null || echo "$ig" >> .gitignore
  done

  # Point the README at this host.
  if grep -q "Deploy to Firebase" README.md 2>/dev/null; then
    HOST="$HOST" PROJECT_ID="$PROJECT_ID" node -e '
      const fs = require("fs");
      const host = process.env.HOST, id = process.env.PROJECT_ID;
      const names = { cloudflare: "Cloudflare Pages", netlify: "Netlify", vercel: "Vercel" };
      const urls = { cloudflare: "https://" + id + ".pages.dev", netlify: "https://" + id + ".netlify.app", vercel: "https://" + id + ".vercel.app" };
      let s = fs.readFileSync("README.md", "utf8");
      s = s.replace(/## Live site[\s\S]*?(?=## How deploys work)/,
        "## Live site\n\n- " + urls[host] + " (once " + names[host] + " is connected to this repo)\n\n");
      s = s.replace(/## How deploys work[\s\S]*?(?=## Required GitHub settings)/,
        "## How deploys work\n\n- " + names[host] + " is connected to this GitHub repo through its Git integration. No keys or secrets are stored in GitHub.\n- Every push (or merge) to BQmainBQ deploys the live site.\n- Every pull request gets a preview deployment with its own URL.\n" +
        (host === "cloudflare" ? "- Cloudflare Pages build settings: build output directory BQpublicBQ; build command empty unless BQpackage.jsonBQ has a build script (then BQnpm ci && npm run buildBQ).\n" : "") +
        "- Pull requests also run **CI** (BQ.github/workflows/ci.ymlBQ): BQnpm ciBQ, then lint, typecheck, test and build, each only if that script exists.\n\n");
      s = s.replace(/## Required GitHub settings[\s\S]*?(?=## New projects|## Choosing|$)/,
        "## Required GitHub settings\n\nNone for deploys. " + names[host] + " uses its GitHub app.\n\n");
      fs.writeFileSync("README.md", s.split("BQ").join(String.fromCharCode(96)));
    '
    info "Updated README.md for $HOST."
  fi

  # Try to create/link the host project with Kevin's own CLI login.
  case "$HOST" in
    cloudflare)
      WRANGLER="npx --yes wrangler"
      if ! $WRANGLER --version >/dev/null 2>&1; then
        WRANGLER="npx --yes wrangler@4.40.0"
        warn "Latest wrangler does not start here; using wrangler@4.40.0 for the login check."
      fi
      WHO="$($WRANGLER whoami 2>&1 || true)"
      if echo "$WHO" | grep -i "not authenticated" >/dev/null; then
        warn "Cloudflare: wrangler is not logged in (run: npx wrangler login). Skipping project creation; connect the repo in the Cloudflare dashboard instead."
      elif echo "$WHO" | grep -i -e "associated with the email" -e "logged in" -e "Account" >/dev/null; then
        warn "Cloudflare: wrangler is logged in, but 'wrangler pages project create' makes a Direct Upload project, which cannot later be connected to Git. Skipping, so the Pages project is created from the dashboard with the Git integration."
      else
        warn "Cloudflare: could not tell whether wrangler is logged in. Skipping project creation; use the dashboard."
      fi ;;
    netlify)
      ST="$(npx --yes netlify-cli status 2>&1 || true)"
      if echo "$ST" | grep -i "not logged in" >/dev/null; then
        warn "Netlify: netlify-cli is not logged in (run: npx netlify-cli login). Skipping; connect the repo in the Netlify dashboard instead."
      else
        warn "Netlify: connecting a repo to Git with the CLI (netlify init) is interactive. Skipping; connect the repo in the Netlify dashboard: https://app.netlify.com/start"
      fi ;;
    vercel)
      WHO="$(npx --yes vercel whoami 2>&1 || true)"
      if echo "$WHO" | grep -i "logged out" >/dev/null; then
        warn "Vercel: vercel CLI is not logged in (run: npx vercel login). Skipping; import the repo in the Vercel dashboard instead."
      else
        if npx --yes vercel project inspect "$PROJECT_ID" >/dev/null 2>&1; then
          info "Vercel project $PROJECT_ID already exists."
        else
          npx --yes vercel project create "$PROJECT_ID" >/dev/null 2>&1 || warn "Vercel: could not create project $PROJECT_ID."
        fi
        if npx --yes vercel link --yes --project "$PROJECT_ID" >/dev/null 2>&1 &&
           npx --yes vercel git connect "https://github.com/$FULL_REPO" --yes --project "$PROJECT_ID" >/dev/null 2>&1; then
          HOST_LINKED=yes
          info "Vercel project $PROJECT_ID linked to $FULL_REPO."
        else
          warn "Vercel: could not connect $FULL_REPO to Vercel (the Vercel GitHub app may need access to this repo). Import it at https://vercel.com/new"
        fi
        rm -rf .vercel
      fi ;;
  esac
fi

# Extra hosting sites
if [ ${#SITE_LIST[@]} -gt 0 ]; then
  SITES_CSV="$(IFS=,; echo "${SITE_LIST[*]}")" node -e '
    const fs = require("fs");
    const cfg = JSON.parse(fs.readFileSync("firebase.json", "utf8"));
    let h = cfg.hosting || [];
    if (!Array.isArray(h)) h = [h];
    const base = h[0] || { public: "public", ignore: ["firebase.json", "**/.*", "**/node_modules/**"], cleanUrls: true };
    for (const site of process.env.SITES_CSV.split(",").filter(Boolean)) {
      if (h.some(e => e.site === site)) continue;
      const e = Object.assign({}, base); e.site = site; h.push(e);
      console.log("Added hosting site " + site + " to firebase.json.");
    }
    cfg.hosting = h;
    fs.writeFileSync("firebase.json", JSON.stringify(cfg, null, 2) + "\n");
  '
fi

# Functions / Firestore config in firebase.json (only adds missing keys)
if [ "$FUNCTIONS" = yes ]; then
  node -e '
    const fs = require("fs");
    const cfg = JSON.parse(fs.readFileSync("firebase.json", "utf8"));
    if (!cfg.functions) {
      cfg.functions = [{ source: "functions" }];
      fs.writeFileSync("firebase.json", JSON.stringify(cfg, null, 2) + "\n");
      console.log("Added functions entry to firebase.json.");
    }
  '
  if [ ! -f functions/package.json ]; then
    warn "functions/package.json does not exist yet. Add your functions code before the deploy can publish functions."
  fi
fi
if [ "$FIRESTORE" = yes ]; then
  if [ ! -f firestore.rules ]; then
    # Closed by default: never open Firestore to the public.
    printf "rules_version = '2';\nservice cloud.firestore {\n  match /databases/{database}/documents {\n    match /{document=**} {\n      allow read, write: if false;\n    }\n  }\n}\n" > firestore.rules
    info "Created firestore.rules (deny all)."
  fi
  if [ ! -f firestore.indexes.json ]; then
    printf '{\n  "indexes": [],\n  "fieldOverrides": []\n}\n' > firestore.indexes.json
    info "Created firestore.indexes.json."
  fi
  node -e '
    const fs = require("fs");
    const cfg = JSON.parse(fs.readFileSync("firebase.json", "utf8"));
    if (!cfg.firestore) {
      cfg.firestore = { rules: "firestore.rules", indexes: "firestore.indexes.json" };
      fs.writeFileSync("firebase.json", JSON.stringify(cfg, null, 2) + "\n");
      console.log("Added firestore entry to firebase.json.");
    }
  '
fi

if [ "$HOST" = firebase ]; then
# ---- PART C.2: Firebase project --------------------------------------------
FB_LIST="$($FIREBASE projects:list --json 2>/dev/null || true)"
IS_FB=no
if printf '%s' "$FB_LIST" | PROJECT_ID="$PROJECT_ID" node -e '
  let s = ""; process.stdin.on("data", d => s += d).on("end", () => {
    try { const j = JSON.parse(s); const r = j.result || j; if (Array.isArray(r) && r.some(p => p.projectId === process.env.PROJECT_ID)) process.exit(0); } catch (e) {}
    process.exit(1);
  });'; then
  IS_FB=yes
fi

if [ "$IS_FB" = yes ]; then
  info "Firebase project $PROJECT_ID already exists."
elif gcloud projects describe "$PROJECT_ID" >/dev/null 2>&1; then
  info "Project $PROJECT_ID exists in Google Cloud but is not a Firebase project; adding Firebase."
  $FIREBASE projects:addfirebase "$PROJECT_ID"
else
  info "Creating Firebase project $PROJECT_ID ($DISPLAY_NAME)."
  $FIREBASE projects:create "$PROJECT_ID" --display-name "$DISPLAY_NAME"
fi

if [ -n "$BILLING" ]; then
  CURRENT_BILLING="$(gcloud billing projects describe "$PROJECT_ID" --format='value(billingAccountName)' 2>/dev/null || true)"
  if [ "$CURRENT_BILLING" = "billingAccounts/$BILLING" ]; then
    info "Billing account already linked."
  else
    info "Linking billing account."
    gcloud billing projects link "$PROJECT_ID" --billing-account="$BILLING"
  fi
fi

APIS=(firebase.googleapis.com firebasehosting.googleapis.com serviceusage.googleapis.com iam.googleapis.com iamcredentials.googleapis.com cloudresourcemanager.googleapis.com)
if [ "$FUNCTIONS" = yes ]; then
  APIS+=(cloudfunctions.googleapis.com run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com eventarc.googleapis.com pubsub.googleapis.com secretmanager.googleapis.com)
fi
if [ "$FIRESTORE" = yes ]; then
  APIS+=(firestore.googleapis.com firebaserules.googleapis.com)
fi
info "Enabling APIs."
gcloud services enable "${APIS[@]}" --project "$PROJECT_ID"

if [ "$FIRESTORE" = yes ]; then
  if gcloud firestore databases describe --database='(default)' --project "$PROJECT_ID" >/dev/null 2>&1; then
    info "Firestore database already exists."
  else
    gcloud firestore databases create --location="$FIRESTORE_LOCATION" --project "$PROJECT_ID"
  fi
fi

for site in "${SITE_LIST[@]}"; do
  if $FIREBASE hosting:sites:get "$site" --project "$PROJECT_ID" --non-interactive >/dev/null 2>&1; then
    info "Hosting site $site already exists in $PROJECT_ID."
    continue
  fi
  info "Creating Hosting site $site."
  if ! OUT="$($FIREBASE hosting:sites:create "$site" --project "$PROJECT_ID" --non-interactive 2>&1)"; then
    echo "$OUT" >&2
    die "Could not create Hosting site '$site'. It may be taken by another project (maybe in another of your projects or accounts). Stopping; please check."
  fi
done

# ---- PART C.3: deploy service account --------------------------------------
SA_EMAIL="$DEPLOY_SA_NAME@$PROJECT_ID.iam.gserviceaccount.com"
if gcloud iam service-accounts describe "$SA_EMAIL" --project "$PROJECT_ID" >/dev/null 2>&1; then
  info "Service account $SA_EMAIL already exists."
else
  info "Creating service account $SA_EMAIL."
  gcloud iam service-accounts create "$DEPLOY_SA_NAME" --project "$PROJECT_ID" --display-name "GitHub Actions deploy"
fi

ROLES=(roles/firebasehosting.admin roles/serviceusage.serviceUsageConsumer roles/serviceusage.apiKeysViewer roles/run.viewer)
if [ "$FUNCTIONS" = yes ]; then
  ROLES+=(roles/cloudfunctions.admin roles/run.admin roles/iam.serviceAccountUser roles/cloudbuild.builds.editor roles/artifactregistry.admin roles/secretmanager.admin roles/serviceusage.serviceUsageAdmin)
fi
if [ "$FIRESTORE" = yes ]; then
  ROLES+=(roles/firebaserules.admin roles/datastore.indexAdmin)
fi
for role in "${ROLES[@]}"; do
  ok=no
  for _try in 1 2 3 4 5; do
    if gcloud projects add-iam-policy-binding "$PROJECT_ID" --member "serviceAccount:$SA_EMAIL" --role "$role" --condition=None --quiet >/dev/null 2>&1; then
      ok=yes; break
    fi
    sleep 5   # newly created service accounts can take a moment to be usable
  done
  [ "$ok" = yes ] || die "Could not grant $role to $SA_EMAIL."
done
info "Granted ${#ROLES[@]} roles to $SA_EMAIL."

if gh secret list -R "$FULL_REPO" 2>/dev/null | awk '{print $1}' | grep -x FIREBASE_SERVICE_ACCOUNT >/dev/null; then
  info "Secret FIREBASE_SERVICE_ACCOUNT already set; not creating a new key."
else
  KEY_FILE="$(mktemp "${TMPDIR:-/tmp}/sa-key-XXXXXX.json")"
  trap 'rm -f "$KEY_FILE"' EXIT
  rm -f "$KEY_FILE"
  gcloud iam service-accounts keys create "$KEY_FILE" --iam-account "$SA_EMAIL" --project "$PROJECT_ID" >/dev/null
  gh secret set FIREBASE_SERVICE_ACCOUNT -R "$FULL_REPO" < "$KEY_FILE"
  rm -f "$KEY_FILE"
  trap - EXIT
  info "Set secret FIREBASE_SERVICE_ACCOUNT (key file deleted)."
fi

gh variable set FIREBASE_PROJECT_ID -R "$FULL_REPO" --body "$PROJECT_ID"
info "Set variable FIREBASE_PROJECT_ID=$PROJECT_ID."

if [ ${#SECRET_LIST[@]} -gt 0 ]; then
  for s in "${SECRET_LIST[@]}"; do
    if $FIREBASE functions:secrets:describe "$s" --project "$PROJECT_ID" >/dev/null 2>&1; then
      info "Function secret $s already exists; skipping."
      continue
    fi
    if [ -t 0 ]; then
      echo "Enter value for function secret $s (hidden):"
      $FIREBASE functions:secrets:set "$s" --project "$PROJECT_ID"
    else
      warn "Function secret $s not set (no terminal for hidden prompt). Run: npx firebase-tools functions:secrets:set $s --project $PROJECT_ID"
    fi
  done
fi

fi  # HOST = firebase

# Auto-deploy switch: default on. Never overwrite a value Kevin set (for example 'false').
AUTO_NOW="$(gh variable get AUTO_DEPLOY -R "$FULL_REPO" 2>/dev/null || true)"
if [ -n "$AUTO_NOW" ]; then
  info "Variable AUTO_DEPLOY already set to '$AUTO_NOW'; leaving it."
else
  gh variable set AUTO_DEPLOY -R "$FULL_REPO" --body "true"
  info "Set variable AUTO_DEPLOY=true."
fi

# Build EXE switch: default off. --exe turns it on. Never overwrite a value Kevin set unless --exe is given.
EXE_NOW="$(gh variable get BUILD_EXE -R "$FULL_REPO" 2>/dev/null || true)"
if [ "$BUILD_EXE" = yes ]; then
  if [ "$EXE_NOW" = true ]; then
    info "Variable BUILD_EXE already true."
  else
    gh variable set BUILD_EXE -R "$FULL_REPO" --body "true"
    info "Set variable BUILD_EXE=true (--exe)."
  fi
elif [ -n "$EXE_NOW" ]; then
  info "Variable BUILD_EXE already set to '$EXE_NOW'; leaving it."
else
  gh variable set BUILD_EXE -R "$FULL_REPO" --body "false"
  info "Set variable BUILD_EXE=false."
fi

# ---- PART C.4: commit and push ---------------------------------------------
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [ -n "$(git status --porcelain)" ]; then
  git add -A
  if [ "$HOST" = firebase ]; then
    git commit -q -m "chore: configure $REPO for Firebase project $PROJECT_ID"
  else
    git commit -q -m "chore: configure $REPO for $HOST hosting"
  fi
  info "Committed project configuration."
fi
if [ "$BRANCH" = main ]; then
  if [ -n "$(git log --oneline '@{u}..HEAD' 2>/dev/null || echo x)" ]; then
    git push -u origin main
    info "Pushed main."
  else
    info "main is already pushed."
  fi
else
  warn "Local branch is $BRANCH, not main; not pushing."
fi

# ---- PART C.5: repo settings -----------------------------------------------
gh api -X PATCH "repos/$FULL_REPO" -F allow_squash_merge=true -F allow_merge_commit=false -F allow_rebase_merge=false -F delete_branch_on_merge=true >/dev/null
info "Repo settings: squash merge only, delete branch on merge."

PROT_FILE="$(mktemp)"
cat > "$PROT_FILE" <<'JSON'
{
  "required_status_checks": null,
  "enforce_admins": false,
  "required_pull_request_reviews": {
    "dismiss_stale_reviews": true,
    "require_code_owner_reviews": false,
    "required_approving_review_count": 1
  },
  "restrictions": null,
  "required_conversation_resolution": true,
  "allow_force_pushes": false,
  "allow_deletions": false
}
JSON
if OUT="$(gh api -X PUT "repos/$FULL_REPO/branches/main/protection" --input "$PROT_FILE" 2>&1)"; then
  info "Branch protection enabled on main."
elif echo "$OUT" | grep -e 403 -e "Upgrade to GitHub Pro" >/dev/null; then
  warn "Branch protection not available (HTTP 403; private repo on a free plan). Continuing without it."
else
  warn "Could not set branch protection: $(echo "$OUT" | head -n 2 | tr '\n' ' ')"
fi
rm -f "$PROT_FILE"

for u in "${COLLAB_LIST[@]}"; do
  if gh api "repos/$FULL_REPO/collaborators/$u" >/dev/null 2>&1; then
    info "Collaborator $u already has access."
  elif OUT="$(gh api -X PUT "repos/$FULL_REPO/collaborators/$u" -f permission=push 2>&1)"; then
    info "Invited $u with Write access."
  else
    warn "Could not invite $u: $(echo "$OUT" | head -n 1)"
  fi
done

# ---- PART D: verify ---------------------------------------------------------
if [ "$HOST" = firebase ]; then
info "Waiting for the Deploy to Firebase run."
sleep 8
RUN_ID="$(gh run list -R "$FULL_REPO" --workflow deploy.yml --branch main --limit 1 --json databaseId --jq '.[0].databaseId' 2>/dev/null || true)"
RUN_CONCLUSION=""
if [ -n "$RUN_ID" ]; then
  gh run watch "$RUN_ID" -R "$FULL_REPO" --exit-status >/dev/null 2>&1 || true
  RUN_CONCLUSION="$(gh run view "$RUN_ID" -R "$FULL_REPO" --json conclusion --jq .conclusion 2>/dev/null || true)"
  if [ "$RUN_CONCLUSION" != success ]; then
    info "Deploy run did not succeed; re-running it once."
    gh run rerun "$RUN_ID" -R "$FULL_REPO" >/dev/null 2>&1 || gh workflow run deploy.yml -R "$FULL_REPO" --ref main || true
    sleep 8
    RUN_ID="$(gh run list -R "$FULL_REPO" --workflow deploy.yml --branch main --limit 1 --json databaseId --jq '.[0].databaseId' 2>/dev/null || true)"
    gh run watch "$RUN_ID" -R "$FULL_REPO" --exit-status >/dev/null 2>&1 || true
    RUN_CONCLUSION="$(gh run view "$RUN_ID" -R "$FULL_REPO" --json conclusion --jq .conclusion 2>/dev/null || true)"
  fi
  if [ "$RUN_CONCLUSION" = success ]; then
    info "Deploy succeeded."
  else
    warn "Deploy did not succeed. See: gh run view $RUN_ID -R $FULL_REPO --log-failed"
  fi
else
  warn "No Deploy to Firebase run found yet."
fi

LIVE_URLS=("https://$PROJECT_ID.web.app")
for site in "${SITE_LIST[@]}"; do LIVE_URLS+=("https://$site.web.app"); done
else
  case "$HOST" in
    cloudflare) LIVE_URLS=("https://$PROJECT_ID.pages.dev") ;;
    netlify)    LIVE_URLS=("https://$PROJECT_ID.netlify.app") ;;
    vercel)     LIVE_URLS=("https://$PROJECT_ID.vercel.app") ;;
  esac
  if [ "$HOST" = vercel ] && [ "$HOST_LINKED" = yes ]; then
    info "Vercel is linked; the live URL works after the first deploy."
  else
    info "The live URL works once $HOST is connected to the repo (see manual steps)."
  fi
fi
for url in "${LIVE_URLS[@]}"; do
  if [ "$HOST" != firebase ]; then break; fi
  CODE="$(curl -s -o /dev/null -w '%{http_code}' -L "$url" || echo 000)"
  if [ "$CODE" = 200 ]; then info "$url loads (HTTP 200)."; else warn "$url returned HTTP $CODE."; fi
done

# ---- PART E: report ---------------------------------------------------------
echo
echo "===== Summary ====="
echo "Template repo: https://github.com/$OWNER/$TEMPLATE_REPO"
echo "New repo:      https://github.com/$FULL_REPO ($VISIBILITY)"
echo "Host:          $HOST"
for url in "${LIVE_URLS[@]}"; do echo "Live:          $url"; done
if [ ${#WARNINGS[@]} -gt 0 ]; then
  echo "Warnings:"
  for w in "${WARNINGS[@]}"; do echo "  - $w"; done
else
  echo "Warnings:      none"
fi
echo
echo "===== Steps only you can do ====="
echo "- Install the Claude GitHub App on the new repo: https://github.com/apps/claude/installations/select_target"
echo "- Add the repo to your Claude project: Project settings > Resources."
echo "- Collaborators accept their invites (email or github.com/notifications)."
case "$HOST" in
  firebase)
    if [ "$FUNCTIONS" = yes ] && [ -z "$BILLING" ]; then
      echo "- Functions need the Blaze plan: Firebase console > Usage and billing > upgrade to Blaze."
    fi
    echo "- Optional: custom domain in Firebase Hosting."
    echo "- Optional later upgrade: replace the JSON key with Workload Identity Federation (keyless GitHub to Google auth)."
    ;;
  cloudflare)
    echo "- Connect GitHub (one time): Cloudflare dashboard > Compute (Workers) > Workers & Pages > Create > Pages > Import an existing Git repository: https://dash.cloudflare.com/?to=/:account/workers-and-pages/create/pages"
    echo "  Pick $FULL_REPO, production branch main, and set build output directory to public. Leave the build command empty unless package.json has a build script (then: npm ci && npm run build)."
    if [ "$VISIBILITY" = private ]; then
      echo "  Private repo: give the Cloudflare GitHub app access to $FULL_REPO (GitHub > Settings > Applications > Cloudflare Workers and Pages > Configure > Repository access): https://github.com/organizations/$OWNER/settings/installations"
    fi
    echo "- Optional: custom domain in the Pages project > Custom domains."
    ;;
  netlify)
    echo "- Connect GitHub (one time): Netlify > Add new project > Import an existing project > GitHub: https://app.netlify.com/start"
    echo "  Pick $FULL_REPO. netlify.toml sets publish = public and builds only if package.json has a build script."
    if [ "$VISIBILITY" = private ]; then
      echo "  Private repo: give the Netlify GitHub app access to $FULL_REPO (GitHub > Settings > Applications > Netlify > Configure > Repository access): https://github.com/organizations/$OWNER/settings/installations"
    fi
    echo "- Optional: custom domain in Netlify > Domain management."
    ;;
  vercel)
    if [ "$HOST_LINKED" = yes ]; then
      echo "- Vercel is linked to $FULL_REPO. Check it at https://vercel.com/dashboard"
    else
      echo "- Connect GitHub (one time): Vercel > Add New > Project > Import Git Repository: https://vercel.com/new"
      echo "  Pick $FULL_REPO. vercel.json sets outputDirectory = public and builds only if package.json has a build script."
    fi
    if [ "$VISIBILITY" = private ]; then
      echo "  Private repo: give the Vercel GitHub app access to $FULL_REPO (GitHub > Settings > Applications > Vercel > Configure > Repository access): https://github.com/organizations/$OWNER/settings/installations"
    fi
    echo "- Note: Vercel's free Hobby plan is for non-commercial use only."
    echo "- Optional: custom domain in the Vercel project > Settings > Domains."
    ;;
esac
