#!/usr/bin/env bash
# Build + deploy the SAM stack, then publish the frontend to S3.
# Usage: ./deploy.sh [config-env]   (default: "default"; e.g. ./deploy.sh prod)
set -euo pipefail
ENV="${1:-default}"
cd "$(dirname "$0")"

sam build
# In CI (GitHub Actions sets CI=true) never wait for interactive changeset confirmation
sam deploy --config-env "$ENV" ${CI:+--no-confirm-changeset --no-progressbar}

STACK=$(python3 -c "import tomllib,sys;c=tomllib.load(open('samconfig.toml','rb'));print(c['$ENV']['global']['parameters']['stack_name'])")
REGION=$(python3 -c "import tomllib;c=tomllib.load(open('samconfig.toml','rb'));print(c['$ENV']['deploy']['parameters']['region'])")

out() { aws cloudformation describe-stacks --stack-name "$STACK" --region "$REGION" \
        --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text; }

API=$(out StudentsEndpoint)
BUCKET=$(out FrontendBucketName)
URL=$(out FrontendUrl)

echo "window.APP_CONFIG = { apiEndpoint: \"$API\" };" > frontend/config.js
aws s3 sync frontend/ "s3://$BUCKET/" --delete --region "$REGION"

echo ""
echo "API endpoint : $API"
echo "Frontend URL : $URL"
