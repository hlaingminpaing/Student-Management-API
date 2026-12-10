# AWS SAM Guide: Prepare, Deploy, Delete

This guide covers deploying the Student Management API to **your own AWS account** with AWS SAM.

## What gets created

| Resource | Purpose |
|---|---|
| DynamoDB table `Students-<stage>` | Student data (kept when the stack is deleted) |
| 4 Lambda functions (Python) | create / get / update / delete student |
| API Gateway REST API | `POST /students`, `GET/PUT/DELETE /students/{id}` (no auth, testing only) |
| S3 bucket (static website) | Hosts the `frontend/` folder |

> [!WARNING]
> The API has no authentication and the S3 bucket is public. Use it for testing only.

---

## 1. Prepare

### Requirements
- An AWS account
- [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)
- [AWS SAM CLI](https://docs.aws.amazon.com/serverless-application-model/latest/developerguide/install-sam-cli.html)
- Python 3.14 (matches `Runtime: python3.14` in `template.yaml`; change both together if needed)
- Git

### Check installation
```powershell
aws --version
sam --version
python --version
```

### Configure AWS credentials
Create an IAM user (or use SSO) with permission for CloudFormation, Lambda, API Gateway, DynamoDB, S3 and IAM. Then:
```powershell
aws configure                      # uses the "default" profile
# or a named profile:
aws configure --profile myprofile
```
Verify:
```powershell
aws sts get-caller-identity --profile default
```

### Get the code
```powershell
git clone <your-repo-url>
cd Student-Management-API
```

### Check `samconfig.toml`
The defaults are:

| Setting | Value |
|---|---|
| Stack name | `student-management-dev` |
| Region | `ap-southeast-1` |
| Profile | `default` |
| Stage | `dev` |

Edit these, or pass `--profile` / `--region` on the command line, to use your own.

---

## 2. Create (deploy)

### Option A: One command (recommended)
```powershell
.\deploy.ps1          # Windows
./deploy.sh           # Mac / Linux
```
The script:
1. `sam build`
2. `sam deploy`
3. Reads the stack outputs
4. Writes `frontend/config.js` with your API URL
5. Syncs `frontend/` to the S3 bucket
6. Prints the API endpoint and the frontend URL

Production stack: `.\deploy.ps1 -Env prod`

### Option B: Manual steps
```powershell
sam validate --lint
sam build
sam deploy --guided --profile default     # first time; answers are saved to samconfig.toml
```
Later deploys: `sam build; sam deploy`

Then publish the frontend:
```powershell
# Get outputs
aws cloudformation describe-stacks --stack-name student-management-dev --region ap-southeast-1 `
  --query "Stacks[0].Outputs" --output table

# Point the frontend to your API (use the StudentsEndpoint value)
'window.APP_CONFIG = { apiEndpoint: "https://<api-id>.execute-api.ap-southeast-1.amazonaws.com/dev/students" };' |
  Set-Content -Encoding utf8 frontend\config.js

# Upload (use the FrontendBucketName value)
aws s3 sync frontend/ s3://<FrontendBucketName>/ --delete --region ap-southeast-1
```

### Outputs
| Output | Meaning |
|---|---|
| `StudentsEndpoint` | Full `/students` URL used by the frontend |
| `ApiBaseUrl` | API base URL |
| `FrontendUrl` | S3 website URL (open in a browser) |
| `FrontendBucketName` | Bucket that holds the frontend |
| `StudentsTableName` | DynamoDB table name |

### Test the API
```powershell
# Create
curl.exe -X POST -H "Content-Type: application/json" `
  -d '{\"studentID\":\"1\",\"name\":\"Alice\",\"email\":\"a@b.com\",\"major\":\"CS\",\"gpa\":3.5}' `
  https://<api-id>.execute-api.ap-southeast-1.amazonaws.com/dev/students

# Get
curl.exe https://<api-id>.execute-api.ap-southeast-1.amazonaws.com/dev/students/1
```

---

## 3. Update

After changing Lambda code, the template or the frontend, run `.\deploy.ps1` again.

---

## 4. Delete

> [!IMPORTANT]
> CloudFormation cannot delete an S3 bucket that has files in it, so empty it first.

**1. Empty the frontend bucket**
```powershell
aws s3 rm s3://<FrontendBucketName> --recursive --profile default
```

**2. Delete the stack**
```powershell
sam delete --stack-name student-management-dev --region ap-southeast-1 --profile default
```
Answer `y` to also remove the SAM deployment artifacts.

**3. Delete the DynamoDB table (optional)**

The table uses `DeletionPolicy: Retain`, so it and its data remain after the stack is deleted:
```powershell
aws dynamodb delete-table --table-name Students-dev --region ap-southeast-1 --profile default
```

**4. Verify**
```powershell
aws cloudformation describe-stacks --stack-name student-management-dev --region ap-southeast-1
```
It should report that the stack does not exist.

---

## Troubleshooting

| Problem | Cause / fix |
|---|---|
| `Missing Authentication Token` | The URL or method doesn't match a route. Use `POST /students` or `GET/PUT/DELETE /students/{id}`. There is no `GET /students`. |
| S3 website shows `NoSuchKey: index.html` | The frontend wasn't uploaded. Run `.\deploy.ps1` or the `aws s3 sync` command above. |
| Frontend can't reach the API | `frontend/config.js` is missing or has the wrong URL. Re-run `deploy.ps1`. |
| `400 Missing field(s)` | The body needs `studentID, name, email, major, gpa`. |
| Stack delete fails on the bucket | The bucket isn't empty. Run the `aws s3 rm` step. |
| `Unable to locate credentials` | Run `aws configure`, or pass `--profile`. |
| Bucket name or stack already exists | Use a different stack name (`--stack-name`) or region. |
| Python runtime error during build | Install Python 3.14, or change `Runtime` in `template.yaml`. |

## 5. CI/CD with GitHub Actions (AWS OIDC)

The workflow [`.github/workflows/sam-deploy.yml`](.github/workflows/sam-deploy.yml) deploys with short-lived credentials from **AWS OIDC**, so no access keys are stored in GitHub.

### How the workflow behaves

| Trigger | Result |
|---|---|
| Pull request to `main` or `dev-sam` | Lint, compile check and `sam build` only (no deploy) |
| Push to `dev-sam` | Deploys the **dev** stack (`samconfig.toml` `[default]`) |
| Push to `main` | Deploys the **prod** stack (`samconfig.toml` `[prod]`) |
| Manual run (Actions > Run workflow) | Deploys the chosen environment (`dev` or `prod`) |

The deploy job runs `deploy.sh`, which builds, deploys and syncs the frontend to S3. Pushes that only change `*.md` files are ignored.

### Step 1: Create the GitHub OIDC provider in AWS (once per account)
```powershell
aws iam create-open-id-connect-provider `
  --url https://token.actions.githubusercontent.com `
  --client-id-list sts.amazonaws.com
```
Skip this if the provider already exists (check IAM > Identity providers).

### Step 2: Create the IAM role
Create a role named, for example, `github-actions-sam-deploy` with this **trust policy**. Replace `<ACCOUNT_ID>`, `<GITHUB_USER_OR_ORG>` and `<REPO>`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::<ACCOUNT_ID>:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
        },
        "StringLike": {
          "token.actions.githubusercontent.com:sub": [
            "repo:<GITHUB_USER_OR_ORG>/<REPO>:environment:dev",
            "repo:<GITHUB_USER_OR_ORG>/<REPO>:environment:prod",
            "repo:<GITHUB_USER_OR_ORG>/<REPO>:pull_request"
          ]
        }
      }
    }
  ]
}
```

> [!IMPORTANT]
> The deploy job uses `environment: dev|prod`. For such jobs GitHub puts `environment:<name>` in the token `sub` claim (not `ref:refs/heads/...`), so the trust policy must list the environments, as above.

### Step 3: Attach permissions to the role
The role must be able to create and manage the resources in `template.yaml`:

- CloudFormation (including the `aws-sam-cli-managed-default` stack)
- S3 (the SAM artifact bucket and the frontend bucket)
- Lambda
- API Gateway
- DynamoDB
- IAM (create roles and pass them to Lambda)

For testing, `PowerUserAccess` plus an inline policy for IAM role actions (`iam:CreateRole`, `iam:DeleteRole`, `iam:GetRole`, `iam:PassRole`, `iam:AttachRolePolicy`, `iam:DetachRolePolicy`, `iam:PutRolePolicy`, `iam:DeleteRolePolicy`, `iam:TagRole`) is the simplest. For real use, narrow it to the stack's resources.

### Step 4: Add the role ARN to GitHub
1. In the repo, go to **Settings > Environments** and create `dev` and `prod`. Add required reviewers on `prod` for an approval gate.
2. Add a secret named `AWS_ROLE_ARN` with the role ARN, for example `arn:aws:iam::<ACCOUNT_ID>:role/github-actions-sam-deploy`. Put it under **Settings > Secrets and variables > Actions** (repository secret), or per environment.

The region is set in the workflow (`AWS_REGION: ap-southeast-1`). Change it there and in `samconfig.toml` to deploy somewhere else.

### Step 5: Run it
```powershell
git checkout -b dev-sam
git push origin dev-sam      # deploys dev
```
Merge to `main` to deploy prod. The run summary on the Actions page lists the **API endpoint** and **Frontend URL**.

### Required workflow settings
```yaml
permissions:
  id-token: write   # needed to request the OIDC token
  contents: read
```
and the credentials step:
```yaml
- uses: aws-actions/configure-aws-credentials@v4
  with:
    role-to-assume: ${{ secrets.AWS_ROLE_ARN }}
    aws-region: ${{ env.AWS_REGION }}
```

### CI troubleshooting

| Error | Fix |
|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | The trust policy `sub` doesn't match. Check the repo name and the `environment:<name>` entries, and that the OIDC provider exists. |
| `Credentials could not be loaded` | `AWS_ROLE_ARN` secret is missing or the job lacks `id-token: write`. |
| `AccessDenied` during deploy | Add the missing permission to the role (see Step 3). |
| Prod deploy is waiting | The `prod` environment has required reviewers. Approve it in the Actions run. |
| Deploy didn't trigger | The branch isn't `main` or `dev-sam`, or only `*.md` files changed. |
