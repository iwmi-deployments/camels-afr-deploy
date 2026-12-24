# One-time setup

The owner does these steps once. Until they are done, every lane run stops at a configuration check with a line like `config: FAIL SHELL_ROLE_ARN missing (see docs/SETUP.md)`. It never prints a value.

Never paste a secret value into a terminal command, an issue or a chat. Each command below reads values from a file or from AWS and prints none.

Placeholders used below:

| Placeholder | Meaning |
| --- | --- |
| `<ACCOUNT_ID>` | the AWS account that owns bucket `iwmi-camels-afr` |
| `<PRODUCTION_DISTRIBUTION_ID>` | the ID (`E…`) of the existing distribution behind the production CloudFront domain |
| `<STAGING_DISTRIBUTION_ID>` | the ID of the new staging distribution (step 2) |
| `<SECRETS>` | your local secrets folder, e.g. `~/Documents/Work/Keys & Secrets/IWMI CAMELS-Afr` |

```bash
R=iwmi-deployments/camels-afr-deploy
```

## 1. Controller repository settings

- Protect `main` with the same ruleset as the BWI controller: no deletion, no force-push, pull request required, and the `lint-and-test` and `secret-scan` checks required.

  ```bash
  gh api -X POST repos/$R/rulesets --input - <<'EOF'
  {"name":"protect-main","target":"branch","enforcement":"active",
   "conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],"exclude":[]}},
   "rules":[{"type":"deletion"},{"type":"non_fast_forward"},
    {"type":"pull_request","parameters":{"required_approving_review_count":0,"dismiss_stale_reviews_on_push":true,
      "require_code_owner_review":false,"require_last_push_approval":false,"required_review_thread_resolution":true}},
    {"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":true,
      "required_status_checks":[{"context":"lint-and-test"},{"context":"secret-scan"}]}}]}
  EOF
  ```

- Turn on private vulnerability reporting: `gh api -X PUT repos/$R/private-vulnerability-reporting`.
- Customise the OIDC subject so that AWS can tell the lanes apart. The token's `sub` then names the environment and the workflow file:

  ```bash
  gh api -X PUT repos/$R/actions/oidc/customization/sub --input - <<'EOF'
  {"use_default":false,"include_claim_keys":["repo","context","job_workflow_ref"]}
  EOF
  ```

  Example `sub`: `repo:iwmi-deployments@365283787/camels-afr-deploy@1501078144:environment:staging-publish:job_workflow_ref:iwmi-deployments/camels-afr-deploy/.github/workflows/shell-lane.yml@refs/heads/main`.

  The numbers are the owner and repository IDs. GitHub adds them to the `repo` part of every repository created after 15 July 2026, and they can't be removed. GitHub's documentation doesn't say whether `job_workflow_ref` carries them too, so each trust policy lists both exact forms. After the first staging run, read the real `sub` in CloudTrail (`AssumeRoleWithWebIdentity`) and delete the unused form.

## 2. AWS (account `<ACCOUNT_ID>`, bucket region per `aws s3api get-bucket-location --bucket iwmi-camels-afr`)

