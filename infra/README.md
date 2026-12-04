# GitHub OIDC setup for SAM CI/CD

This folder contains `github-oidc-role.yaml`, a **one-time** CloudFormation template that lets
GitHub Actions deploy the Student Management SAM stacks to AWS **without storing access keys**.

GitHub issues a short-lived OIDC token for each workflow run. AWS trusts that token (via an
IAM OIDC identity provider) and lets the run assume a deploy role, which is scoped to this
repository's branches and to this app's resources only.

```
GitHub Actions run ──(OIDC token)──▶ AWS STS ──▶ github-actions-student-management-deploy role
                                                   └─▶ sam deploy (CloudFormation, Lambda, API GW, DynamoDB, S3)
```

## What the template creates

| Resource | Name | Notes |
|---|---|---|
| IAM OIDC provider | `token.actions.githubusercontent.com` | Skipped when `CreateOIDCProvider=false` |
| IAM role | `github-actions-student-management-deploy` | Assumed by the workflow |

**Who can assume the role** (trust policy): only workflow runs from
`hlaingminpaing/Student-Management-API` on branch `main`, branch `dev-sam`, or a GitHub Environment job.
Pull requests and forks cannot assume it.

**What the role can do** (permissions), limited to this app:

| Service | Scope |
|---|---|
| CloudFormation | stacks `student-management-*` and `aws-sam-cli-managed-default` |
| S3 | buckets `student-management-*` (frontend) and `aws-sam-cli-managed-default-*` (SAM artifacts) |
| Lambda | functions `*_student-*` |
| API Gateway | REST APIs in the region |
| DynamoDB | tables `Students-*` |
| IAM | create/manage/pass roles named `student-management-*` (the Lambda execution roles) |

## Parameters

| Parameter | Default | Description |
|---|---|---|
| `GitHubOrg` | `hlaingminpaing` | GitHub user or organization that owns the repo |
| `RepoName` | `Student-Management-API` | Repository name |
| `CreateOIDCProvider` | `true` | Set `false` if the account already has the GitHub OIDC provider |

## Prerequisites

- AWS CLI v2 configured with credentials that can create IAM roles and OIDC providers
  (an admin user or role, used **only** for this one-time setup)
- Admin access to the GitHub repository (to add secrets and environments)

## Step 1: Check whether the OIDC provider already exists

An AWS account can have only **one** provider for `token.actions.githubusercontent.com`.

```bash
aws iam list-open-id-connect-providers
```

- If the output contains `token.actions.githubusercontent.com`, use `CreateOIDCProvider=false` in step 2.
- If not, keep the default (`true`).

## Step 2: Deploy the stack

Run from the repository root.

**Bash (macOS/Linux/Git Bash)**
```bash
aws cloudformation deploy \
  --template-file infra/github-oidc-role.yaml \
  --stack-name github-oidc-student-management \
  --capabilities CAPABILITY_NAMED_IAM \
  --region ap-southeast-1
  # add if the provider already exists:
  # --parameter-overrides CreateOIDCProvider=false
```

**PowerShell (Windows)**
```powershell
aws cloudformation deploy `
  --template-file infra/github-oidc-role.yaml `
  --stack-name github-oidc-student-management `
  --capabilities CAPABILITY_NAMED_IAM `
  --region ap-southeast-1
  # add if the provider already exists:
  # --parameter-overrides CreateOIDCProvider=false
```

If you forked or renamed the repo, also pass
`--parameter-overrides GitHubOrg=<owner> RepoName=<repo>`.

**Alternative: AWS Console**: CloudFormation > Create stack > *Upload a template file* >
choose `infra/github-oidc-role.yaml` > fill in parameters > tick
*I acknowledge that AWS CloudFormation might create IAM resources with custom names* > Submit.

## Step 3: Get the role ARN

```bash
aws cloudformation describe-stacks \
  --stack-name github-oidc-student-management \
  --region ap-southeast-1 \
  --query "Stacks[0].Outputs[?OutputKey=='RoleArn'].OutputValue" \
  --output text
```

Output looks like `arn:aws:iam::123456789012:role/github-actions-student-management-deploy`.

## Step 4: Add the GitHub secret

GitHub repo > **Settings > Secrets and variables > Actions > New repository secret**

| Name | Value |
|---|---|
| `AWS_ROLE_ARN` | the ARN from step 3 |

Or with the GitHub CLI:
```bash
gh secret set AWS_ROLE_ARN --body "arn:aws:iam::123456789012:role/github-actions-student-management-deploy"
```

## Step 5: Create GitHub Environments

GitHub repo > **Settings > Environments > New environment**, create:

- **`dev`**: no protection needed.
- **`prod`**: optionally add *Required reviewers* so every deploy from `main` waits for approval.
  You can also set *Deployment branches* to `main` only.

The workflow's deploy job runs inside the matching environment.

## Step 6: Verify

Push to `dev-sam` (or use **Actions > SAM CI/CD > Run workflow** and pick `dev`).
In the run, the step **Configure AWS credentials (OIDC)** should succeed, and the job summary
should show the API endpoint and frontend URL.

## Troubleshooting

| Error | Cause / fix |
|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | Repo/branch doesn't match the trust policy (check `GitHubOrg`/`RepoName`, or that you pushed to `main`/`dev-sam`), or the workflow lacks `permissions: id-token: write`. |
| `Could not load credentials from any providers` / empty role | The `AWS_ROLE_ARN` secret is missing or misspelled. |
| `EntityAlreadyExists` for the OIDC provider during step 2 | The provider already exists: redeploy with `CreateOIDCProvider=false`. |
| `AccessDenied` during `sam deploy` on a resource | The resource name falls outside the role's scope, e.g. a renamed stack or functions. Update the names in `github-oidc-role.yaml` and redeploy it. |
| `iam:PassRole` denied | Stack name must start with `student-management-` so the generated Lambda roles match `role/student-management-*`. |

## Updating or removing

- **Change the trust or permissions**: edit `github-oidc-role.yaml` and rerun step 2.
- **Add another branch** that should deploy: add a line under `token.actions.githubusercontent.com:sub`.
- **Remove**:
  ```bash
  aws cloudformation delete-stack --stack-name github-oidc-student-management --region ap-southeast-1
  ```
  This deletes the role and, if this stack created it, the OIDC provider. Other projects in the
  account that use the same provider will stop working, so check first.
