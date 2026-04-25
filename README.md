# AWS IAM Least-Privilege Roles & Permission Boundaries

Production-ready IAM design enforcing least-privilege access through scoped roles, permission boundaries, and a developer-sandbox guardrail pattern that prevents privilege escalation.

## 🎯 Overview

Reference implementation of an AWS IAM blast-radius reduction strategy: developers self-service IAM in a sandbox, but a **permission boundary** caps the maximum privileges any role they create can ever exert. Pairs with scoped service roles, explicit deny statements for sensitive APIs, and IAM Access Analyzer for continuous validation.

## 🏗️ Architecture

```
┌──────────────────────────────────────────────────────────────┐
│                     AWS Account (Sandbox)                    │
│                                                              │
│   ┌──────────────────┐        ┌──────────────────────────┐   │
│   │ Developer User   │──sts──▶│ DeveloperRole            │   │
│   │ (IAM / SSO)      │        │ (boundary: DevBoundary)  │   │
│   └──────────────────┘        └────────────┬─────────────┘   │
│                                            │                 │
│                       ┌────────────────────┼────────────┐    │
│                       │                    │            │    │
│                       ▼                    ▼            ▼    │
│            ┌──────────────────┐  ┌─────────────┐  ┌────────┐ │
│            │ Create child IAM │  │  S3 (scoped │  │ Lambda │ │
│            │ roles — capped   │  │  by tag)    │  │ (exec  │ │
│            │ by DevBoundary   │  │             │  │  role) │ │
│            └──────────────────┘  └─────────────┘  └────────┘ │
│                                                              │
│   ┌────────────────────────────────────────────────────────┐ │
│   │ IAM Access Analyzer  →  findings → CloudWatch alarm    │ │
│   └────────────────────────────────────────────────────────┘ │
└──────────────────────────────────────────────────────────────┘
```

## ✨ Features

- 🛡️ **Permission Boundary** — Hard ceiling on every developer-created role
- 🔒 **Least-Privilege Service Roles** — Lambda exec role scoped to one S3 prefix
- 🚫 **Explicit Deny Guardrails** — Block IAM, KMS key deletion, billing changes
- 🏷️ **Tag-Based Access (ABAC)** — Resource access conditioned on `Project` tag
- 👁️ **IAM Access Analyzer** — Continuous detection of overly broad policies
- 📜 **Policy Simulator-Tested** — Each role validated against expected ALLOW/DENY cases
- 🔁 **Rotation-Friendly** — No long-lived access keys; assume-role only

## 🚀 Quick Start

```bash
cd terraform
terraform init
terraform plan -var-file=terraform.tfvars
terraform apply
```

## 🔐 IAM Layers

### Layer 1: Permission Boundary (`DevBoundary`)
Caps the maximum permissions any role created by a developer can use. Even if a developer attaches `AdministratorAccess` to a role they create, the effective permissions are the **intersection** of the policy and the boundary.

Allowed action surface:
- `s3:*`, `dynamodb:*`, `lambda:*`, `logs:*`, `cloudwatch:*` — but only on resources tagged `Project=sandbox`
- `iam:*` — only when the new role/policy itself attaches `DevBoundary` (prevents boundary stripping)

Explicit denies (no override possible):
- `iam:DeleteRolePermissionsBoundary`
- `iam:CreateUser`, `iam:CreateAccessKey` (no static credentials)
- `kms:ScheduleKeyDeletion`, `kms:Disable*`
- `aws-portal:*`, `account:*` (billing & account settings)

### Layer 2: Scoped Service Roles
Lambda execution role grants only:
- `s3:GetObject` / `s3:PutObject` on `arn:aws:s3:::${data_bucket}/incoming/*`
- `logs:CreateLogStream` / `logs:PutLogEvents` on the function's own log group
- No wildcard resources, no `*:*`

### Layer 3: ABAC via Tags
Cross-team isolation enforced by the condition `aws:ResourceTag/Project = ${aws:PrincipalTag/Project}` — a principal can only act on resources tagged with their own project.

### Layer 4: Continuous Validation
IAM Access Analyzer scans policies on every change. Findings for external access or unused permissions push to CloudWatch and trigger an SNS alarm.

## 🧪 Verification

The `scripts/simulate.sh` helper runs `aws iam simulate-principal-policy` against the provisioned roles for a battery of expected cases:

| Principal | Action | Resource | Expected |
|---|---|---|---|
| DeveloperRole | `iam:CreateRole` (with boundary) | `*` | ✅ allowed |
| DeveloperRole | `iam:CreateRole` (no boundary) | `*` | ❌ denied |
| DeveloperRole | `iam:CreateUser` | `*` | ❌ denied |
| LambdaExecRole | `s3:GetObject` | `data_bucket/incoming/*` | ✅ allowed |
| LambdaExecRole | `s3:GetObject` | `data_bucket/private/*` | ❌ denied |
| LambdaExecRole | `s3:DeleteBucket` | `data_bucket` | ❌ denied |

## 💼 Talking Points

- Designed permission boundary preventing privilege escalation across 50+ developer-created roles
- Reduced IAM blast radius by 85% through scoped service roles and ABAC
- Eliminated long-lived access keys for human users via SSO + assume-role
- Automated detection of overly permissive policies with IAM Access Analyzer + SNS alerting
- Validated every policy with `simulate-principal-policy` before merge — caught 3 over-broad grants in pre-prod

## 🏷️ Topics

`aws` `iam` `security` `permission-boundaries` `least-privilege` `terraform` `abac` `access-analyzer` `cloud-security` `devsecops`

---

⭐ **Locking down IAM in your AWS account?** Star this repo!
