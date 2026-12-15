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
```

See `scripts/new-project.sh --help` for options (`--sites`, `--billing`, `--functions`, `--firestore`, `--collaborators`, `--display-name`, `--secrets`).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).
