#!/bin/sh
# Packages and deploys deploy/template.yaml to ca-central-1.
#
# Usage: scripts/deploy.sh <artifact-bucket> [stack-name]
#
# The bucket holds the uploaded lambda.zip and must be in ca-central-1.
# Set RATE_SALT in the environment on the first deploy; later deploys keep the
# stack's existing value when it is unset.
set -eu
cd "$(dirname "$0")/.."

bucket=$1
stack=${2:-mastodometer}
region=ca-central-1

test -f build/lambda.zip || { echo "build/lambda.zip missing; run scripts/build-lambda.sh" >&2; exit 1; }

aws cloudformation package \
    --region "$region" \
    --template-file deploy/template.yaml \
    --s3-bucket "$bucket" \
    --s3-prefix "$stack" \
    --output-template-file build/packaged.yaml

if [ -n "${RATE_SALT:-}" ]; then
    aws cloudformation deploy \
        --region "$region" \
        --template-file build/packaged.yaml \
        --stack-name "$stack" \
        --capabilities CAPABILITY_IAM \
        --parameter-overrides "RateSalt=$RATE_SALT"
else
    aws cloudformation deploy \
        --region "$region" \
        --template-file build/packaged.yaml \
        --stack-name "$stack" \
        --capabilities CAPABILITY_IAM
fi

aws cloudformation describe-stacks \
    --region "$region" \
    --stack-name "$stack" \
    --query "Stacks[0].Outputs" \
    --output table
