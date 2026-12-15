# Contributing

1. **Branch from `main`.** Use a short branch name, e.g. `feat/contact-form` or `fix/nav-overlap`.
2. **Keep PRs small.** One change per PR is easier to review and revert.
3. **Open a pull request** into `main` and fill in the PR template.
4. **Get 1 approval.** Reviews from stale commits are dismissed when new commits are pushed; resolve all conversations before merging.
5. **Squash merge.** Merge commits and rebase merges are turned off, and the branch is deleted after merge.
6. **Use Conventional Commits** for PR titles and commits: `feat:`, `fix:`, `docs:`, `chore:`, `refactor:`, `test:`, `ci:`.
7. **No secrets in the repo.** Never commit keys, tokens, `.env` files or `*-key.json`. Firebase deploy credentials live in GitHub Actions secrets; Cloudflare, Netlify and Vercel need no keys.

`main` is protected: changes land through pull requests only.

## Hosting and previews

Each project uses one host, chosen with `--host` when it was created (see [README.md](README.md#choosing-a-host---host)):

- **Firebase** (default): merging to `main` runs the Deploy to Firebase workflow. PRs run CI only.
- **Cloudflare Pages, Netlify, Vercel**: the host builds every push to `main` and posts a preview link on each pull request. Check the preview before approving.

Choose the host by project:

- **Cloudflare Pages** for most static sites.
- **Firebase** when the app needs Google sign-in or Firestore.
- **Vercel** for Next.js (its free plan is non-commercial).
- **Netlify** for simple sites and forms.

Public repos suit simple sites; private repos suit fuller apps.

## Local preview

```bash
npx --yes serve public
```

For Firebase projects you can also use:

```bash
npx --yes firebase-tools@latest serve --only hosting
```
