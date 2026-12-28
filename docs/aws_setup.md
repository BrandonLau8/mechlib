# AWS Setup Guide for mechlib

Complete guide for setting up AWS infrastructure for the mechlib project.

## 🎯 Overview

This guide covers the **one-time AWS Console setup** required before running Terraform. Terraform will handle creating the actual infrastructure (S3 bucket, KMS key, etc.).

**What YOU do manually:**
- Create AWS account
- Create IAM user with permissions
- Configure AWS CLI credentials

**What TERRAFORM does automatically:**
- S3 bucket creation
- KMS encryption key
- Bucket policies and configurations
- Lifecycle rules
- Everything else!

---

## Step 1: AWS Account Setup

### If You Don't Have an AWS Account

1. **Go to:** https://aws.amazon.com/
2. **Click:** "Create an AWS Account"
3. **Provide:**
   - Email address
   - Account name (e.g., "mechlib-dev")
   - Credit card (required, but you'll use free tier)
4. **Verify:** Phone number and email

### Free Tier Benefits (First 12 Months)

- **S3 Storage:** 5 GB free
- **S3 Requests:** 20,000 GET, 2,000 PUT requests/month
- **Data Transfer:** 15 GB/month out to internet

**Expected Cost:** ~$1/month (just the KMS key)

---

## Step 2: Create IAM User for Terraform

**Why:** Never use root account credentials. Create a dedicated user for Terraform operations.

### Create the User

1. **Navigate to IAM Console:** https://console.aws.amazon.com/iam/
2. **Click:** Users → Create user
3. **User details:**
   - User name: `terraform-mechlib`
   - ✅ Provide user access to the AWS Management Console (optional)
   - ✅ I want to create an IAM user
4. **Click:** Next

### Set Permissions

You have two options:

#### Option 1: Quick Start (Recommended for Testing)

Attach existing AWS managed policies:

1. **Select:** "Attach policies directly"
2. **Search and select:**
   - ✅ `AmazonS3FullAccess` - S3 bucket operations
   - ✅ `IAMFullAccess` - IAM role creation (if `create_app_role = true`)
   - ✅ `AWSKeyManagementServicePowerUser` - KMS key management
3. **Click:** Next → Create user

#### Option 2: Least Privilege (Recommended for Production)

Create a custom policy with minimal required permissions:

1. **Click:** "Create policy"
2. **Switch to:** JSON tab
3. **Paste this policy:**

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "S3Permissions",
      "Effect": "Allow",
      "Action": [
        "s3:*"
      ],
      "Resource": "*"
    },
    {
      "Sid": "KMSPermissions",
      "Effect": "Allow",
      "Action": [
        "kms:Create*",
        "kms:Describe*",
        "kms:Enable*",
        "kms:List*",
        "kms:Put*",
        "kms:Update*",
        "kms:Revoke*",
        "kms:Disable*",
        "kms:Get*",
        "kms:Delete*",
        "kms:ScheduleKeyDeletion",
        "kms:CancelKeyDeletion",
        "kms:TagResource",
        "kms:UntagResource"
      ],
      "Resource": "*"
    },
    {
      "Sid": "IAMPermissions",
      "Effect": "Allow",
      "Action": [
        "iam:CreateRole",
        "iam:GetRole",
        "iam:ListRolePolicies",
        "iam:ListAttachedRolePolicies",
        "iam:ListInstanceProfilesForRole",
        "iam:DeleteRole",
        "iam:PutRolePolicy",
        "iam:GetRolePolicy",
        "iam:DeleteRolePolicy",
        "iam:TagRole",
        "iam:UntagRole"
      ],
      "Resource": "*"
    }
  ]
}
```

4. **Click:** Next: Tags (skip) → Next: Review
5. **Policy name:** `terraform-mechlib-policy`
6. **Description:** "Terraform permissions for mechlib S3 infrastructure"
7. **Click:** Create policy
8. **Go back** to user creation and attach the custom policy

---

## Step 3: Get Access Keys

After creating the user, you need programmatic access credentials:

1. **Navigate to:** IAM → Users → `terraform-mechlib`
2. **Security credentials tab**
3. **Scroll to:** Access keys → Create access key
4. **Use case:** Select "Command Line Interface (CLI)"
5. **Confirmation:** ✅ I understand the above recommendation...
6. **Click:** Next → Create access key

### Save Your Credentials

You'll see:
- **Access Key ID:** `AKIAIOSFODNN7EXAMPLE`
- **Secret Access Key:** `wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY`

**⚠️ CRITICAL:**
- **Download the CSV** or copy both values immediately
- You **cannot view the secret access key again** after leaving this page
- Treat these like passwords - never commit to git!
- Store securely (password manager recommended)

---

## Step 4: Install and Configure AWS CLI

### Install AWS CLI

**Check if already installed:**
```bash
aws --version
```

**If not installed:**

#### Linux (Your System):
```bash
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
unzip awscliv2.zip
sudo ./aws/install