1. **Confirm the bucket's region.** The brief says `af-south-1`, but the legacy `webapp` deploy script passes `--region us-east-1`. Set `AWS_REGION` (step 5) to what `get-bucket-location` returns.
2. **OIDC provider** (once per account): IAM → Identity providers → Add → OpenID Connect, URL `https://token.actions.githubusercontent.com`, audience `sts.amazonaws.com`.
3. **Four roles, one per lane per stage.** Each role's trust policy is `iam/trust-<lane>-<stage>.json`, and its inline permission policy is `iam/<lane>-<stage>.json`. Replace the placeholders first. Use a maximum session duration of 1 hour.

   | Role (suggested name) | Trust policy | Permissions |
   | --- | --- | --- |
   | `camels-afr-shell-staging` | `iam/trust-shell-staging.json` | `iam/shell-staging.json` |
   | `camels-afr-shell-production` | `iam/trust-shell-production.json` | `iam/shell-production.json` |
   | `camels-afr-release-staging` | `iam/trust-release-staging.json` | `iam/release-staging.json` |
   | `camels-afr-release-production` | `iam/trust-release-production.json` | `iam/release-production.json` |

   What the policies enforce:
   - **Shell roles** may only `PutObject` the shell's own file patterns (for staging, under `staging/`). They are denied `releases/*/data/*`, `pointers/*`, the legacy data prefixes and, for production, `staging/*`. Their only CloudFront rights are `CreateInvalidation` and `GetInvalidation` on their own distribution. They have no delete and no list.
   - **Release roles** may `PutObject` only under `releases/*/data/*` and on `pointers/latest.json`. Under `releases/` every write without `If-None-Match` (S3 conditional write) is denied, so nothing published can be overwritten. They are denied the shell's `releases/*/catalogue/*` pages and all deletes.
   - Before attaching the policies, run IAM Access Analyzer → **Validate policy** on each one. It confirms the `s3:if-none-match` condition key in your partition.
   - Optional, stronger: add the same "deny `PutObject` under `releases/` without `s3:if-none-match`" statement to the **bucket policy**, so that it binds every principal, including administrators' day-to-day keys.
4. **Staging distribution** (recommended decision; see "Staging and cost" below):
   - Create a new CloudFront distribution with origin bucket `iwmi-camels-afr`, origin path `/staging` and Origin Access Control (a new OAC or the existing one).
   - Use the same cache policy as production. It must honour the origin's `Cache-Control` (minimum TTL 0), because HTML is uploaded with `max-age=0`.
   - Attach a response headers policy with the production security headers plus a custom header `X-Robots-Tag: noindex, nofollow`.
   - Choose the **Free** flat-rate plan for it.
   - Bucket policy: allow this distribution's OAC `s3:GetObject` on `arn:aws:s3:::iwmi-camels-afr/staging/*` only (condition `AWS:SourceArn` = the staging distribution ARN).
   - Bucket policy: add a **Deny** of `s3:GetObject` on `arn:aws:s3:::iwmi-camels-afr/staging/*` for the production distribution's `AWS:SourceArn`, so that staging never shows on the production domain.
5. **Production distribution:**
   - Check that its default behaviour's cache policy honours origin `Cache-Control` (minimum TTL 0).
   - Check that the existing security-headers function (or a response headers policy) still sends `X-Content-Type-Options`, HSTS and `X-Frame-Options` or CSP `frame-ancestors`. The post-deploy check requires all three.

Don't create IAM users or access keys for the controller.

## 3. Deploy key for the private source

The source is `s19835/camels-afr` (a personal repository; see "Decisions" in the hand-off report). Generate the key in your secrets folder and add only the public half, read-only:

```bash
ssh-keygen -t ed25519 -N "" -C "camels-afr-deploy controller (read-only)" -f "<SECRETS>/camels-afr-source-deploy-key"
gh repo deploy-key add "<SECRETS>/camels-afr-source-deploy-key.pub" -R s19835/camels-afr -t "camels-afr-deploy controller (read-only)"
# check: it reads...
GIT_SSH_COMMAND="ssh -i <SECRETS>/camels-afr-source-deploy-key -o IdentitiesOnly=yes" git ls-remote git@github.com:s19835/camels-afr.git refs/heads/main
# ...and cannot write: a test push must fail with "marked as read only".
```

Don't use `--allow-write`.

## 4. GitHub environments

There are four environments. The two approval environments hold the deploy key. The two `-publish` environments hold only AWS settings and have no reviewers, because approval has already been given on the build job.

```bash
ME=$(gh api users/s19835 -q .id)
for ENV in staging production; do
  jq -n --argjson id "$ME" '{reviewers:[{type:"User",id:$id}],prevent_self_review:false,
    deployment_branch_policy:{protected_branches:false,custom_branch_policies:true}}' \
    | gh api -X PUT "repos/$R/environments/$ENV" --input - >/dev/null
  gh api -X POST "repos/$R/environments/$ENV/deployment-branch-policies" -f name=main -f type=branch >/dev/null
done
for ENV in staging-publish production-publish; do
  jq -n '{deployment_branch_policy:{protected_branches:false,custom_branch_policies:true}}' \
    | gh api -X PUT "repos/$R/environments/$ENV" --input - >/dev/null
  gh api -X POST "repos/$R/environments/$ENV/deployment-branch-policies" -f name=main -f type=branch >/dev/null
done
```

