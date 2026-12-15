# __PROJECT_ID__

Created from [ncvbot/project-template](https://github.com/ncvbot/project-template).

## Live site

- https://__PROJECT_ID__.web.app
- https://__PROJECT_ID__.firebaseapp.com

(Extra Hosting sites, if any, are listed in `firebase.json` and served at https://SITE.web.app.)

## How deploys work

- Every push (or merge) to `main` runs **Deploy to Firebase** (`.github/workflows/deploy.yml`), which deploys Firebase Hosting. You can also run it by hand from the Actions tab (`workflow_dispatch`).
- Only one deploy runs at a time.
- If `package.json` has a `build` script, the workflow runs `npm ci && npm run build` first.
- Any Hosting site listed in `firebase.json` that does not exist yet is created, then `firebase deploy --only hosting` runs (plus `functions` / `firestore` if those are in `firebase.json`).
- Pull requests run **CI** (`.github/workflows/ci.yml`): `npm ci`, then lint, typecheck, test and build, each only if that script exists.

## Required GitHub settings

| Kind | Name | Purpose |
| --- | --- | --- |
| Secret | `FIREBASE_SERVICE_ACCOUNT` | JSON key for the `github-deploy` service account. |
| Variable | `FIREBASE_PROJECT_ID` | Firebase project ID. Must be a **variable**, not a secret. If missing, the workflow falls back to `.firebaserc`. |

## New projects

Run `scripts/new-project.sh` from a clone of the template:

```bash
./scripts/new-project.sh <repo-name> <firebase-project-id> public
./scripts/new-project.sh <repo-name> --host cloudflare
./scripts/new-project.sh <repo-name> my-app-id --host vercel --visibility private
```

Usage:

```
./scripts/new-project.sh <repo-name> [<firebase-project-id>] [public|private] [--host firebase|cloudflare|netlify|vercel] [--visibility public|private] [options]
```

See `scripts/new-project.sh --help` for all options (`--sites`, `--billing`, `--functions`, `--firestore`, `--collaborators`, `--display-name`, `--secrets`).

## Choosing a host (`--host`)

| Host | Pick it for | How deploys work | Keys |
| --- | --- | --- | --- |
| `cloudflare` | Most static sites. | Cloudflare Pages Git integration: push to `main` deploys, each PR gets a preview. | None |
| `firebase` (default) | Apps that need Google sign-in or Firestore. | GitHub Actions (`deploy.yml`) deploys Firebase Hosting on push to `main`. | Service account key in the `FIREBASE_SERVICE_ACCOUNT` secret |
| `vercel` | Next.js. Its free Hobby plan is for non-commercial use only. | Vercel Git integration: push to `main` deploys, each PR gets a preview. | None |
| `netlify` | Simple sites and forms. | Netlify Git integration: push to `main` deploys, each PR gets a Deploy Preview. | None |

For `cloudflare`, `netlify` and `vercel`, the new repo does not keep `deploy.yml`, `.firebaserc` or `firebase.json`. `ci.yml` and the other files stay. Netlify gets a `netlify.toml` and Vercel a `vercel.json`, both publishing `public` and building only if `package.json` has a `build` script (via `scripts/host-build.sh`). Cloudflare Pages has no config file: when connecting the repo, set the build output directory to `public` and leave the build command empty (or `npm ci && npm run build` if there is a build script).

Connecting GitHub to each host is a one-time click in that host's dashboard:

- Cloudflare Pages: https://dash.cloudflare.com/?to=/:account/workers-and-pages/create/pages
- Netlify: https://app.netlify.com/start
- Vercel: https://vercel.com/new

## Public or private (`--visibility`)

- `public` (default): simple sites.
- `private`: fuller apps, such as the current apps.

Both work with every host. The repo is created from this template with the chosen visibility, collaborators are invited with Write access, and `main` gets branch protection. On a free GitHub org plan, branch protection is not available for private repos (HTTP 403); the script warns and continues. For private repos, the Cloudflare, Netlify or Vercel GitHub app must be given access to the repo (GitHub > Settings > Applications > the host's app > Configure > Repository access).

This template repo itself stays public.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).