# Verify installation
aws --version
# Expected: aws-cli/2.x.x Python/3.x.x Linux/...
```

#### macOS:
```bash
curl "https://awscli.amazonaws.com/AWSCLIV2.pkg" -o "AWSCLIV2.pkg"
sudo installer -pkg AWSCLIV2.pkg -target /
```

#### Windows:
Download and run: https://awscli.amazonaws.com/AWSCLIV2.msi

### Configure AWS Credentials

```bash
aws configure
```

**Enter when prompted:**
```
AWS Access Key ID [None]: AKIAIOSFODNN7EXAMPLE
AWS Secret Access Key [None]: wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY
Default region name [None]: us-east-1
Default output format [None]: json
```

**This creates:**
- `~/.aws/credentials` - Your access keys
- `~/.aws/config` - Region and output preferences

### Verify Configuration

```bash
aws sts get-caller-identity
```

**Expected output:**
```json
{
    "UserId": "AIDACKCEVSQ6C2EXAMPLE",
    "Account": "123456789012",
    "Arn": "arn:aws:iam::123456789012:user/terraform-mechlib"
}
```

**If you see your account number and user ARN, you're good to go!**

---

## Step 5: Enable Cost Monitoring (Recommended)

Prevent surprise bills by setting up alerts.

### Option 1: Zero Spend Budget (Strictest)

1. **Go to:** [AWS Budgets](https://console.aws.amazon.com/billing/home#/budgets)
2. **Click:** Create budget
3. **Template:** Select "Zero spend budget"
4. **Budget name:** `mechlib-free-tier-alert`
5. **Email recipients:** your-email@example.com
6. **Click:** Create budget

**You'll get an email if any charges occur (even $0.01)**

### Option 2: Custom Budget

1. **Create budget** → Use a template → Monthly cost budget
2. **Budget name:** `mechlib-monthly-budget`
3. **Budgeted amount:** `$5.00` (or your preferred limit)
4. **Email:** your-email@example.com
5. **Alert threshold:** 80% of budgeted amount
6. **Create budget**

### Option 3: Free Tier Alerts

1. **Go to:** [Billing Preferences](https://console.aws.amazon.com/billing/home#/preferences)
2. **Enable:**
   - ✅ Receive Free Tier Usage Alerts
   - ✅ Receive Billing Alerts
3. **Email:** your-email@example.com
4. **Save preferences**

---

## Step 6: Optional - Create Multiple Environments

If you want separate dev/staging/prod environments:

### Create Additional IAM Users

```
terraform-mechlib-dev     → Development environment
terraform-mechlib-staging → Staging environment
terraform-mechlib-prod    → Production environment
```

### Or Use Named Profiles

```bash
# Configure dev profile
aws configure --profile mechlib-dev

# Configure prod profile
aws configure --profile mechlib-prod

