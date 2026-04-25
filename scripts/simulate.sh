#!/usr/bin/env bash
# Validate provisioned IAM roles against expected ALLOW/DENY cases.
# Run after `terraform apply`. Reads role ARNs from terraform output.
set -euo pipefail

cd "$(dirname "$0")/../terraform"

DEV_ROLE=$(terraform output -raw developer_role_arn)
LAMBDA_ROLE=$(terraform output -raw lambda_exec_role_arn)
BOUNDARY=$(terraform output -raw boundary_arn)
BUCKET=$(grep '^data_bucket_name' terraform.tfvars | cut -d'"' -f2)

pass=0; fail=0
check() {
  local label="$1" expected="$2" decision="$3"
  if [[ "$decision" == "$expected" ]]; then
    echo "  ✅ $label  (got $decision)"
    pass=$((pass+1))
  else
    echo "  ❌ $label  (expected $expected, got $decision)"
    fail=$((fail+1))
  fi
}

simulate() {
  local principal="$1" action="$2" resource="$3" extra="${4:-}"
  # shellcheck disable=SC2086
  aws iam simulate-principal-policy \
    --policy-source-arn "$principal" \
    --action-names "$action" \
    --resource-arns "$resource" \
    $extra \
    --query 'EvaluationResults[0].EvalDecision' --output text
}

echo "=== DeveloperRole ==="
check "iam:CreateRole WITH boundary" "allowed" \
  "$(simulate "$DEV_ROLE" iam:CreateRole '*' "--context-entries ContextKeyName=iam:PermissionsBoundary,ContextKeyValues=$BOUNDARY,ContextKeyType=string")"
check "iam:CreateRole WITHOUT boundary" "implicitDeny" \
  "$(simulate "$DEV_ROLE" iam:CreateRole '*')"
check "iam:CreateUser (hard deny)" "explicitDeny" \
  "$(simulate "$DEV_ROLE" iam:CreateUser '*')"
check "kms:ScheduleKeyDeletion (hard deny)" "explicitDeny" \
  "$(simulate "$DEV_ROLE" kms:ScheduleKeyDeletion '*')"

echo "=== LambdaExecRole ==="
check "s3:GetObject in incoming/" "allowed" \
  "$(simulate "$LAMBDA_ROLE" s3:GetObject "arn:aws:s3:::$BUCKET/incoming/file.json")"
check "s3:GetObject in private/" "implicitDeny" \
  "$(simulate "$LAMBDA_ROLE" s3:GetObject "arn:aws:s3:::$BUCKET/private/file.json")"
check "s3:DeleteBucket on bucket" "implicitDeny" \
  "$(simulate "$LAMBDA_ROLE" s3:DeleteBucket "arn:aws:s3:::$BUCKET")"

echo
echo "Passed: $pass    Failed: $fail"
[[ $fail -eq 0 ]]
