# Pushing this history to GitHub

`kairo-history.bundle` carries this repository's full commit history, made
because the build workspace it was written in has no GitHub credentials.

Its tip is the commit *before* `dist/` was added, so a clone from the bundle has
the complete source and no `dist/` directory — which is what should be published.
That has been checked: the clone is byte-identical to this project's sources.

From a machine where you are signed in to GitHub:

```sh
git clone kairo-history.bundle kairo
cd kairo
git remote add origin https://github.com/code-smith404/kairo.git
git push origin main
```

That uploads all commits. Once it is pushed, delete this directory:

```sh
git rm -r dist
git commit -m "Remove one-time history bundle"
git push origin main
```

## Notes

- The bundle contains every branch in this workspace (`main` plus the original
  upstream branches), so `git bundle list-heads kairo-history.bundle` shows what
  is inside.
- If your GitHub account has a different email than the commits use, the commits
  still push fine; they will just show the original author.
- Nothing here contains credentials.