# Use specific profile with Terraform
export AWS_PROFILE=mechlib-dev
terraform apply
```

---

## 🚫 What NOT to Create Manually

**Do NOT create these in the AWS Console** - Terraform will create them:

- ❌ S3 Bucket
- ❌ KMS Encryption Key
- ❌ KMS Key Alias
- ❌ Bucket Policies
- ❌ Lifecycle Rules
- ❌ Versioning Configuration
- ❌ CORS Settings
- ❌ Public Access Blocks
- ❌ IAM Roles (for application access)

**If you create these manually, Terraform will fail or conflict!**

---

## 📋 Pre-Deployment Checklist

Before running `terraform apply`, verify:

- [ ] AWS account created and verified
- [ ] IAM user `terraform-mechlib` created
- [ ] IAM user has proper permissions (S3, KMS, IAM)
- [ ] Access keys downloaded and saved securely
- [ ] AWS CLI installed (`aws --version` works)
- [ ] AWS CLI configured (`aws configure` completed)
- [ ] Credentials verified (`aws sts get-caller-identity` shows your account)
- [ ] Cost alerts enabled (optional but recommended)
- [ ] Created `terraform/terraform.tfvars` from example
- [ ] Changed bucket name to globally unique value
- [ ] Reviewed terraform configuration in `terraform.tf`

---

## 🚀 You're Ready to Deploy!

Now that AWS is set up, proceed with Terraform deployment:

```bash
# Navigate to terraform directory
cd /home/brandonlau/Documents/mechlib/terraform/

# Copy example variables
cp dev.tfvars.example dev.tfvars

# Edit variables (IMPORTANT: change bucket name!)
nano dev.tfvars

# Initialize Terraform
terraform init

# Preview changes
terraform plan

# Deploy infrastructure
terraform apply
```

See [README.md](../README.md) for detailed Terraform deployment instructions.

---

## 💰 Cost Monitoring

### View Current Costs

**AWS Console:**
1. **Go to:** [Billing Dashboard](https://console.aws.amazon.com/billing/home)
2. **Check:** Bills → Month-to-date charges by service

**AWS CLI:**
```bash
# Get current month costs
aws ce get-cost-and-usage \
  --time-period Start=$(date +%Y-%m-01),End=$(date +%Y-%m-%d) \
  --granularity MONTHLY \
  --metrics BlendedCost \
  --group-by Type=SERVICE
```

### Expected Monthly Costs

```
AWS Key Management Service: $1.00/month (KMS key)
Amazon S3 (first 5GB):      $0.00 (free tier)
S3 Requests:                $0.00 (free tier up to 20K GET)
Data Transfer:              $0.00 (free tier up to 15GB)
─────────────────────────────────────────────
Total:                      ~$1.00/month
```

**After free tier expires (12 months):**
```
KMS Key:         $1.00/month
S3 Storage:      ~$0.23/month (10GB × $0.023/GB)
S3 Requests:     ~$0.01/month (typical usage)
─────────────────────────────────────────
Total:           ~$1.24/month
```

---

## 🆘 Troubleshooting

### Error: "Access Denied"

**Problem:** IAM user lacks necessary permissions

**Solution:**
1. Go to IAM Console → Users → `terraform-mechlib`
2. Permissions tab → Add permissions
3. Attach the missing policy (S3FullAccess, KMSPowerUser, or custom policy)

**Verify permissions:**
```bash
# Should return your user info without errors
aws sts get-caller-identity

# Test S3 access
aws s3 ls

# Test KMS access
aws kms list-keys
```

### Error: "Bucket name already exists"

**Problem:** S3 bucket names are globally unique across ALL AWS accounts

**Solution:**
Edit `terraform/terraform.tfvars`:
```hcl
bucket_name = "mechlib-images-yourname-xyz123"  # Add random suffix
```

### Error: "The security token included in the request is invalid"

**Problem:** Access keys are incorrect or expired

**Solution:**
```bash
# Reconfigure AWS CLI
aws configure

# Or check current credentials
cat ~/.aws/credentials

# Verify
aws sts get-caller-identity
```

### Error: "Region not authorized to perform this operation"

**Problem:** AWS region mismatch

**Solution:**
```bash
# Check AWS CLI region
aws configure get region

