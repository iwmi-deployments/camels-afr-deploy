# Release checklist

`<src>` is your local clone of the private source, and `$R` is `iwmi-deployments/camels-afr-deploy`.

## Shell lane (web app)

1. [ ] In `<src>`, on an up-to-date `main` with a clean tree, run `scripts/preflight.sh <src> vX.Y.Z-rc.N` (or `vX.Y.Z` for production) and get **GO**. It runs the IWMI/CGIAR compliance checker: the preview stage for staging, the public stage for production.
2. [ ] Tag and push it: `git -C <src> tag -a vX.Y.Z-rc.N -m vX.Y.Z-rc.N && git -C <src> push origin vX.Y.Z-rc.N`.
3. [ ] Print the entry with `scripts/allowlist-entry.sh <src> vX.Y.Z-rc.N`. Add it under `releases` in `releases/staging.json` (or `production.json`) through a PR, get it reviewed and merge it.
4. [ ] Dispatch the run: `gh workflow run shell-lane.yml -R $R -f release_tag=vX.Y.Z-rc.N -f target=staging`.
5. [ ] Check the run summary (tag, commit, tree), then approve the `staging` environment.
6. [ ] The run finishes with `site: ok`. That check covers the new `index.html`, one hashed asset, the security headers and, for staging, `noindex`.
7. [ ] Look at the site yourself: preview banner (staging), pages, the catalogue routes and the browser console.
8. [ ] Production: tag the **same commit** as plain `vX.Y.Z`, then repeat steps 3 to 7 with `production.json` and `target=production`. Production needs the public-stage compliance pass, including IWMI Legal sign-off and the source deposit (DEP-01).

## Release lane (data)

Off until `RELEASE_LANE_TARGETS` lists the target. Production is listed only after gate G8.

1. [ ] The candidate snapshot is committed in the source at the tag. Its `snapshot.json` has `release.version` set to the new version and is not `synthetic` (production refuses synthetic snapshots).
2. [ ] Preflight passes, and the tag is annotated and pushed.
3. [ ] Print the entry with `scripts/allowlist-entry.sh <src> <tag> <version> <snapshot_dir>` and add it to `releases/data-<target>.json` through a reviewed PR.
4. [ ] Dispatch the run: `gh workflow run release-lane.yml -R $R -f release_tag=<tag> -f target=<target>`. Approve the environment.
5. [ ] The run shows `data: uploaded n, existing m`, `cdn: ok (n)` and `pointer: ok`. Keep the receipt in the run summary.
6. [ ] If `cdn: FAIL`, the pointer did not move. Find out which objects differ (`mismatch:` lines). Never overwrite them. A correction is a new version.

## Rollback

- **Shell:** dispatch `shell-lane.yml` with the last good allow-listed tag for that target.
- **Data pointer:** dispatch `release-lane.yml` with the last good allow-listed data tag. Its objects already exist (counted as `existing`) and are verified again, and the pointer moves back.
- **Emergency** (quarantine or withdrawal): this is outside these lanes. It is the separate emergency role in the source's `platform/governance/emergency-role.md`.

## After any release

- [ ] Nothing in the logs beyond the fixed status lines.
- [ ] If anything failed, record what happened and the fix in the source repository's deployment notes.
