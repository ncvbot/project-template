# Contributing

1. **Branch from `main`.** Use a short branch name, e.g. `feat/contact-form` or `fix/nav-overlap`.
2. **Keep PRs small.** One change per PR is easier to review and revert.
3. **Open a pull request** into `main` and fill in the PR template.
4. **Get 1 approval.** Reviews from stale commits are dismissed when new commits are pushed; resolve all conversations before merging.
5. **Squash merge.** Merge commits and rebase merges are turned off, and the branch is deleted after merge.
6. **Use Conventional Commits** for PR titles and commits: `feat:`, `fix:`, `docs:`, `chore:`, `refactor:`, `test:`, `ci:`.
7. **No secrets in the repo.** Never commit keys, tokens, `.env` files or `*-key.json`. Deploy credentials live in GitHub Actions secrets.

`main` is protected: changes land through pull requests only.

## Local preview

```bash
npx --yes firebase-tools@latest serve --only hosting
```
