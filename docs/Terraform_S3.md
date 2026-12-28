# Terraform Infrastructure for mechlib

Complete guide for managing AWS S3 infrastructure for the mechlib project using Terraform.

## Table of Contents

1. [Project Overview](#project-overview)
2. [Understanding Terraform Concepts](#understanding-terraform-concepts)
3. [Prerequisites & Setup](#prerequisites--setup)
4. [Quick Start Guide](#quick-start-guide)
5. [Your Configuration Explained](#your-configuration-explained)
6. [Terraform Commands Reference](#terraform-commands-reference)
7. [Common Use Case Scenarios](#common-use-case-scenarios)
8. [Advanced Configurations](#advanced-configurations)
9. [Security Best Practices](#security-best-practices)
10. [Cost Optimization](#cost-optimization)
11. [Troubleshooting](#troubleshooting)
12. [Integration with Python Application](#integration-with-python-application)
13. [Next Steps](#next-steps)

---

## Project Overview

### What Gets Created

This Terraform configuration provisions the following AWS resources:

- **S3 Bucket** - Encrypted storage for mechanical keyboard images
- **KMS Key** - Customer-managed encryption key with automatic rotation
- **KMS Alias** - Human-readable name for the encryption key
- **IAM Role** (optional) - Application access role with S3 and KMS permissions

### Features

✅ **Security**
- KMS encryption with automatic key rotation
- Enforced encryption policies (blocks unencrypted uploads)
- TLS 1.2+ requirement for all connections
- All public access blocked
- Bucket ownership controls

✅ **Cost Optimization**
- Lifecycle rules: STANDARD → STANDARD_IA (90d) → GLACIER_IR (365d)
- Incomplete multipart upload cleanup (7 days)
- S3 Bucket Keys enabled (reduces KMS costs by 99%)

✅ **Data Protection**
- Optional versioning
- Bucket ownership enforced
- Deletion protection for production

✅ **Flexibility**
- Configurable via variables
- Optional CORS for web access
- Optional IAM role creation
- Environment-specific settings

### File Structure

```
terraform/
├── main.tf                   # Main infrastructure configuration
├── variables.tf              # Variable definitions
├── outputs.tf                # Output definitions
├── terraform.tfvars.example  # Example variables (safe to commit)
├── terraform.tfvars          # Your variables (DO NOT COMMIT)
└── .gitignore               # Excludes sensitive files
```

---

## Understanding Terraform Concepts

Before diving into the configuration, let's understand the key Terraform building blocks used in this project.

### Terraform Block Types

Terraform uses different types of blocks to define infrastructure. Here's what each one does:

#### 1. `data` Blocks - Read Existing Information

**What it does:** Fetches information from AWS without creating anything.

```hcl
data "aws_caller_identity" "current" {}
```

**Real-world analogy:** Like checking your ID to see your account number.

**In your main.tf:**
```hcl
data "aws_caller_identity" "current" {}
```

This retrieves:
- `data.aws_caller_identity.current.account_id` → Your AWS account ID (e.g., "123456789012")
- `data.aws_caller_identity.current.arn` → Your user ARN
- `data.aws_caller_identity.current.user_id` → Your user ID

**Why you need it:** Used to reference your AWS account ID in policies and configurations.

---

#### 2. `resource` Blocks - Create New Infrastructure

**What it does:** Creates actual AWS resources like KMS keys, IAM roles, etc.

**Real-world analogy:** Like building a new lock for your storage unit.

**In your main.tf, you have:**

1. **KMS Encryption Key**
   ```hcl
   resource "aws_kms_key" "mechlib_images" {
     description             = "KMS key for mechlib image bucket encryption"
     deletion_window_in_days = 7
     enable_key_rotation     = true
   }
   ```
   - Creates a customer-managed encryption key
   - **`deletion_window_in_days = 7`** - If you delete it, you have 7 days to recover
   - **`enable_key_rotation = true`** - AWS automatically rotates the key yearly for security

2. **KMS Key Alias** (Friendly Name)
   ```hcl
   resource "aws_kms_alias" "mechlib_images" {
     name          = "alias/mechlib-images-${var.environment}"
     target_key_id = aws_kms_key.mechlib_images.key_id
   }
   ```
   - Creates a human-readable name for the KMS key
   - Instead of using `arn:aws:kms:us-east-1:123456789012:key/abc-def-123`
   - You can reference it as `alias/mechlib-images-dev`

3. **IAM Role** (Optional - only if `create_app_role = true`)
   ```hcl
   resource "aws_iam_role" "mechlib_app" {
     count = var.create_app_role ? 1 : 0
     name  = "mechlib-app-${var.environment}"
     # ... permissions ...
   }
   ```
   - **`count = var.create_app_role ? 1 : 0`** - Conditional creation
   - If `create_app_role = true` → creates 1 role
   - If `create_app_role = false` → creates 0 roles (skips)

---

#### 3. `module` Blocks - Use Pre-Built Components

**What it does:** Uses someone else's terraform code (like importing a library).

```hcl
module "mechlib_images_bucket" {
  source  = "terraform-aws-modules/s3-bucket/aws"
  version = "~> 4.0"

  bucket = var.bucket_name
  # ... configuration ...
}
```

**Real-world analogy:** Like using a professionally designed storage unit instead of building one from scratch.

**Why use modules instead of raw resources:**

**Without module (complex, error-prone):**
```hcl
resource "aws_s3_bucket" "this" {
  bucket = "my-bucket"
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_encryption" "this" {
  bucket = aws_s3_bucket.this.id
  # ... complex encryption config ...
}

# ... 15+ more resources for full configuration
```

**With module (simple, best practices built-in):**
```hcl
module "mechlib_images_bucket" {
  source = "terraform-aws-modules/s3-bucket/aws"

  bucket = "my-bucket"
  versioning = { enabled = true }
  # Module handles all the complexity!
}
```

**The module automatically creates:**
- Main S3 bucket
- Versioning configuration
- Encryption settings
- Public access blocks
- Lifecycle rules
- CORS configuration
- Bucket policies
- ...and more!

---

### Variable References

Variables make your config reusable:

```hcl
# variables.tf - Define variable
variable "bucket_name" {
  description = "Name of the S3 bucket"
  type        = string
}

# dev.tfvars - Set value
bucket_name = "mechlib-images-dev"

# main.tf - Use variable
module "mechlib_images_bucket" {
  bucket = var.bucket_name  # ← References the variable
}
```

**Benefits:**
- Change values without editing main code
- Different values per environment (dev/staging/prod)
- Type validation and constraints

---

### Resource Dependencies

Terraform automatically handles dependencies:

```hcl
# 1. Create KMS key first
resource "aws_kms_key" "mechlib_images" {
  # ...
}

# 2. Create bucket (references KMS key)
module "mechlib_images_bucket" {
  kms_master_key_id = aws_kms_key.mechlib_images.arn  # ← Dependency!
}

# 3. Create IAM policy (references bucket)
resource "aws_iam_role_policy" "mechlib_s3_access" {
  Resource = module.mechlib_images_bucket.s3_bucket_arn  # ← Another dependency!
}
```

**Terraform execution order:**
```
1. aws_kms_key.mechlib_images
   ↓
2. module.mechlib_images_bucket (waits for KMS key)
   ↓
3. aws_iam_role_policy.mechlib_s3_access (waits for bucket)
```

**You don't need to specify order** - Terraform figures it out from references!

---

### Quick Reference: Block Types

| Block Type | Purpose | Example |
|------------|---------|---------|
| `terraform {}` | Configure Terraform itself | Provider versions |
| `provider {}` | Configure AWS connection | Region, credentials |
| `data {}` | Read existing info | Get account ID |
| `resource {}` | Create new resources | KMS key, IAM role |
| `module {}` | Use pre-built components | S3 bucket module |
| `variable {}` | Define inputs | Bucket name, region |
| `output {}` | Export values | Bucket ARN for use elsewhere |

---

## Prerequisites & Setup

### 1. AWS Account Setup

You need an AWS account with appropriate permissions. See the detailed [AWS Setup Guide](aws_setup.md) for complete instructions.

**Required IAM permissions:**
- S3 bucket creation and management
- KMS key creation and management
- IAM role creation (if using `create_app_role = true`)

### 2. Install Terraform

```bash
# Check if already installed
terraform version

# Should be v1.0 or higher
```

**Installation (if needed):**

**Linux/macOS:**
```bash
# Using package manager
brew install terraform  # macOS
# or
sudo apt-get install terraform  # Ubuntu/Debian
```

**Windows:**
Download from https://www.terraform.io/downloads

### 3. Configure AWS CLI

```bash
# Install AWS CLI (if not already installed)
aws --version

# Configure credentials
aws configure

# Verify access
aws sts get-caller-identity
```

You should see your AWS account details.

---

## Quick Start Guide

### Step 1: Configure Variables

Create your own variables file:

```bash
cd /home/brandonlau/Documents/mechlib/terraform/
cp dev.tfvars.example dev.tfvars
```

Edit `terraform.tfvars`:

```hcl
aws_region  = "us-east-1"
environment = "dev"

# IMPORTANT: Change this to a unique name!
# S3 bucket names must be globally unique across ALL AWS accounts
bucket_name = "mechlib-images-<your-name>-<random>"

enable_versioning      = true
enable_lifecycle_rules = true
enable_cors            = false
create_app_role        = false
```

**Bucket Naming Requirements:**
- Must be globally unique across ALL AWS accounts
- 3-63 characters long
- Lowercase letters, numbers, hyphens only
- Cannot start/end with hyphen
- Cannot be formatted as IP address

**Good examples:**
- `mechlib-images-john-dev`
- `mechlib-kb-pics-prod-a7x9`
- `mechlib-photos-2024-xyz`

### Step 2: Initialize Terraform

```bash
terraform init
```

**What this does:**
- Downloads AWS provider
- Downloads S3 bucket module
- Creates `.terraform/` directory
- Creates `.terraform.lock.hcl` (dependency lock file)

**Expected output:**
```
Initializing modules...
Initializing the backend...
Initializing provider plugins...
Terraform has been successfully initialized!
```

### Step 3: Preview Changes

```bash
terraform plan
```

**What this does:**
- Shows what will be created/changed/destroyed
- Validates your configuration
- Does NOT make any changes

**You should see:**
- 1 KMS key
- 1 KMS alias
- 1 S3 bucket (via module - shows as multiple resources)
- 0-2 IAM resources (if `create_app_role = true`)

**Sample output:**
```
Plan: 8 to add, 0 to change, 0 to destroy.
```

### Step 4: Deploy Infrastructure

```bash
terraform apply
```

Type `yes` when prompted.

**What this does:**
- Creates all resources in AWS
- Takes 30-60 seconds typically
- Shows progress in real-time

**Expected output:**
```
Apply complete! Resources: 8 added, 0 changed, 0 destroyed.

Outputs:

bucket_arn = "arn:aws:s3:::mechlib-images-dev-xyz"
bucket_name = "mechlib-images-dev-xyz"
kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/abc-123"
```

### Step 5: Update .env File

Copy the bucket name to your project's `.env` file:

```bash
# Get bucket name
terraform output bucket_name

# Add to .env file
cd /home/brandonlau/Documents/mechlib/
echo "AWS_S3_BUCKET=$(cd terraform && terraform output -raw bucket_name)" >> .env
echo "AWS_REGION=us-east-1" >> .env
```

✅ **You're done! Your infrastructure is now live.**

---

## Your Configuration Explained

Let's break down what each configuration option in your `main.tf` does:

### Server-Side Encryption Configuration

```hcl
server_side_encryption_configuration = {
  rule = {
    apply_server_side_encryption_by_default = {
      kms_master_key_id = aws_kms_key.mechlib_images.arn
      sse_algorithm     = "aws:kms"
    }
    bucket_key_enabled = true
  }
}
```

**What it means:**
- **`sse_algorithm = "aws:kms"`** - Use KMS encryption (vs. `"AES256"` for AWS-managed)
- **`kms_master_key_id`** - Which key to use (references the key created above)
- **`bucket_key_enabled = true`** - Uses "S3 Bucket Keys" feature:
  - Reduces KMS costs by 99%
  - Instead of calling KMS for every object, generates bucket-level key
  - Still fully encrypted, just more efficient

---

### Encryption Enforcement Policies

```hcl
attach_deny_incorrect_encryption_headers  = true
attach_deny_incorrect_kms_key_sse         = true
attach_deny_unencrypted_object_uploads    = true
attach_deny_ssec_encrypted_object_uploads = true
allowed_kms_key_arn                       = aws_kms_key.mechlib_images.arn
```

**What each does:**

| Policy | What It Blocks |
|--------|----------------|
| `attach_deny_incorrect_encryption_headers` | Uploads with wrong encryption headers |
| `attach_deny_incorrect_kms_key_sse` | Uploads using different KMS key |
| `attach_deny_unencrypted_object_uploads` | Uploads without encryption |
| `attach_deny_ssec_encrypted_object_uploads` | Uploads with customer-provided keys (SSE-C) |
| `allowed_kms_key_arn` | Only allow THIS specific KMS key |

**Result:** Makes it impossible to accidentally upload unencrypted data.

---

### Public Access Block

```hcl
block_public_acls       = true
block_public_policy     = true
ignore_public_acls      = true
restrict_public_buckets = true
```

**What each does:**

| Setting | Effect |
|---------|--------|
| `block_public_acls` | Can't make objects public via ACLs |
| `block_public_policy` | Can't attach public bucket policies |
| `ignore_public_acls` | Ignores any existing public ACLs |
| `restrict_public_buckets` | Restricts cross-account access |

**Result:** Your bucket is 100% private, no exceptions.

---

### Versioning

```hcl
versioning = {
  enabled = var.enable_versioning
}
```

**What it does:**
- `true` → Keeps old versions when you overwrite/delete
- `false` → Overwrites permanently destroy old data

**Example:**
```
Upload "keyboard.png" → Version 1
Update "keyboard.png" → Version 2 (Version 1 still exists)
Delete "keyboard.png" → Delete marker (Versions 1 & 2 still exist)
```

---

### Object Ownership

```hcl
control_object_ownership = true
object_ownership         = "BucketOwnerEnforced"
```

**What it means:**

| Setting | Who Owns Objects |
|---------|------------------|
| `BucketOwnerEnforced` | **You own everything** (recommended) |
| `BucketOwnerPreferred` | You own objects if uploader allows |
| `ObjectWriter` | Uploader owns their uploads |

**Why it matters:**
- **BucketOwnerEnforced** - Simplest, disables ACLs entirely
- Prevents permission issues when different IAM users upload
- Modern S3 best practice (ACLs are legacy)

---

### Lifecycle Rules

```hcl
lifecycle_rule = [
  {
    id      = "transition-old-images"
    enabled = var.enable_lifecycle_rules

    filter = {
      prefix = ""  # Apply to ALL objects
    }

    transition = [
      {
        days          = 90
        storage_class = "STANDARD_IA"
      },
      {
        days          = 365
        storage_class = "GLACIER_IR"
      }
    ]
  }
]
```

**Timeline:**

```
Day 0: Upload → STANDARD storage ($0.023/GB/month)
       ↓
Day 90: Auto-transition → STANDARD_IA ($0.0125/GB/month) - 46% cheaper
       ↓
Day 365: Auto-transition → GLACIER_IR ($0.004/GB/month) - 83% cheaper
```

**Key parts:**
- **`id`** - Name for this rule (for identification)
- **`enabled`** - Turn on/off via variable
- **`filter.prefix = ""`** - Empty prefix = all objects (could be `"logs/"` for just logs)
- **`transition`** - Array of storage class changes
- **`days`** - How many days after upload

---

### CORS Configuration

```hcl
cors_rule = var.enable_cors ? [
  {
    allowed_methods = ["GET", "HEAD"]
    allowed_origins = var.cors_allowed_origins
    allowed_headers = ["*"]
    expose_headers  = ["ETag"]
    max_age_seconds = 3600
  }
] : []
```

**What it does:**
- **Conditional:** Only creates CORS rules if `enable_cors = true`
- **`? [...] : []`** - Ternary operator (if true, use array; if false, empty array)

**CORS explained:**
- **C**ross-**O**rigin **R**esource **S**haring
- Allows web browsers to access S3 from different domains
- **`allowed_methods`** - Which HTTP methods (`GET`, `POST`, `PUT`, `DELETE`)
- **`allowed_origins`** - Which websites can access (e.g., `https://example.com`)
- **`max_age_seconds = 3600`** - Browser caches CORS response for 1 hour

**Example:**
```
Your website: https://myapp.com
S3 bucket: mechlib-images.s3.amazonaws.com

Without CORS: ❌ Browser blocks image loading
With CORS:    ✅ Browser allows image loading
```

---

### Force Destroy

```hcl
force_destroy = var.environment == "dev" ? true : false
```

**What it does:**
- **`environment == "dev"`** - Checks if environment is "dev"
- **`true`** - Allows `terraform destroy` even with objects in bucket
- **`false`** - Prevents accidental deletion of production data

**Behavior:**

| Environment | `force_destroy` | `terraform destroy` |
|-------------|----------------|---------------------|
| `dev` | `true` | ✅ Deletes bucket + all objects |
| `staging` | `false` | ❌ Fails if bucket has objects |
| `prod` | `false` | ❌ Fails if bucket has objects |

**Safety feature:** Prevents accidentally destroying production data.

---

## Terraform Commands Reference

### View Current State

```bash
# Show all resources
terraform state list

# Show specific resource details
terraform state show module.mechlib_images_bucket.aws_s3_bucket.this[0]

# Show resource addresses
terraform state list | grep bucket
```

### View Outputs

```bash
# All outputs
terraform output

# Specific output
terraform output bucket_name
terraform output kms_key_arn

# JSON format (useful for scripts)
terraform output -json

# Raw value (no quotes, useful for shell scripts)
terraform output -raw bucket_name
```

### Update Infrastructure

After changing `terraform.tfvars` or `.tf` files:

```bash
terraform plan   # Preview changes
terraform apply  # Apply changes
```

### Format Code

```bash
# Format all .tf files
terraform fmt

# Check formatting without changes
terraform fmt -check

# Format specific file
terraform fmt main.tf
```

### Validate Configuration

```bash
# Check syntax and configuration
terraform validate

# More verbose output
terraform validate -json
```

### Destroy Infrastructure

**⚠️ Warning: This deletes the bucket and all images!**

```bash
# Preview what will be destroyed
terraform plan -destroy

# Destroy everything
terraform destroy

# Destroy specific resource
terraform destroy -target=module.mechlib_images_bucket
```

Only works if bucket is empty OR `force_destroy = true` in dev environment.

### Manage State

```bash
# Refresh state from AWS
terraform refresh

# Move resource in state
terraform state mv SOURCE DESTINATION

# Remove resource from state (doesn't delete in AWS)
terraform state rm ADDRESS

# Import existing resource
terraform import ADDRESS ID
```

---

## Common Use Case Scenarios

### Use Case 1: Adding CORS for Web Access

If you want to access images from a web application:

**Update terraform.tfvars:**
```hcl
enable_cors = true
cors_allowed_origins = ["https://myapp.com", "https://www.myapp.com"]
```

**Apply changes:**
```bash
terraform apply
```

**What this enables:**
- Web browsers can load images directly from S3
- Supports `GET` and `HEAD` requests
- Caches CORS preflight for 1 hour

---

### Use Case 2: Creating IAM Role for EC2/Lambda

If you want to access S3 from EC2 instances or Lambda functions:

**Update terraform.tfvars:**
```hcl
create_app_role = true
```

**Apply changes:**
```bash
terraform apply
```

**Get role ARN:**
```bash
terraform output app_role_arn
```

**Use in EC2:**
- Attach the role to your EC2 instance profile
- Application code uses boto3 without hardcoded credentials

---

### Use Case 3: Disable Lifecycle Rules (Keep All Data in STANDARD)

If you want to keep all images in STANDARD storage:

**Update terraform.tfvars:**
```hcl
enable_lifecycle_rules = false
```

**Apply changes:**
```bash
terraform apply
```

**Result:**
- Images remain in STANDARD storage indefinitely
- Higher storage costs but instant access
- Good for frequently accessed data

---

### Use Case 4: Enable Versioning

Protect against accidental deletions or overwrites:

**Update terraform.tfvars:**
```hcl
enable_versioning = true
```

**Apply changes:**
```bash
terraform apply
```

**Result:**
- Old versions kept when overwriting
- Can restore deleted files
- Adds storage cost for multiple versions

---

## Advanced Configurations

### Multi-Environment Setup

Manage dev, staging, and prod with separate tfvars files:

```bash
# Create environment-specific files
dev.tfvars.dev
dev.tfvars.staging
dev.tfvars.prod
```

**Deploy to specific environment:**
```bash
# Development
terraform apply -var-file=dev.tfvars.dev

# Staging
terraform apply -var-file=dev.tfvars.staging

# Production
terraform apply -var-file=dev.tfvars.prod
```

---

### Using Terraform Workspaces

Alternative approach for multiple environments:

```bash
# Create workspaces
terraform workspace new dev
terraform workspace new staging
terraform workspace new prod

# Switch workspace
terraform workspace select dev

# List workspaces
terraform workspace list

# Current workspace
terraform workspace show
```

**Reference workspace in config:**
```hcl
bucket_name = "mechlib-images-${terraform.workspace}"
```

---

### Custom Policy Attachments

Add custom bucket policies for specific use cases:

```hcl
# In main.tf
module "mechlib_images_bucket" {
  # ... existing config ...

  attach_policy = true
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowSpecificIPAccess"
        Effect = "Allow"
        Principal = "*"
        Action = "s3:GetObject"
        Resource = "${module.mechlib_images_bucket.s3_bucket_arn}/*"
        Condition = {
          IpAddress = {
            "aws:SourceIp" = ["203.0.113.0/24"]
          }
        }
      }
    ]
  })
}
```

---

### Logging to Central Bucket

Track all S3 access for audit purposes:

```hcl
# Create log bucket
module "log_bucket" {
  source = "terraform-aws-modules/s3-bucket/aws"

  bucket = "mechlib-logs-${var.environment}"

  control_object_ownership = true
  object_ownership         = "BucketOwnerEnforced"

  attach_access_log_delivery_policy = true
}

# Update main bucket to send logs
module "mechlib_images_bucket" {
  # ... existing config ...

  logging = {
    target_bucket = module.log_bucket.s3_bucket_id
    target_prefix = "s3-access-logs/"
  }

  depends_on = [module.log_bucket]
}
```

---

## Security Best Practices

### Current Security Posture ✅

Your configuration already implements these best practices:

- ✅ KMS encryption enabled with automatic rotation
- ✅ All public access blocked
- ✅ TLS 1.2+ required for all connections
- ✅ Unencrypted uploads denied
- ✅ Bucket ownership enforced
- ✅ Specific KMS key required (can't use wrong key)
- ✅ Customer-provided encryption keys blocked

### Additional Recommendations

#### 1. Enable MFA Delete (Production)

Require multi-factor authentication to delete objects:

```hcl
versioning = {
  enabled    = true
  mfa_delete = true  # Requires MFA to delete versions
}
```

**Note:** Can only be enabled by root account using AWS CLI:
```bash
aws s3api put-bucket-versioning \
  --bucket mechlib-images-prod \
  --versioning-configuration Status=Enabled,MFADelete=Enabled \
  --mfa "arn:aws:iam::123456789012:mfa/root-account-mfa-device XXXXXX"
```

---

#### 2. Enable CloudTrail Logging

Track all API calls to your bucket:

```hcl
resource "aws_cloudtrail" "s3_audit" {
  name           = "mechlib-s3-audit"
  s3_bucket_name = module.audit_log_bucket.s3_bucket_id

  event_selector {
    read_write_type           = "All"
    include_management_events = true

    data_resource {
      type   = "AWS::S3::Object"
      values = ["${module.mechlib_images_bucket.s3_bucket_arn}/*"]
    }
  }
}
```

---

#### 3. Use IAM Roles Instead of Access Keys

**Avoid:**
```python
# Hardcoded credentials (NEVER do this)
s3_client = boto3.client(
    's3',
    aws_access_key_id='AKIAIOSFODNN7EXAMPLE',
    aws_secret_access_key='wJalrXUtnFEMI/K7MDENG/...'
)
```

**Instead:**
```python
# Uses IAM role attached to EC2/Lambda (secure)
s3_client = boto3.client('s3')
```

---

#### 4. Implement Least Privilege IAM Policies

Only grant necessary permissions:

```hcl
# Good: Specific actions on specific bucket
policy = jsonencode({
  Statement = [{
    Action = [
      "s3:GetObject",
      "s3:PutObject"
    ]
    Resource = "${module.mechlib_images_bucket.s3_bucket_arn}/images/*"
  }]
})

# Bad: Overly permissive
policy = jsonencode({
  Statement = [{
    Action   = "s3:*"
    Resource = "*"
  }]
})
```

---

#### 5. Regular Security Audits

```bash
# Check for public buckets
aws s3api list-buckets --query 'Buckets[*].Name' | \
  xargs -I {} aws s3api get-bucket-policy-status --bucket {}

# Check encryption status
aws s3api get-bucket-encryption --bucket mechlib-images-dev

# Review bucket policies
aws s3api get-bucket-policy --bucket mechlib-images-dev
```

---

## Cost Optimization

### Current Monthly Costs (Estimated)

**With lifecycle rules enabled:**

```
KMS Key:               $1.00/month (fixed)
──────────────────────────────────────────
S3 Storage (first 90 days):
  10GB STANDARD:       $0.23/month

S3 Storage (90-365 days):
  10GB STANDARD_IA:    $0.125/month (46% cheaper)

S3 Storage (365+ days):
  10GB GLACIER_IR:     $0.04/month (83% cheaper)
──────────────────────────────────────────
S3 Requests:           ~$0.01/month (typical usage)
KMS API Calls:         ~$0.00 (S3 Bucket Keys enabled)
──────────────────────────────────────────
Total (Year 1):        ~$1.25/month
Total (After Year 1):  ~$1.05/month
```

**Without lifecycle rules:**

```
KMS Key:               $1.00/month
S3 Storage:
  10GB STANDARD:       $0.23/month
  100GB STANDARD:      $2.30/month
──────────────────────────────────────────
Total (10GB):          ~$1.24/month
Total (100GB):         ~$3.31/month
```

### Cost Optimization Strategies

#### 1. Use Lifecycle Rules (Already Configured)

Your current configuration automatically transitions data:
- Day 0-90: STANDARD ($0.023/GB)
- Day 90-365: STANDARD_IA ($0.0125/GB)
- Day 365+: GLACIER_IR ($0.004/GB)

**Savings: ~46% after 90 days, ~83% after 1 year**

---

#### 2. Enable S3 Bucket Keys (Already Enabled)

```hcl
bucket_key_enabled = true
```

**Reduces KMS costs by 99%:**
- Without: $0.03 per 10,000 KMS requests
- With: One-time bucket key generation, then free

**Savings: ~$0.30/month for 100,000 objects**

---

#### 3. Clean Up Incomplete Uploads (Already Configured)

```hcl
abort_incomplete_multipart_upload_days = 7
```

Automatically removes failed uploads after 7 days.

**Savings: Prevents paying for incomplete upload parts**

---

#### 4. Consider Intelligent Tiering

For unpredictable access patterns:

```hcl
lifecycle_rule = [{
  id      = "intelligent-tiering"
  enabled = true

  filter = {
    prefix = ""
  }

  transition = [{
    days          = 0
    storage_class = "INTELLIGENT_TIERING"
  }]
}]
```

**How it works:**
- Monitors access patterns automatically
- Moves objects between access tiers
- No retrieval fees
- Small monthly monitoring fee ($0.0025 per 1,000 objects)

---

#### 5. Set Budget Alerts

```bash
# Create budget alert
aws budgets create-budget \
  --account-id 123456789012 \
  --budget file://budget.json \
  --notifications-with-subscribers file://notifications.json
```

**budget.json:**
```json
{
  "BudgetName": "mechlib-monthly-budget",
  "BudgetLimit": {
    "Amount": "5",
    "Unit": "USD"
  },
  "TimeUnit": "MONTHLY",
  "BudgetType": "COST"
}
```

---

### Cost Monitoring Commands

```bash
# View current month costs
aws ce get-cost-and-usage \
  --time-period Start=$(date +%Y-%m-01),End=$(date +%Y-%m-%d) \
  --granularity MONTHLY \
  --metrics BlendedCost \
  --group-by Type=SERVICE

# S3 storage metrics
aws cloudwatch get-metric-statistics \
  --namespace AWS/S3 \
  --metric-name BucketSizeBytes \
  --dimensions Name=BucketName,Value=mechlib-images-dev Name=StorageType,Value=StandardStorage \
  --start-time $(date -u -d '7 days ago' +%Y-%m-%dT%H:%M:%S) \
  --end-time $(date -u +%Y-%m-%dT%H:%M:%S) \
  --period 86400 \
  --statistics Average

# Number of objects
aws cloudwatch get-metric-statistics \
  --namespace AWS/S3 \
  --metric-name NumberOfObjects \
  --dimensions Name=BucketName,Value=mechlib-images-dev Name=StorageType,Value=AllStorageTypes \
  --start-time $(date -u -d '7 days ago' +%Y-%m-%dT%H:%M:%S) \
  --end-time $(date -u +%Y-%m-%dT%H:%M:%S) \
  --period 86400 \
  --statistics Average
```

---

## Troubleshooting

### Error: "Bucket name already exists"

**Problem:** S3 bucket names are globally unique across ALL AWS accounts.

**Solution:** Change `bucket_name` in `terraform.tfvars`:

```hcl
bucket_name = "mechlib-images-yourname-xyz789"
```

Then run:
```bash
terraform apply
```

---

### Error: "Access Denied"

**Problem:** IAM user lacks necessary permissions.

**Solution:**

1. Check current identity:
   ```bash
   aws sts get-caller-identity
   ```

2. Verify required permissions in AWS Console:
   - IAM → Users → [your user] → Permissions
   - Should have: S3FullAccess, KMSPowerUser, IAMFullAccess (if creating roles)

3. Test specific permissions:
   ```bash
   # Test S3 access
   aws s3 ls

   # Test KMS access
   aws kms list-keys
   ```

---

### Error: "InvalidBucketName"

**Problem:** Bucket name doesn't meet AWS requirements.

**Requirements:**
- 3-63 characters
- Lowercase letters, numbers, hyphens only
- Cannot start/end with hyphen
- Cannot contain consecutive periods
- Cannot be formatted as IP address (e.g., 192.168.1.1)

**Solution:**
```hcl
# Bad
bucket_name = "MechLib-Images"  # Uppercase not allowed
bucket_name = "mechlib..images" # Consecutive periods not allowed
bucket_name = "-mechlib"        # Cannot start with hyphen

# Good
bucket_name = "mechlib-images-dev"
bucket_name = "mechlib-kb-2024"
```

---

### Error: "Bucket not empty" (on destroy)

**Problem:** Terraform can't delete bucket with objects inside (unless `force_destroy = true`).

**Solution 1 - Empty bucket first:**
```bash
aws s3 rm s3://mechlib-images-dev --recursive
terraform destroy
```

**Solution 2 - Enable force_destroy (dev only):**

Already configured for `dev` environment:
```hcl
force_destroy = var.environment == "dev" ? true : false
```

---

### Error: "The security token included in the request is invalid"

**Problem:** AWS credentials are incorrect or expired.

**Solution:**

1. Reconfigure AWS CLI:
   ```bash
   aws configure
   ```

2. Check credentials file:
   ```bash
   cat ~/.aws/credentials
   ```

3. Verify with AWS:
   ```bash
   aws sts get-caller-identity
   ```

---

### Error: "State locked"

**Problem:** Previous `terraform apply` was interrupted.

**Solution:**

1. Check if another process is running:
   ```bash
   ps aux | grep terraform
   ```

2. If safe, force unlock:
   ```bash
   terraform force-unlock <LOCK_ID>
   ```

   Lock ID shown in error message.

---

### Error: "No valid credential sources found"

**Problem:** AWS credentials not configured.

**Solution:**

```bash
# Configure credentials
aws configure

# Or set environment variables
export AWS_ACCESS_KEY_ID="your-access-key"
export AWS_SECRET_ACCESS_KEY="your-secret-key"
export AWS_DEFAULT_REGION="us-east-1"

# Verify
aws sts get-caller-identity
```

---

### Terraform Output Missing

**Problem:** Can't see outputs after apply.

**Solution:**

```bash
# View all outputs
terraform output

# Refresh state
terraform refresh
terraform output

# View specific output
terraform output bucket_name
```

---

### Module Download Fails

**Problem:** Can't download S3 bucket module.

**Solution:**

1. Check internet connection
2. Clear module cache:
   ```bash
   rm -rf .terraform/modules/
   terraform init
   ```

3. Use specific version:
   ```hcl
   module "mechlib_images_bucket" {
     source  = "terraform-aws-modules/s3-bucket/aws"
     version = "4.1.0"  # Specific version
   }
   ```

---

## Integration with Python Application

After deploying infrastructure, integrate S3 with your Python application.

### Step 1: Install boto3

```bash
cd /home/brandonlau/Documents/mechlib/
uv add boto3
```

### Step 2: Update .env File

```bash
# Get bucket name from Terraform
cd terraform/
terraform output -raw bucket_name

# Add to .env
cd ..
echo "AWS_S3_BUCKET=<bucket-name-from-above>" >> .env
echo "AWS_REGION=us-east-1" >> .env
```

Your `.env` should now have:
```
# AWS S3 Configuration
AWS_S3_BUCKET=mechlib-images-dev-xyz
AWS_REGION=us-east-1
```

### Step 3: Create S3 Upload Module

Create `src/s3_uploader.py`:

```python
import os
import logging
from pathlib import Path
from typing import Optional
import boto3
from botocore.exceptions import ClientError

logger = logging.getLogger(__name__)


class S3_StoreManager:
    """Handle S3 uploads for mechlib images."""

    def __init__(self):
        self.bucket_name = os.getenv('AWS_S3_BUCKET')
        self.region = os.getenv('AWS_REGION', 'us-east-1')

        if not self.bucket_name:
            raise ValueError("AWS_S3_BUCKET not set in environment")

        self.s3_client = boto3.client('s3', region_name=self.region)

    def upload_image(self, local_path: Path, s3_key: Optional[str] = None) -> str:
        """
        Upload image to S3.

        Args:
            local_path: Path to local image file
            s3_key: S3 object key (default: filename)

        Returns:
            S3 URI (s3://bucket/key)

        Raises:
            ClientError: If upload fails
        """
        if not local_path.exists():
            raise FileNotFoundError(f"File not found: {local_path}")

        # Use filename as key if not specified
        if s3_key is None:
            s3_key = local_path.name

        try:
            self.s3_client.upload_file(
                str(local_path),
                self.bucket_name,
                s3_key,
                ExtraArgs={
                    'ServerSideEncryption': 'aws:kms'
                }
            )

            s3_uri = f"s3://{self.bucket_name}/{s3_key}"
            logger.info(f"Uploaded {local_path.name} to {s3_uri}")
            return s3_uri

        except ClientError as e:
            logger.error(f"Failed to upload {local_path}: {e}")
            raise

    def download_image(self, s3_key: str, local_path: Path) -> None:
        """
        Download image from S3.

        Args:
            s3_key: S3 object key
            local_path: Where to save downloaded file

        Raises:
            ClientError: If download fails
        """
        try:
            self.s3_client.download_file(
                self.bucket_name,
                s3_key,
                str(local_path)
            )
            logger.info(f"Downloaded {s3_key} to {local_path}")

        except ClientError as e:
            logger.error(f"Failed to download {s3_key}: {e}")
            raise

    def generate_presigned_url(self, s3_key: str, expiration: int = 3600) -> str:
        """
        Generate presigned URL for temporary access.

        Args:
            s3_key: S3 object key
            expiration: URL validity in seconds (default: 1 hour)

        Returns:
            Presigned URL
        """
        try:
            url = self.s3_client.generate_presigned_url(
                'get_object',
                Params={
                    'Bucket': self.bucket_name,
                    'Key': s3_key
                },
                ExpiresIn=expiration
            )
            return url

        except ClientError as e:
            logger.error(f"Failed to generate presigned URL: {e}")
            raise

    def delete_image(self, s3_key: str) -> None:
        """
        Delete image from S3.

        Args:
            s3_key: S3 object key

        Raises:
            ClientError: If deletion fails
        """
        try:
            self.s3_client.delete_object(
                Bucket=self.bucket_name,
                Key=s3_key
            )
            logger.info(f"Deleted {s3_key}")

        except ClientError as e:
            logger.error(f"Failed to delete {s3_key}: {e}")
            raise
```

### Step 4: Update ImageProcessor

Modify `src/img_processor.py` to store S3 URLs:

```python
from pathlib import Path
from .s3_uploader import S3_StoreManager

class ImageProcessor:
    def __init__(self):
        # ... existing init ...
        self.s3_uploader = S3_StoreManager()

    def process_and_upload(self, image: Path, metadata: dict) -> str:
        """
        Add metadata to image and upload to S3.

        Args:
            image: Path to image
            metadata: Metadata dict (description, brand, etc.)

        Returns:
            S3 URI
        """
        # Add metadata
        if not self.add_metadata(image, metadata):
            raise ValueError(f"Failed to add metadata to {image}")

        # Upload to S3
        s3_key = f"keyboards/{image.name}"
        s3_uri = self.s3_uploader.upload_image(image, s3_key)

        # Store S3 URI in image metadata
        self.exif_tool.execute(
            b"-config", str(self.config_path),
            b"-XMP-mechlib:S3URI=" + s3_uri.encode(),
            b"-overwrite_original",
            str(image).encode()
        )

        return s3_uri
```

### Step 5: Test Integration

```python
# test_s3.py
from pathlib import Path
from backend.src.mechlib.s3_store import S3_StoreManager


def test_upload():
    uploader = S3_StoreManager()

    test_image = Path("../test/coverphoto.png")
    s3_uri = uploader.upload_image(test_image)

    print(f"✅ Uploaded: {s3_uri}")

    # Generate presigned URL
    s3_key = test_image.name
    url = uploader.generate_presigned_url(s3_key)
    print(f"🔗 Access URL (valid 1 hour): {url}")


if __name__ == "__main__":
    test_upload()
```

Run test:
```bash
python test_s3.py
```

---

## Next Steps

### Immediate Actions

1. ✅ **Deploy infrastructure**
   ```bash
   cd terraform/
   terraform apply
   ```

2. ✅ **Update .env file**
   ```bash
   terraform output -raw bucket_name
   # Add to .env as AWS_S3_BUCKET
   ```

3. ✅ **Test S3 access**
   ```bash
   aws s3 ls s3://$(terraform output -raw bucket_name)/
   ```

### Development Tasks

4. ⬜ **Add boto3 dependency**
   ```bash
   uv add boto3
   ```

5. ⬜ **Create S3 uploader module**
   - Copy code from Integration section above
   - Create `src/s3_uploader.py`

6. ⬜ **Update ImageProcessor**
   - Add S3 upload to workflow
   - Store S3 URIs in XMP metadata

7. ⬜ **Update vector storage**
   - Store S3 URIs instead of local paths
   - Update retrieval to use presigned URLs

### Optional Enhancements

8. ⬜ **Set up CORS** (if building web UI)
   ```hcl
   enable_cors = true
   cors_allowed_origins = ["https://your-app.com"]
   ```

9. ⬜ **Enable CloudTrail logging**
   - Track all S3 API calls
   - Audit access patterns

10. ⬜ **Create IAM role** (if deploying to EC2/Lambda)
    ```hcl
    create_app_role = true
    ```

11. ⬜ **Set up cost monitoring**
    - AWS Budget alerts
    - CloudWatch cost metrics

---

## Additional Resources

### Official Documentation

- **AWS S3 Documentation:** https://docs.aws.amazon.com/s3/
- **Terraform AWS Provider:** https://registry.terraform.io/providers/hashicorp/aws/latest/docs
- **S3 Bucket Module:** https://registry.terraform.io/modules/terraform-aws-modules/s3-bucket/aws/latest
- **Boto3 S3 Documentation:** https://boto3.amazonaws.com/v1/documentation/api/latest/reference/services/s3.html

### Project Documentation

- **AWS Setup Guide:** [aws_setup.md](aws_setup.md)
- **Main README:** [README.md](../README.md)
- **CLAUDE.md:** [CLAUDE.md](../CLAUDE.md)

### Cost Calculators

- **AWS Pricing Calculator:** https://calculator.aws/
- **S3 Pricing:** https://aws.amazon.com/s3/pricing/
- **KMS Pricing:** https://aws.amazon.com/kms/pricing/

### Terraform Learning

- **Terraform Tutorial:** https://learn.hashicorp.com/terraform
- **AWS Provider Tutorial:** https://learn.hashicorp.com/collections/terraform/aws-get-started
- **Module Development:** https://learn.hashicorp.com/collections/terraform/modules

---

## Configuration Variables Reference

### Required Variables

| Variable | Type | Description | Example |
|----------|------|-------------|---------|
| `bucket_name` | string | Globally unique S3 bucket name | `"mechlib-images-dev-xyz"` |

### Optional Variables

| Variable | Type | Default | Description |
|----------|------|---------|-------------|
| `aws_region` | string | `"us-east-1"` | AWS region for resources |
| `environment` | string | `"dev"` | Environment name (dev/staging/prod) |
| `enable_versioning` | bool | `true` | Keep old versions of objects |
| `enable_lifecycle_rules` | bool | `true` | Auto-transition to cheaper storage |
| `enable_cors` | bool | `false` | Allow web browser access |
| `cors_allowed_origins` | list(string) | `[]` | Allowed CORS origins |
| `create_app_role` | bool | `false` | Create IAM role for EC2/Lambda |

### Outputs

| Output | Description | Usage |
|--------|-------------|-------|
| `bucket_name` | S3 bucket name | Add to `.env` as `AWS_S3_BUCKET` |
| `bucket_arn` | Bucket ARN | Use in IAM policies |
| `bucket_region` | Bucket region | Application configuration |
| `kms_key_id` | KMS key ID | Reference in other resources |
| `kms_key_arn` | KMS key ARN | Use in policies |
| `app_role_arn` | IAM role ARN (if created) | Attach to EC2/Lambda |
| `configuration_summary` | Human-readable config overview | Quick reference |

---

**Document Version:** 2.0
**Last Updated:** 2025-11-28
**Terraform Version:** 1.0+
**AWS Provider Version:** 6.0+
**S3 Module Version:** 4.0+
