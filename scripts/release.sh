#!/bin/sh
# Uploads build/lambda.zip to S3 under a key named for the bootstrap binary's
# SHA-256, and writes the bucket and key into deploy/stack.yaml. Committing
# and pushing that file deploys it through Git sync.
#
# Usage: scripts/release.sh [artifact-bucket]
#
# The bucket defaults to the one already in deploy/stack.yaml. Run
# scripts/build-lambda.sh first.
set -eu
cd "$(dirname "$0")/.."

file=deploy/stack.yaml
region=ca-central-1

current=$(sed -n 's/^  CodeS3Bucket: *"*\([^"]*\)"*$/\1/p' "$file")
bucket=${1:-$current}
test -n "$bucket" || { echo "usage: $0 <artifact-bucket>" >&2; exit 1; }
test -f build/lambda.zip || { echo "build/lambda.zip missing; run scripts/build-lambda.sh" >&2; exit 1; }

hash=$(shasum -a 256 build/lambda/bootstrap | cut -c1-16)
key=lambda/mastodometer-$hash.zip

if aws s3api head-object --region "$region" --bucket "$bucket" --key "$key" >/dev/null 2>&1; then
    echo "s3://$bucket/$key already uploaded"
else
    aws s3 cp --region "$region" build/lambda.zip "s3://$bucket/$key"
fi

sed \
    -e "s|^  CodeS3Bucket:.*|  CodeS3Bucket: \"$bucket\"|" \
    -e "s|^  CodeS3Key:.*|  CodeS3Key: \"$key\"|" \
    "$file" > "$file.tmp"
mv "$file.tmp" "$file"
echo "$file now points at s3://$bucket/$key"