Add a second required reviewer as soon as a second person can approve.

## 5. Secrets and variables

Secrets are set from files, so their values are never printed:

```bash
for ENV in staging production; do
  gh secret set SOURCE_DEPLOY_KEY --env "$ENV" -R $R < "<SECRETS>/camels-afr-source-deploy-key"
done
```

These are variables, not secrets: none of them grants access on its own.

| Scope | Name | Value |
| --- | --- | --- |
| repository | `RELEASE_PROMOTER` | `s19835` |
| repository | `STAGING_ENABLED` | `true` |
| repository | `RELEASE_LANE_TARGETS` | `staging` for now; `staging production` only after gate G8 (spec section 11). Leave unset to keep the release lane off. |
| `staging-publish` | `S3_BUCKET` | `iwmi-camels-afr` |
| `staging-publish` | `AWS_REGION` | the bucket region (step 2.1) |
| `staging-publish` | `CLOUDFRONT_DISTRIBUTION_ID` | `<STAGING_DISTRIBUTION_ID>` |
| `staging-publish` | `SITE_URL` | `https://<staging-domain>.cloudfront.net` |
| `staging-publish` | `SHELL_ROLE_ARN` | ARN of `camels-afr-shell-staging` |
| `staging-publish` | `RELEASE_ROLE_ARN` | ARN of `camels-afr-release-staging` |
| `production-publish` | the same six | production values: `<PRODUCTION_DISTRIBUTION_ID>`, the production roles, and `SITE_URL` = the production domain |

```bash
gh variable set RELEASE_PROMOTER -R $R -b s19835
gh variable set STAGING_ENABLED -R $R -b true
gh variable set S3_BUCKET --env staging-publish -R $R -b iwmi-camels-afr
# ...and so on for each row; read ARNs from AWS, e.g.
gh variable set SHELL_ROLE_ARN --env staging-publish -R $R \
  -b "$(aws iam get-role --role-name camels-afr-shell-staging --query Role.Arn --output text)"
```

**Production stays off until cutover.** Leave `SITE_URL` unset on `production-publish` until the owner decides to replace the legacy `webapp` now served at the bucket root. Every production run then stops at its configuration check.

## 6. First run

1. Make sure the source shows the preview banner and emits `noindex` when `NEXT_PUBLIC_RELEASE_STAGE=preview` (rule STG-04). Until it does, staging deploys fail their post-deploy check by design.
2. Follow `docs/RELEASE-CHECKLIST.md` with an `-rc` tag to staging.

## Staging and cost

- **Decision:** staging is a second CloudFront distribution over the same bucket, with origin path `/staging`. The staging shell is published to `staging/` and staging data to `staging/releases/…`.
- **Alternatives:**
  - A `/staging` path on the production distribution would break the app's root-relative URLs, would share production's headers (no separate `noindex`), and would expose staging on the production domain.
  - A separate bucket needs a second OAC policy and is billed for storage outside the current plan.
- **Cost:**
  - CloudFront flat-rate plans are chosen per distribution. Put the staging distribution on the **Free** plan ($0). Check AWS's current allowance (about 1 million requests and 100 GB of transfer a month at the time of writing): enough for a reviewer preview. If it is outgrown, the Pro plan is $15 a month.
  - Staging objects sit in the same bucket, so they use the storage included with the production plan (the source docs record 50 GB). The shell is a few MB. Each data release published to staging as well as production doubles that release's storage.
  - Post-deploy verification downloads every data object once through CloudFront, which counts against each plan's transfer allowance.
- **Production plan:** unchanged (CloudFront Pro flat rate).
