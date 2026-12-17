# Security policy

Please report security problems privately. Don't open a public issue.

- **On GitHub:** open this repository's **Security** tab and choose **Report a vulnerability**.
- **By email:** [iwmi@cgiar.org](mailto:iwmi@cgiar.org), with "Security" in the subject line.

Include the steps to reproduce and the impact. We aim to acknowledge reports within 5 working days.

## What this repository holds

- Release workflows, scripts, allow-lists and IAM policy templates. It holds no application code, data, credentials or account identifiers. IAM templates use placeholders.
- Credentials live only in GitHub environments (a read-only deploy key) and in AWS (OIDC roles, no access keys). Workflow logs print fixed status lines, never values.
- Changes reach `main` only through reviewed pull requests. Deploys need a manual dispatch by the release promoter plus environment approval.
