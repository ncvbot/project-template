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
- **Auto-deploy switch:** the deploy job runs only when the Actions variable `AUTO_DEPLOY` is not `false`. If the variable is missing, deploys stay on. Set it to `false` to pause deploys (pushes and manual runs); set it back to `true` to resume. `new-project.sh` sets `AUTO_DEPLOY=true` on new repos and leaves an existing value alone.
- Pull requests run **CI** (`.github/workflows/ci.yml`): `npm ci`, then lint, typecheck, test and build, each only if that script exists.

## Required GitHub settings

| Kind | Name | Purpose |
| --- | --- | --- |
| Secret | `FIREBASE_SERVICE_ACCOUNT` | JSON key for the `github-deploy` service account. |
| Variable | `FIREBASE_PROJECT_ID` | Firebase project ID. Must be a **variable**, not a secret. If missing, the workflow falls back to `.firebaserc`. |
| Variable | `AUTO_DEPLOY` | Auto-deploy switch. Deploys run unless this is `false`. Missing means on. |
| Variable | `BUILD_EXE` | Build EXE switch. The Build EXE workflow builds only when this is `true`. Missing means off. |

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

See `scripts/new-project.sh --help` for all options (`--sites`, `--billing`, `--functions`, `--firestore`, `--collaborators`, `--display-name`, `--secrets`, `--exe`).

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

## Auto-deploy switch on other hosts

`AUTO_DEPLOY` only gates the Firebase deploy workflow in GitHub Actions. For `cloudflare`, `netlify` and `vercel`, the host builds from its own Git integration, so a GitHub variable cannot stop those builds, and those repos do not keep `deploy.yml`.

Later, the ncDeploy dashboard's backend (a Cloudflare Worker) can pause host-side builds through each host's API instead, for example:

- Netlify: stop builds for the site, or set the build to ignore.
- Vercel: pause deployments / turn off the Git integration for the project (Ignored Build Step).
- Cloudflare Pages: pause automatic deployments on the Pages project.

That needs each host's API token stored as a Worker secret, and is left for later.

## Build EXE (Windows app)

Optional. When it is on, **Build EXE** (`.github/workflows/build-exe.yml`) wraps the site in a small Windows app with [Electron](https://www.electronjs.org/) and [electron-builder](https://www.electron.build/) (both MIT) and publishes:

- a portable `.exe` (runs without installing) and an NSIS installer (`-setup.exe`),
- as assets of a GitHub Release tagged `exe-v<run number>`, and as a workflow artifact on the run.

**Switch:** it builds only when the Actions variable `BUILD_EXE` is `true`. If the variable is missing, it stays off. `new-project.sh` sets `BUILD_EXE=false` on new repos unless it is already set, and `--exe` sets it to `true`. The ncDeploy dashboard has a Build EXE switch per repo.

**When it runs:**

- **Firebase:** after the **Deploy to Firebase** workflow finishes successfully (on top of auto-deploy).
- **Cloudflare, Netlify and Vercel:** these repos have no Deploy workflow, so it runs after the **CI** workflow finishes successfully on a push to `main` instead. For that, `ci.yml` also runs on pushes to `main`.
- **By hand:** Actions tab > Build EXE > Run workflow (still needs `BUILD_EXE=true`).

If the deploy fails, or auto-deploy is paused so the deploy is skipped, no EXE is built. CI runs on pull requests are ignored unless they are a push to `main`, and in Firebase repos CI runs never start a build.

**What goes in the app:** if `package.json` has a `build` script, it runs first. The app contains the Hosting folder from `firebase.json` (`public` by default), or the build output folder (`dist`, `build` or `out`) when there is a build script, otherwise `public/`. The app name is the repo name. The version is `package.json`'s `version`, or the run number (`0.0.<run>`) if there is none.

**Wrapper files:** `desktop/main.js` (loads the local files, `contextIsolation` on, `nodeIntegration` off), `desktop/package.json` and `desktop/prepare.js`. Links to other websites open in the normal browser.

Older repos made from this template do not have `build-exe.yml` yet. The ncDeploy dashboard can open a pull request that adds these files.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).
