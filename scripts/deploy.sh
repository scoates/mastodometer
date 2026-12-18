#!/bin/sh
# Deploys deploy/template.yaml with the parameters in deploy/stack.yaml,
# without Git sync. Use it to create the stack before Git sync is connected,
# or to preview a change. Once Git sync is on, the next push overwrites
# anything deployed this way that isn't also in git.
#
# Usage: scripts/deploy.sh [stack-name] [Key=Value ...]
#
# Key=Value arguments override deploy/stack.yaml.
# ROLE_ARN in the environment sets the stack's service role (the bootstrap
# stack's DeployRoleArn output); the stack keeps it for later updates.
# REVIEW=1 creates the change set without applying it.
set -eu
cd "$(dirname "$0")/.."

stack=mastodometer
case "${1:-}" in
    "" | *=*) ;;
    *)
        stack=$1
        shift
        ;;
esac
region=ca-central-1

params=$(awk '
    /^parameters:/ { inside = 1; next }
    /^[^ #]/ { inside = 0 }
    inside && /^  [A-Za-z0-9]+:/ {
        name = $1
        sub(/:$/, "", name)
        value = $0
        sub(/^  [A-Za-z0-9]+: */, "", value)
        gsub(/^"|"$/, "", value)
        print name "=" value
    }
' deploy/stack.yaml)

# Parameter values contain no spaces, so word splitting is safe here.
# shellcheck disable=SC2086
set -- $params "$@"

set -- --region "$region" \
    --template-file deploy/template.yaml \
    --stack-name "$stack" \
    --capabilities CAPABILITY_IAM \
    --no-fail-on-empty-changeset \
    --parameter-overrides "$@"
if [ -n "${ROLE_ARN:-}" ]; then
    set -- --role-arn "$ROLE_ARN" "$@"
fi
if [ -n "${REVIEW:-}" ]; then
    set -- --no-execute-changeset "$@"
fi

aws cloudformation deploy "$@"

if [ -z "${REVIEW:-}" ]; then
    aws cloudformation describe-stacks \
        --region "$region" \
        --stack-name "$stack" \
        --query "Stacks[0].Outputs" \
        --output table
fi
