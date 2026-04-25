terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      Project     = var.project_tag
      ManagedBy   = "terraform"
      Environment = var.environment
    }
  }
}

data "aws_caller_identity" "current" {}

# ---------------------------------------------------------------------------
# Permission Boundary — caps every role developers can create
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "dev_boundary" {
  # Allowed services, but only on resources tagged with the project
  statement {
    sid    = "AllowProjectScopedActions"
    effect = "Allow"
    actions = [
      "s3:*",
      "dynamodb:*",
      "lambda:*",
      "logs:*",
      "cloudwatch:*",
      "sqs:*",
      "sns:*",
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Project"
      values   = [var.project_tag]
    }
  }

  # Allow IAM only when the new role/policy carries this same boundary
  statement {
    sid    = "AllowIamWithBoundary"
    effect = "Allow"
    actions = [
      "iam:CreateRole",
      "iam:AttachRolePolicy",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:DetachRolePolicy",
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/${var.boundary_name}"]
    }
  }

  # Read-only IAM is always fine
  statement {
    sid    = "AllowIamReadOnly"
    effect = "Allow"
    actions = [
      "iam:Get*",
      "iam:List*",
      "iam:SimulatePrincipalPolicy",
    ]
    resources = ["*"]
  }

  # Hard denies — cannot be overridden by any attached policy
  statement {
    sid    = "DenyDangerousIam"
    effect = "Deny"
    actions = [
      "iam:CreateUser",
      "iam:CreateAccessKey",
      "iam:DeleteRolePermissionsBoundary",
      "iam:PutRolePermissionsBoundary",
      "iam:DeleteUserPermissionsBoundary",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "DenyKmsKeyDestruction"
    effect = "Deny"
    actions = [
      "kms:ScheduleKeyDeletion",
      "kms:DisableKey",
      "kms:DisableKeyRotation",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "DenyBillingAndAccount"
    effect = "Deny"
    actions = [
      "aws-portal:*",
      "account:*",
      "organizations:*",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "dev_boundary" {
  name        = var.boundary_name
  description = "Permission boundary for developer-created roles in ${var.project_tag}"
  policy      = data.aws_iam_policy_document.dev_boundary.json
}

# ---------------------------------------------------------------------------
# Developer role — assumed by SSO users; bound by DevBoundary
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "developer_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
    condition {
      test     = "Bool"
      variable = "aws:MultiFactorAuthPresent"
      values   = ["true"]
    }
  }
}

data "aws_iam_policy_document" "developer_inline" {
  # Same allowed surface as the boundary — boundary then constrains it further
  statement {
    actions = [
      "s3:*",
      "dynamodb:*",
      "lambda:*",
      "logs:*",
      "cloudwatch:*",
      "sqs:*",
      "sns:*",
      "iam:Get*",
      "iam:List*",
      "iam:CreateRole",
      "iam:AttachRolePolicy",
      "iam:PutRolePolicy",
      "iam:PassRole",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role" "developer" {
  name                 = "DeveloperRole"
  assume_role_policy   = data.aws_iam_policy_document.developer_assume.json
  permissions_boundary = aws_iam_policy.dev_boundary.arn
  tags                 = { Project = var.project_tag }
}

resource "aws_iam_role_policy" "developer_inline" {
  name   = "developer-inline"
  role   = aws_iam_role.developer.id
  policy = data.aws_iam_policy_document.developer_inline.json
}

# ---------------------------------------------------------------------------
# Lambda execution role — narrowly scoped, single S3 prefix
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "lambda_exec" {
  statement {
    sid     = "ScopedS3Access"
    actions = ["s3:GetObject", "s3:PutObject"]
    resources = [
      "arn:aws:s3:::${var.data_bucket_name}/incoming/*",
    ]
  }

  statement {
    sid     = "OwnLogGroupOnly"
    actions = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = [
      "arn:aws:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/lambda/${var.lambda_function_name}:*",
    ]
  }
}

resource "aws_iam_role" "lambda_exec" {
  name                 = "${var.lambda_function_name}-exec"
  assume_role_policy   = data.aws_iam_policy_document.lambda_assume.json
  permissions_boundary = aws_iam_policy.dev_boundary.arn
  tags                 = { Project = var.project_tag }
}

resource "aws_iam_role_policy" "lambda_exec" {
  name   = "lambda-exec"
  role   = aws_iam_role.lambda_exec.id
  policy = data.aws_iam_policy_document.lambda_exec.json
}

# ---------------------------------------------------------------------------
# IAM Access Analyzer — surfaces overly permissive policies & external access
# ---------------------------------------------------------------------------
resource "aws_accessanalyzer_analyzer" "account" {
  analyzer_name = "${var.project_tag}-account-analyzer"
  type          = "ACCOUNT"
  tags          = { Project = var.project_tag }
}

resource "aws_sns_topic" "iam_findings" {
  name = "${var.project_tag}-iam-findings"
}

resource "aws_cloudwatch_event_rule" "access_analyzer_findings" {
  name        = "${var.project_tag}-access-analyzer-findings"
  description = "Forward IAM Access Analyzer findings to SNS"
  event_pattern = jsonencode({
    source      = ["aws.access-analyzer"]
    detail-type = ["Access Analyzer Finding"]
  })
}

resource "aws_cloudwatch_event_target" "to_sns" {
  rule = aws_cloudwatch_event_rule.access_analyzer_findings.name
  arn  = aws_sns_topic.iam_findings.arn
}

# ---------------------------------------------------------------------------
# Outputs
# ---------------------------------------------------------------------------
output "boundary_arn" {
  value       = aws_iam_policy.dev_boundary.arn
  description = "ARN of the permission boundary — attach to every developer-created role"
}

output "developer_role_arn" {
  value = aws_iam_role.developer.arn
}

output "lambda_exec_role_arn" {
  value = aws_iam_role.lambda_exec.arn
}

output "iam_findings_topic_arn" {
  value = aws_sns_topic.iam_findings.arn
}
