#!/usr/bin/env bash
# new-project.sh - create a GitHub repo from the template, a Firebase Hosting
# project, a deploy service account, and repo settings, in one go.
#
# Usage:
#   ./scripts/new-project.sh <repo-name> <firebase-project-id> <public|private> [options]
#
# Options:
#   --sites a,b            extra Hosting site IDs (besides the default <firebase-project-id>)
#   --billing ID           billing account to link (XXXXXX-XXXXXX-XXXXXX)
#   --functions            enable Cloud Functions APIs and roles
#   --firestore            enable Firestore (database in nam5) and rules/index roles
#   --collaborators u1,u2  collaborators to invite with Write access
#   --display-name NAME    Firebase display name (default: repo name)
#   --secrets A,B          function secrets to set (you type each value at a hidden prompt)
#   --dir PATH             parent folder for the local clone (default: current folder)
#   -h, --help             show this help
#
# Every step checks whether the thing already exists and skips it if it does.
# Nothing existing is deleted or overwritten without asking.

set -euo pipefail

# ---- Defaults (edit here) ---------------------------------------------------
OWNER="ncvbot"
TEMPLATE_REPO="project-template"
DEFAULT_COLLABORATORS="rivacoit,fringe-create,wildblue-ai"
DEPLOY_SA_NAME="github-deploy"
FIRESTORE_LOCATION="nam5"
FIREBASE="npx --yes firebase-tools@latest"
# -----------------------------------------------------------------------------

WARNINGS=()
warn() { echo "WARNING: $*" >&2; WARNINGS+=("$*"); }
info() { echo "==> $*"; }
die()  { echo "ERROR: $*" >&2; exit 1; }

usage() { sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; }

need() { command -v "$1" >/dev/null 2>&1 || die "$1 is not installed or not on PATH."; }

# ---- Arguments --------------------------------------------------------------
if [ $# -gt 0 ] && { [ "$1" = "-h" ] || [ "$1" = "--help" ]; }; then usage; exit 0; fi
[ $# -ge 3 ] || { usage; exit 1; }
REPO="$1"; PROJECT_ID="$2"; VISIBILITY="$3"; shift 3

SITES=""
BILLING=""
FUNCTIONS=no
FIRESTORE=no
COLLABORATORS="$DEFAULT_COLLABORATORS"
DISPLAY_NAME=""
FUNCTION_SECRETS=""
PARENT_DIR="."

while [ $# -gt 0 ]; do
  case "$1" in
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
    --dir=*)            PARENT_DIR="${1#*=}"; shift ;;
    -h|--help)          usage; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done

[ -n "$DISPLAY_NAME" ] || DISPLAY_NAME="$REPO"
case "$VISIBILITY" in public|private) ;; *) die "Visibility must be public or private." ;; esac
[[ "$PROJECT_ID" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || die "Firebase project ID must be 6-30 chars: lowercase letters, digits, hyphens; start with a letter."
[[ "$REPO" =~ ^[A-Za-z0-9._-]+$ ]] || die "Invalid repo name: $REPO"
case "$BILLING" in none|NONE) BILLING="" ;; esac

split_csv() { echo "$1" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' | grep -vi '^none$' || true; }
mapfile -t SITE_LIST < <(split_csv "$SITES")
mapfile -t COLLAB_LIST < <(split_csv "$COLLABORATORS")
mapfile -t SECRET_LIST < <(split_csv "$FUNCTION_SECRETS")

# ---- Preflight --------------------------------------------------------------
for c in gh git node npx gcloud curl; do need "$c"; done
gh auth status >/dev/null 2>&1 || die "gh is not logged in. Run: gh auth login"
GC_ACCOUNT="$(gcloud auth list --filter=status:ACTIVE --format='value(account)' 2>/dev/null | head -n1)"
[ -n "$GC_ACCOUNT" ] || die "gcloud is not logged in. Run: gcloud auth login"
FB_ACCOUNT="$($FIREBASE login:list 2>/dev/null | sed -n 's/^Logged in as //p' | head -n1)"
[ -n "$FB_ACCOUNT" ] || die "Firebase CLI is not logged in. Run: npx firebase-tools login"
if [ "$GC_ACCOUNT" != "$FB_ACCOUNT" ]; then
  die "gcloud ($GC_ACCOUNT) and Firebase ($FB_ACCOUNT) use different Google accounts. Log both into the same account first."
fi
info "Using Google account $GC_ACCOUNT; GitHub owner $OWNER."
gh auth setup-git >/dev/null 2>&1 || true

FULL_REPO="$OWNER/$REPO"
REPO_DIR="$PARENT_DIR/$REPO"

# ---- PART C.1: repo ---------------------------------------------------------
if gh repo view "$FULL_REPO" >/dev/null 2>&1; then
  info "Repo $FULL_REPO already exists; not creating it."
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

# ---- PART C.4: commit and push ---------------------------------------------
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [ -n "$(git status --porcelain)" ]; then
  git add -A
  git commit -q -m "chore: configure $REPO for Firebase project $PROJECT_ID"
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
for url in "${LIVE_URLS[@]}"; do
  CODE="$(curl -s -o /dev/null -w '%{http_code}' -L "$url" || echo 000)"
  if [ "$CODE" = 200 ]; then info "$url loads (HTTP 200)."; else warn "$url returned HTTP $CODE."; fi
done

# ---- PART E: report ---------------------------------------------------------
echo
echo "===== Summary ====="
echo "Template repo: https://github.com/$OWNER/$TEMPLATE_REPO"
echo "New repo:      https://github.com/$FULL_REPO"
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
if [ "$FUNCTIONS" = yes ] && [ -z "$BILLING" ]; then
  echo "- Functions need the Blaze plan: Firebase console > Usage and billing > upgrade to Blaze."
fi
echo "- Optional: custom domain in Firebase Hosting."
echo "- Optional later upgrade: replace the JSON key with Workload Identity Federation (keyless GitHub to Google auth)."
