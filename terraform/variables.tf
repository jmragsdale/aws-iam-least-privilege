variable "region" {
  type        = string
  default     = "us-east-1"
  description = "AWS region"
}

variable "project_tag" {
  type        = string
  default     = "sandbox"
  description = "Value of the Project tag — used by ABAC and the boundary's resource conditions"
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "boundary_name" {
  type        = string
  default     = "DevBoundary"
  description = "Name of the permission boundary policy"
}

variable "data_bucket_name" {
  type        = string
  description = "S3 bucket the Lambda exec role is allowed to read/write under incoming/*"
}

variable "lambda_function_name" {
  type        = string
  default     = "ingest-fn"
  description = "Lambda function name — used to scope CloudWatch Logs access"
}
