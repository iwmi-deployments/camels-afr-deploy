# CAMELS-Afr Deployment Controller

Publishes approved releases of the CAMELS-Afr platform to AWS (S3 bucket behind CloudFront). This repository holds no application code, no data and no secrets. The application source is private.

## How a release works

1. The maintainer runs `scripts/preflight.sh <source-clone> <tag>` and gets **GO**, then pushes an annotated tag in the source repository.
2. A pull request adds the tag to an allow-list in `releases/`, pinned by three hashes (tag object, commit, tree). `scripts/allowlist-entry.sh` prints the entry. The PR is reviewed and merged.
3. The release promoter dispatches a lane workflow with the tag and the target. Nothing deploys on push.
4. A named reviewer approves the target's protected GitHub environment.
5. The controller fetches the tag with a read-only deploy key, checks it against the allow-list and the source `main`, builds or validates it, and publishes with short-lived AWS credentials from GitHub OIDC. There are no long-lived AWS keys.

## Stages

| Stage | Where | Tags | Notes |
| --- | --- | --- | --- |
| local | the maintainer's machine | none | `npm run dev` in the source |
| staging | its own CloudFront distribution, serving the bucket's `staging/` prefix | `vX.Y.Z-rc.N` | public preview: banner and `noindex` (checked after every deploy) |
| production | the production CloudFront distribution, serving the bucket root | `vX.Y.Z` | promote the same commit that passed staging |

## Two lanes

| | Shell lane (`shell-lane.yml`) | Release lane (`release-lane.yml`) |
| --- | --- | --- |
| Publishes | the web app (Next.js static export) | one immutable data release |
| Writes to | allow-listed app files at the stage root (`config/shell-paths.txt`) | `releases/{version}/data/` (create-only), then `pointers/latest.json` |
| Never writes | `releases/*/data/`, `pointers/`, legacy data prefixes | app files |
| Allow-list | `releases/staging.json`, `releases/production.json` | `releases/data-staging.json`, `releases/data-production.json` |
| After upload | CloudFront invalidation of `/`, `/index.html`, `/sw.js` only; then page, asset and header checks | every object checked through CloudFront before the pointer moves |
| Switch | repository variable `STAGING_ENABLED` for staging | also `RELEASE_LANE_TARGETS` (production only after gate G8) |

Each lane has its own IAM role per stage (`iam/`), and each role can only write its own prefixes.

## Approvals

Every run is a manual dispatch by the release promoter from the current `main`. Re-runs are refused. The build job waits for approval in the target's environment (`staging` or `production`). The publish job runs in `<target>-publish`, which holds no secrets. AWS trusts only that environment, the lane's workflow file and `refs/heads/main`.

## Rollback

- **Shell:** dispatch the shell lane with the last good allow-listed tag.
- **Data:** dispatch the release lane with the last good allow-listed data tag. Its objects already exist, so nothing is overwritten. They are verified again, and `pointers/latest.json` moves back to that version.
- Published release objects are never edited or deleted by these workflows. A correction is a new release.

## Repository

- `scripts/`: the lane steps, each a small script with fixed one-line results and quiet logs.
- `tests/run.sh`: offline tests for every script and the workflow shape (CI runs it with actionlint, shellcheck and gitleaks).
- `docs/SETUP.md`: the one-time setup (AWS, GitHub environments, deploy key, variables).
- `docs/RELEASE-CHECKLIST.md`: the release checklist.

## Licence

The code (workflows and scripts) is released under the [MIT License](LICENSE). The documentation in this repository is released under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). This repository holds no data.