# Should match terraform var.aws_region (default: us-east-1)

# Change if needed
aws configure set region us-east-1
```

### Error: "Credentials could not be found"

**Problem:** AWS CLI not configured

**Solution:**
```bash
aws configure
# Enter your access key ID and secret access key
```

### Access Keys Compromised

**If you accidentally commit keys to git:**

1. **Immediately revoke in AWS Console:**
   - IAM → Users → `terraform-mechlib` → Security credentials
   - Find the access key → Actions → Deactivate → Delete

2. **Create new access keys:**
   - Create access key → Download new credentials
   - Reconfigure AWS CLI: `aws configure`

3. **Check for unauthorized usage:**
   - CloudTrail → Event history
   - Look for unexpected API calls

---

## 📚 Useful AWS Console Links

| Resource | Direct Link |
|----------|-------------|
| **IAM Users** | https://console.aws.amazon.com/iam/home#/users |
| **S3 Buckets** | https://s3.console.aws.amazon.com/s3/buckets |
| **KMS Keys** | https://console.aws.amazon.com/kms/home |
| **Billing Dashboard** | https://console.aws.amazon.com/billing/home |
| **Cost Explorer** | https://console.aws.amazon.com/cost-management/home |
| **Budgets** | https://console.aws.amazon.com/billing/home#/budgets |
| **Free Tier** | https://console.aws.amazon.com/billing/home#/freetier |
| **CloudTrail** | https://console.aws.amazon.com/cloudtrail/home |

---

## 🔒 Security Best Practices

### Credential Management

1. **Never commit credentials to git**
   - Add `~/.aws/credentials` to global gitignore
   - Use environment variables for CI/CD
   - Consider AWS Secrets Manager for production

2. **Rotate access keys regularly**
   - Every 90 days recommended
   - Create new key before deleting old one
   - Test new key before deleting old key

3. **Use MFA (Multi-Factor Authentication)**
   - Enable on root account (required!)
   - Enable on IAM users with console access
   - Consider MFA for API access in production

### IAM Best Practices

1. **Never use root account for day-to-day operations**
   - Only for account-level tasks
   - Enable MFA on root account
   - Lock away root credentials

2. **Follow least privilege principle**
   - Only grant permissions actually needed
   - Use custom policies instead of `*FullAccess` in production
   - Review and audit permissions regularly

3. **Use IAM roles for EC2/Lambda**
   - Don't hardcode credentials in application code
   - Use instance profiles or execution roles
   - Easier to rotate and manage

### Monitoring

1. **Enable CloudTrail**
   - Logs all API calls
   - Helps detect unauthorized access
   - Required for compliance

2. **Set up billing alerts**
   - Catch unexpected charges early
   - Monitor free tier usage
   - Review monthly bills

3. **Regular security audits**
   - Review IAM users and permissions
   - Check for unused access keys
   - Verify MFA is enabled

---

## 🎓 Next Steps

After completing AWS setup:

1. ✅ **Deploy infrastructure** - See [README.md](../README.md)
2. ✅ **Test S3 upload** - Upload a test image
3. ✅ **Update .env file** - Add bucket name from Terraform output
4. ✅ **Integrate with Python** - Add boto3 and create S3 uploader
5. ✅ **Update ImageProcessor** - Store S3 URLs in metadata

---

## 📖 Additional Resources

- **AWS Free Tier:** https://aws.amazon.com/free/
- **AWS CLI Documentation:** https://docs.aws.amazon.com/cli/
- **IAM Best Practices:** https://docs.aws.amazon.com/IAM/latest/UserGuide/best-practices.html
- **S3 Pricing:** https://aws.amazon.com/s3/pricing/
- **KMS Pricing:** https://aws.amazon.com/kms/pricing/
- **Terraform AWS Provider:** https://registry.terraform.io/providers/hashicorp/aws/latest/docs

---

**Last Updated:** 2025-11-28
**Guide Version:** 1.0
**Tested with:** AWS CLI v2.x, Terraform v1.0+
