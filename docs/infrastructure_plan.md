# Mechlib Infrastructure Plan

> **Note**: This document describes the production deployment infrastructure for mechlib. For development setup and codebase architecture, see [`CLAUDE.md`](backend/CLAUDE.md).

## Executive Summary

This document outlines the complete infrastructure plan for the mechlib image metadata management system. The system will support multiple company users for uploading, tagging, and semantically searching product images (mechanical parts, prototypes, components) using vector embeddings.

**Key Decisions:**
- **Vector Database**: pgvector (PostgreSQL extension)
- **Hosting**: Self-hosted Docker on AWS EC2
- **Image Storage**: AWS S3 (mechlib-images)
- **Backup Storage**: AWS S3 (mechlib-backups)
- **Embeddings**: OpenAI text-embedding-3-small (1536 dimensions)
- **Multi-user Access**: pgbouncer connection pooling
- **Total Cost**: ~$23.50/month

---

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────┐
│                        AWS Cloud                             │
│                                                              │
│  ┌──────────────────┐        ┌─────────────────────┐        │
│  │  EC2 Instance    │        │  S3: mechlib-images │        │
│  │  (t3.small/med)  │───────▶│  - Product images   │        │
│  │                  │        │  - Presigned URLs   │        │
│  │  ┌────────────┐  │        └─────────────────────┘        │
│  │  │ pgbouncer  │◀─┼─── Multiple Company Users            │
│  │  │ (port 6432)│  │                                       │
│  │  └─────┬──────┘  │        ┌─────────────────────┐        │
│  │        │         │        │ S3: mechlib-backups │        │
│  │  ┌─────▼──────┐  │        │ - Daily backups     │        │
│  │  │ PostgreSQL │  │───────▶│ - Auto-lifecycle    │        │
│  │  │ + pgvector │  │ Backup │ - 90 day retention  │        │
│  │  │ (Docker)   │  │        └─────────────────────┘        │
│  │  └────────────┘  │                                       │
│  │                  │        ┌─────────────────────┐        │
│  │  Cron: 2AM daily│───────▶│   CloudWatch        │        │
│  │  pg_dump backup │        │   - Logs            │        │
│  └──────────────────┘        │   - Metrics         │        │
│                              │   - Alarms          │        │
│                              └─────────────────────┘        │
└─────────────────────────────────────────────────────────────┘

    ▲
    │
┌───┴────────────────────────────────────────┐
│  Your FastAPI Application                  │
│  - Image upload & metadata                 │
│  - Connects via pgbouncer (port 6432)      │
│  - User authentication                     │
│  - Semantic search                         │
└────────────────────────────────────────────┘
```

---

## Core Components

### 1. pgvector (Vector Database)

**What**: PostgreSQL extension that adds vector similarity search capabilities

**Why chosen**:
- ✅ Store vectors + metadata in same database (simpler architecture)
- ✅ Perfect for 1k-100k vectors (your scale)
- ✅ Multi-user/multi-tenant built into PostgreSQL
- ✅ Much cheaper than managed vector DBs ($0 vs $70/month Pinecone)
- ✅ Battle-tested database with proven reliability

**Configuration**:
- **Dimension**: 1536 (matches OpenAI text-embedding-3-small)
- **Index Type**: HNSW (Hierarchical Navigable Small World)
- **Distance Metric**: Cosine similarity

**Schema**:
```sql
CREATE EXTENSION vector;

CREATE TABLE images (
    id SERIAL PRIMARY KEY,
    filename TEXT NOT NULL,
    description TEXT,
    brand TEXT,
    materials TEXT[],
    mechanism TEXT,
    project TEXT,
    person TEXT,
    s3_uri TEXT NOT NULL,
    s3_url TEXT,
    embedding vector(1536),
    company_id INT,
    uploaded_by TEXT,
    created_at TIMESTAMP DEFAULT NOW()
);

CREATE INDEX ON images USING hnsw (embedding vector_cosine_ops);
```

---

### 2. pgbouncer (Connection Pooler)

**What**: Lightweight connection pooler for PostgreSQL

**Why needed**:
PostgreSQL connections are "heavy" - each connection uses ~10MB of RAM and database resources. With multiple company users, you could easily have 50-100 concurrent connections, which would overwhelm a small database server.

**How it works**:
```
Without pgbouncer:
User 1 ──────> Direct connection to Postgres (10 MB RAM)
User 2 ──────> Direct connection to Postgres (10 MB RAM)
User 3 ──────> Direct connection to Postgres (10 MB RAM)
...
User 100 ────> Direct connection to Postgres (10 MB RAM)
= 100 connections × 10 MB = 1000 MB (1 GB) just for connections!

With pgbouncer:
User 1 ─┐
User 2 ─┤
User 3 ─┼──> pgbouncer ──> 10-20 pooled connections ──> Postgres
...     │    (lightweight)     (reused efficiently)
User 100─┘
= Efficient resource usage, fast response times
```

**Configuration**:
- **Pool Mode**: Transaction (most efficient)
- **Max Client Connections**: 100 (how many users can connect)
- **Default Pool Size**: 20 (actual Postgres connections)
- **Port**: 6432 (users connect here, not directly to Postgres port 5432)

**When you need it**:
- < 5 concurrent users: Optional
- 5-50 concurrent users: Recommended
- \> 50 concurrent users: Essential

---

### 3. OpenAI Embeddings

**Model**: text-embedding-3-small

**Specifications**:
- **Dimensions**: 1536
- **Cost**: $0.020 per 1M tokens (~$0.002 per 100 images)
- **Quality**: Excellent semantic search (much better than open-source alternatives)

**Why text-embedding-3-small vs text-embedding-3-large**:
- **3-small (1536-dim)**: Good quality, fast, cost-effective - perfect for your use case
- **3-large (3072-dim)**: 2-5% better quality, 6.5× more expensive, 2× slower - overkill

**Alternative considered**:
- Ollama nomic-embed-text (768-dim): Free but keyword-focused, not truly semantic
- Google Gemini (768-dim): Good and free, but 1536-dim provides better nuance

---

## Infrastructure Components

### 1. AWS EC2 (Compute Server)

**What**: Virtual server in the cloud that runs your Docker containers

**Instance Type**: t3.small or t3.medium

| Type | vCPU | RAM | Cost/month | Use Case |
|------|------|-----|------------|----------|
| **t3.small** | 2 | 2 GB | $15 | Development, <10 users |
| **t3.medium** | 2 | 4 GB | $30 | Production, 10-50 users |

**What runs on it**:
- Ubuntu 22.04 LTS operating system
- Docker + docker-compose
- PostgreSQL container (with pgvector)
- pgbouncer container
- Backup cron jobs

**Access**:
- SSH (port 22): For administration
- PostgreSQL (port 5432): Blocked externally, only localhost
- pgbouncer (port 6432): Open to your office/app IPs only

---

### 2. SSH Key Pairs (EC2 Access)

**What**: Cryptographic keys that let you securely SSH into your EC2 instance without passwords

**Simple Analogy**:
```
Password Login (old way):          Key Pair Login (secure way):
┌─────────────────┐               ┌─────────────────────────┐
│ You: "Let me in"│               │ You: [presents key]     │
│ Server: "Pass?" │               │ Server: [checks match]  │
│ You: "hunter2"  │               │ Server: "Keys match!" ✓ │
│ Server: "OK!" ✓ │               └─────────────────────────┘
└─────────────────┘
```

**How it works**:
```
AWS creates TWO keys:
┌──────────────────────────────────────────┐
│ 1. PUBLIC KEY  → Stored on EC2 instance  │
│    /home/ubuntu/.ssh/authorized_keys     │
│                                          │
│ 2. PRIVATE KEY → You download ONCE       │
│    mechlib-key.pem (keep this safe!)    │
└──────────────────────────────────────────┘

When you SSH:
Your private key + Server's public key = Access granted ✓
```

**Key Pair Types Available**:

| Type | Key Size | Security | Speed | Compatibility | Recommended |
|------|----------|----------|-------|---------------|-------------|
| **ED25519** | 256-bit | ✅ Excellent | ✅ Fast | Modern (2014+) | ✅ **Yes** |
| **RSA** | 2048/4096-bit | Good | Slower | ✅ Universal | Use if must |

**Which to choose**: **ED25519** ✅

**Why ED25519**:
- ✅ More secure (256-bit = equivalent to RSA 3072-bit)
- ✅ Faster authentication
- ✅ Smaller key size (400 bytes vs 3KB)
- ✅ Modern cryptography standard
- ✅ Supported by Ubuntu 22.04, Fedora, all modern Linux
- ✅ Resistant to timing attacks

**When to use RSA instead**:
- ❌ Ancient SSH clients (pre-2014)
- ❌ Company policy requires it
- ❌ Windows XP or very old systems

**For mechlib**: Use ED25519 (modern, secure, fast)

---

#### Creating Your Key Pair

**Method 1: AWS Console** (Easiest for beginners)

1. Go to **EC2 Console** → **Key Pairs** (left sidebar, under "Network & Security")

2. Click **"Create key pair"**

3. Configure:
   ```
   Name: mechlib-key
   Key pair type: ED25519  ← Choose this
   Private key format: .pem (for OpenSSH)
   ```

4. Click **"Create key pair"**
   - Browser downloads `mechlib-key.pem`
   - ⚠️ **THIS IS YOUR ONLY CHANCE TO DOWNLOAD IT**
   - AWS does not store your private key

5. Secure the key:
   ```bash
   # Move to SSH directory
   mkdir -p ~/.ssh
   mv ~/Downloads/mechlib-key.pem ~/.ssh/

   # Set correct permissions (REQUIRED!)
   chmod 400 ~/.ssh/mechlib-key.pem

   # Verify
   ls -la ~/.ssh/mechlib-key.pem
   # Should show: -r-------- (read-only for you)
   ```

**Method 2: AWS CLI** (For automation)

```bash
# Create ED25519 key pair
aws ec2 create-key-pair \
    --key-name mechlib-key \
    --key-type ed25519 \
    --query 'KeyMaterial' \
    --output text > ~/.ssh/mechlib-key.pem

# Set permissions
chmod 400 ~/.ssh/mechlib-key.pem

# Verify it was created
aws ec2 describe-key-pairs --key-names mechlib-key
```

**Method 3: Terraform** (Infrastructure as Code - Recommended)

**IMPORTANT: How SSH Key Generation Works with Terraform**

Terraform **CANNOT and SHOULD NOT** generate SSH private keys for you. Here's the correct workflow:

**The Correct Workflow:**
```
Step 1: YOU generate SSH key pair locally (manual, one-time)
   ↓
   ssh-keygen creates:
   - ~/.ssh/mechlib-key (private key) ← stays on your machine
   - ~/.ssh/mechlib-key.pub (public key) ← will be uploaded

Step 2: Terraform reads the PUBLIC key and uploads to AWS (automated)
   ↓
   aws_key_pair resource uploads the .pub file

Step 3: EC2 instance uses the key pair (automated)
   ↓
   You SSH in with your private key
```

**Why Terraform can't generate private keys:**

If Terraform generated the private key using `tls_private_key` resource:
- ❌ Private key stored in `terraform.tfstate` file (INSECURE!)
- ❌ State often synced to S3/cloud (private key exposed)
- ❌ State shared with team (everyone has your private key)
- ❌ State may be in version control (security disaster)

**Your private SSH key should NEVER be in Terraform state!**

**✅ Recommended Terraform Configuration:**

```hcl
# Step 1: Generate key pair locally BEFORE running terraform
# Run this command on your machine:
# ssh-keygen -t ed25519 -f ~/.ssh/mechlib-key -C "mechlib-ec2"

# Step 2: Terraform uploads your PUBLIC key to AWS
resource "aws_key_pair" "mechlib" {
  key_name   = var.key_name  # "mechlib-key"
  public_key = file("~/.ssh/${var.key_name}.pub")  # Reads YOUR public key

  tags = {
    Name        = "mechlib-key-${var.environment}"
    Project     = "mechlib"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

# Step 3: EC2 references this key pair
resource "aws_instance" "mechlib" {
  key_name = aws_key_pair.mechlib.key_name  # Links to key pair above
  ...
}
```

**❌ DON'T Use This (Insecure):**

```hcl
# BAD - Don't do this!
resource "tls_private_key" "mechlib" {
  algorithm = "ED25519"
}

resource "aws_key_pair" "mechlib" {
  public_key = tls_private_key.mechlib.public_key_openssh
}

# This stores your private key in terraform.tfstate - VERY INSECURE!
```

**If You Already Created Key Pair in AWS Console:**

If you manually created "mechlib-key" in AWS Console and downloaded `mechlib-key.pem`:

**Option 1: Remove AWS key pair, use Terraform** (Recommended for IaC)
```bash
# 1. Delete the key pair in AWS Console (EC2 → Key Pairs → Delete)
# 2. Generate new key locally
ssh-keygen -t ed25519 -f ~/.ssh/mechlib-key -C "mechlib-ec2"
# 3. Keep the aws_key_pair resource in Terraform
# 4. Run terraform apply (uploads your new public key)
```

**Option 2: Keep AWS key pair, remove Terraform resource** (Simple approach)
```bash
# 1. Keep your mechlib-key.pem file from AWS
# 2. Remove the aws_key_pair resource from ec2.tf
# 3. Change ec2.tf to reference by name:
#    key_name = var.key_name  # Just the string "mechlib-key"
# 4. Terraform will use existing AWS key pair
```

**Summary:**
- ✅ YOU generate keys locally with `ssh-keygen`
- ✅ Terraform uploads PUBLIC key with `aws_key_pair` resource
- ✅ PRIVATE key stays on your machine (never in Terraform)
- ❌ Terraform does NOT generate private keys (security risk)

---

#### Understanding the .pem File from AWS

If you created a key pair in AWS Console and downloaded `mechlib-key.pem`:

**What you have:**
- `mechlib-key.pem` = **PRIVATE KEY** (the secret key for SSH authentication)
- AWS kept the public key in their system
- You can only download the private key ONCE (AWS doesn't store it)

**What you DON'T have:**
- The matching `.pub` file (public key)
- But you can extract it from the private key!

**Extract the public key from your .pem file:**

```bash
# Extract public key from the private .pem file
ssh-keygen -y -f ~/.ssh/mechlib-key.pem > ~/.ssh/mechlib-key.pub

# Now you have both:
ls -la ~/.ssh/mechlib-key*
# -r--------  1 user user  464 Dec 22 mechlib-key.pem  (private)
# -rw-r--r--  1 user user  103 Dec 22 mechlib-key.pub  (public)
```

**Optional: Rename for clarity:**

```bash
# Rename private key to be more explicit
mv ~/.ssh/mechlib-key.pem ~/.ssh/mechlib-key-private.pem

# Public key already has .pub extension (clear enough)
# Result:
# - mechlib-key-private.pem (private key)
# - mechlib-key.pub (public key)
```

**File identification guide:**

| File Extension | Type | Contents | Can Share? |
|----------------|------|----------|------------|
| `.pem` | Private key | `-----BEGIN PRIVATE KEY-----` | ❌ Never! |
| `.pub` | Public key | `ssh-ed25519 AAAA...` | ✅ Yes (safe to upload) |
| No extension | Private key | `-----BEGIN OPENSSH PRIVATE KEY-----` | ❌ Never! |

**Security reminder:**
- **PRIVATE key** (.pem or no extension): Keep secret, never share, never commit to Git
- **PUBLIC key** (.pub): Safe to share, upload to servers, commit to Git (if needed)

---

#### Using Your Key Pair

**Connect to EC2 instance**:

```bash
# Basic SSH command
ssh -i ~/.ssh/mechlib-key.pem ubuntu@<ec2-public-ip>

# Example
ssh -i ~/.ssh/mechlib-key.pem ubuntu@54.123.45.67

# First connection (only once):
The authenticity of host '54.123.45.67' can't be established.
ED25519 key fingerprint is SHA256:aBcD1234...
Are you sure you want to continue connecting (yes/no)? yes

# You're in!
ubuntu@ip-172-31-12-34:~$
```

**Simplify with SSH config** (optional):

```bash
# Add to ~/.ssh/config
cat >> ~/.ssh/config <<EOF
Host mechlib
    HostName 54.123.45.67
    User ubuntu
    IdentityFile ~/.ssh/mechlib-key.pem
    StrictHostKeyChecking no
EOF

# Now you can just do:
ssh mechlib  # Much easier!
```

---

#### Key Pair Security Best Practices

**1. Protect Your Private Key**

```bash
# ✅ REQUIRED: Restrict permissions
chmod 400 ~/.ssh/mechlib-key.pem

# SSH will reject keys with wrong permissions:
chmod 644 ~/.ssh/mechlib-key.pem  # ❌ Too open
ssh -i ~/.ssh/mechlib-key.pem ubuntu@...
# Error: Permissions 0644 for 'mechlib-key.pem' are too open.
```

**2. NEVER Share or Commit Private Keys**

```bash
# ❌ NEVER do this:
git add ~/.ssh/mechlib-key.pem           # Don't commit to Git!
scp mechlib-key.pem friend@server:/tmp   # Don't send to others!
cat mechlib-key.pem | mail team@...      # Don't email it!

# ✅ DO this instead:
# - Create separate key pairs for other users
# - Or use AWS Systems Manager Session Manager (no keys needed)
```

**3. Backup Securely**

```bash
# ✅ Good: Encrypted backup
cp ~/.ssh/mechlib-key.pem ~/Backups/
# Then encrypt your backup drive

# Or store in password manager:
# - 1Password
# - Bitwarden
# - KeePassXC

# ❌ Bad: Unencrypted cloud storage
cp ~/.ssh/mechlib-key.pem ~/Dropbox/  # Don't do this!
```

**4. Lost Your Private Key?**

If you lose `mechlib-key.pem`:
- ❌ You CANNOT download it again from AWS
- ❌ AWS does not store private keys
- ❌ You CANNOT recover it

**Recovery options**:

**Option 1: Create new key and add to instance** (complex)
```bash
# 1. Stop the instance
# 2. Detach the EBS volume
# 3. Attach volume to another instance (that you CAN access)
# 4. Mount volume
# 5. Add new public key to /home/ubuntu/.ssh/authorized_keys
# 6. Remount to original instance
```

**Option 2: Start over** (easier for development)
```bash
# For dev/test environments:
# 1. Create new key pair
# 2. Terminate old instance
# 3. Launch new instance with new key
# 4. Restore from backup (if needed)
```

**Prevention**:
- Keep backup of private key in encrypted storage
- Store in password manager
- Keep copy on encrypted USB drive

---

#### Common Errors & Solutions

**Error 1: Permissions too open**
```bash
Error: Permissions 0644 for 'mechlib-key.pem' are too open.

Cause: Key file has wrong permissions
Solution: chmod 400 ~/.ssh/mechlib-key.pem
```

**Error 2: Connection refused**
```bash
Error: ssh: connect to host 54.123.45.67 port 22: Connection refused

Causes:
- Wrong IP address
- Security group doesn't allow SSH (port 22)
- Instance not running
- Instance still booting

Solutions:
1. Verify instance is running in EC2 console
2. Check security group allows inbound port 22
3. Verify you're using public IP (not private IP)
4. Wait 1-2 minutes after launch for instance to boot
```

**Error 3: Permission denied (publickey)**
```bash
Error: Permission denied (publickey).

Causes:
- Wrong key file
- Wrong username (Ubuntu uses 'ubuntu', not 'ec2-user')
- Key not associated with instance
- Wrong IP address

Solutions:
1. Verify key: ssh -i ~/.ssh/mechlib-key.pem ubuntu@...
2. Check username: 'ubuntu' for Ubuntu, 'ec2-user' for Amazon Linux
3. Verify instance was launched with this key pair
4. Check you're using the right key file
```

**Error 4: Host key verification failed**
```bash
Error: WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!

Cause: Instance IP was reused or instance was rebuilt

Solution:
ssh-keygen -R 54.123.45.67  # Remove old fingerprint
# Then try SSH again
```

---

#### Key Pair Summary

**For Mechlib Project**:

```
Key Type: ED25519 ✅
Key Name: mechlib-key
Private Key: ~/.ssh/mechlib-key.pem
Permissions: 400 (read-only for owner)
Username: ubuntu (for Ubuntu 22.04)
SSH Command: ssh -i ~/.ssh/mechlib-key.pem ubuntu@<ec2-ip>
```

**Setup Checklist**:
- [ ] Create ED25519 key pair in AWS Console
- [ ] Download `mechlib-key.pem` (only chance!)
- [ ] Move to `~/.ssh/` directory
- [ ] Set permissions: `chmod 400 ~/.ssh/mechlib-key.pem`
- [ ] Create encrypted backup
- [ ] Test SSH connection after launching EC2
- [ ] (Optional) Add to `~/.ssh/config` for easy access

**Cost**: FREE (key pairs have no charge)

---

### 3. EBS Storage (Virtual Hard Drive)

**What**: Elastic Block Store - the "hard drive" attached to your EC2 instance

**Simple Analogy**:
```
Your Laptop:                   AWS EC2:
┌─────────────┐               ┌─────────────┐
│   Laptop    │               │ EC2 Instance│
│   (CPU)     │               │   (CPU)     │
│             │               │             │
│  ┌───────┐  │               │  ┌───────┐  │
│  │ SSD   │  │               │  │  EBS  │  │ ← Virtual hard drive
│  │500 GB │  │               │  │ 30 GB │  │
│  └───────┘  │               │  └───────┘  │
└─────────────┘               └─────────────┘
```

**What gets stored on EBS**:
```
EBS Volume (30 GB)
├── Ubuntu OS              (~5 GB)
├── Docker                 (~2 GB)
├── Your apps              (~1 GB)
└── Postgres database      (~10-20 GB)
    ├── Metadata
    ├── Embeddings (1536 dims × 4 bytes × num_images)
    └── Indexes
```

**Important**: Your images are NOT stored here - they're in S3!

**Type**: gp3 (General Purpose SSD)
- **Performance**: Good, balanced
- **Cost**: $0.08/GB/month
- **Your cost**: 30 GB × $0.08 = $2.40/month

**Size calculation for 5,000 images**:
```
Operating System:        ~5 GB
Docker:                  ~2 GB
Applications:            ~1 GB
Postgres database:
  - Metadata per image:  ~1-2 KB
  - Embedding per image: ~6 KB (1536 dims × 4 bytes)
  - 5,000 images:        ~40 MB
Growth buffer:           ~10 GB
Logs:                    ~2 GB
─────────────────────────────────
Recommended:             30 GB
```

**Can resize later**: Yes, easily expandable if needed (30 GB → 50 GB takes ~5 minutes)

---

#### EBS Configuration Guide

When launching your EC2 instance, you'll need to configure the EBS volume. Here's exactly what to choose:

**Volume Types Comparison**:

| Type | Name | Performance | Cost/GB | Use Case |
|------|------|-------------|---------|----------|
| **gp3** | General Purpose SSD | 3,000 IOPS baseline | $0.08 | ✅ **Recommended for mechlib** |
| gp2 | General Purpose SSD (legacy) | Scales with size | $0.10 | Older option, more expensive |
| io1/io2 | Provisioned IOPS SSD | Up to 64,000 IOPS | $0.125+ | Overkill (high-performance DBs) |
| st1 | Throughput Optimized HDD | Medium speed | $0.045 | Too slow for databases |
| sc1 | Cold HDD | Slow | $0.015 | Archives only |

**Recommended Configuration**:

```
Volume Type:     gp3 ✅
Size:            30 GB
IOPS:            3,000 (default - included free)
Throughput:      125 MB/s (default - included free)
Encryption:      Enabled (aws/ebs key)
Delete on Term:  Yes (dev) / No (prod)
```

**Why these settings**:

1. **gp3 over gp2**: 20% cheaper ($0.08 vs $0.10), same performance
2. **30 GB size**: Enough for OS + Docker + PostgreSQL + growth buffer
3. **3,000 IOPS**: Handles ~50 concurrent database queries/second
4. **125 MB/s throughput**: Sufficient for backups and normal operations
5. **Encryption enabled**: No cost, no performance penalty, better security
6. **Delete on termination**:
   - Dev: Yes (clean up automatically)
   - Prod: No (safety - can recover data if instance deleted)

**Detailed Settings Explanation**:

**IOPS (Input/Output Operations Per Second)**:
- Default 3,000 IOPS is included free with gp3
- Sufficient for PostgreSQL with moderate load
- Can increase to 16,000 IOPS for $0.005/IOPS/month (only if needed)
- Monitor performance before upgrading

**Throughput**:
- Default 125 MB/s is included free
- Handles database backups (~20-50 MB/s)
- Can increase to 1,000 MB/s for $0.04/MB/s/month (rarely needed)

**Encryption**:
- Uses AWS KMS (Key Management Service)
- Default key: `aws/ebs` (no extra cost)
- Transparent encryption (no performance impact)
- Protects data at rest

**Storage Needs by Scale**:

| Images | Database Size | Recommended EBS | Monthly Cost |
|--------|---------------|-----------------|--------------|
| 1-10k | ~100 MB | 30 GB | $2.40 |
| 10-50k | ~500 MB | 30 GB | $2.40 |
| 50-100k | ~1 GB | 50 GB | $4.00 |
| 100-500k | ~5 GB | 100 GB | $8.00 |

---

#### Step-by-Step: EC2 Storage Configuration

When launching EC2 in AWS Console:

**1. In "Configure storage" section, edit the root volume:**

```
┌────────────────────────────────────────┐
│ Volume 1 (Root volume)                 │
├────────────────────────────────────────┤
│ Device name:   /dev/sda1 (automatic)  │
│ Snapshot:      None                    │
│ Volume type:   [gp3 ▼]        ← Select │
│ Size (GiB):    [30]           ← Enter  │
│ IOPS:          [3000]         ← Keep   │
│ Throughput:    [125]          ← Keep   │
│ Encryption:    [☑] Encrypted  ← Check  │
│   KMS key:     (default) aws/ebs       │
│ Delete on      [☑] Yes (dev)           │
│ termination:   [☐] No (prod)           │
└────────────────────────────────────────┘
```

**2. Do NOT add additional volumes**
- ❌ Don't click "Add New Volume"
- Single root volume is sufficient
- Images go to S3, not EBS
- PostgreSQL data stays on root volume

**3. Terraform Configuration** (if using IaC):

```hcl
resource "aws_instance" "mechlib" {
  ami           = data.aws_ami.ubuntu.id
  instance_type = "t3.small"

  root_block_device {
    volume_type           = "gp3"
    volume_size           = 30
    iops                  = 3000
    throughput            = 125
    encrypted             = true
    delete_on_termination = var.environment == "dev" ? true : false

    tags = {
      Name = "mechlib-root-volume"
    }
  }
}
```

---

#### Resizing EBS Volumes

**When to resize**:

```bash
# SSH into instance
ssh -i ~/.ssh/mechlib-key.pem ubuntu@<ec2-ip>

# Check disk usage
df -h

# Output example:
Filesystem      Size  Used Avail Use% Mounted on
/dev/xvda1       30G   27G    3G  90%  /

# If Use% > 80%, time to resize
```

**How to resize (5 minutes, no downtime)**:

1. **In AWS Console**:
   - EC2 → Volumes → Select your volume
   - Actions → Modify Volume
   - Change size: 30 GB → 50 GB
   - Click "Modify"
   - Wait for "optimization" to complete (~5 min)

2. **In the instance** (expand filesystem):
   ```bash
   # Verify AWS recognized the new size
   lsblk
   # NAME    MAJ:MIN RM SIZE RO TYPE MOUNTPOINT
   # xvda    202:0    0  50G  0 disk
   # └─xvda1 202:1    0  30G  0 part /  ← Still shows old size

   # Grow the partition
   sudo growpart /dev/xvda 1

   # Resize the filesystem
   sudo resize2fs /dev/xvda1

   # Verify new size
   df -h
   # /dev/xvda1       50G   27G   23G  54%  /  ← Now shows 50G
   ```

**Cost impact**:
- 30 GB → 50 GB: $2.40/month → $4.00/month (+$1.60)
- No downtime required
- Immediate additional space

---

#### Common Storage Mistakes

**❌ Mistake 1: Choosing gp2 instead of gp3**
- gp2: $0.10/GB/month (20% more expensive)
- gp3: $0.08/GB/month (better value, same performance)

**❌ Mistake 2: Using default 8 GB**
- 8 GB fills up quickly with OS + Docker
- System crashes when disk full
- Always use 30 GB minimum

**❌ Mistake 3: Not enabling encryption**
- No performance penalty
- No extra cost
- Better security and compliance
- Always enable it

**❌ Mistake 4: Adding multiple volumes**
- Adds complexity (mounting, permissions)
- Not needed for single-instance setup
- Use single root volume

**❌ Mistake 5: Not monitoring disk usage**
- Disk full → PostgreSQL crashes
- Set up CloudWatch alarm for 80% usage (see Monitoring section)

**✅ Best Practice: Set CloudWatch Alarm**
```bash
aws cloudwatch put-metric-alarm \
    --alarm-name mechlib-disk-usage \
    --metric-name disk_used_percent \
    --namespace CWAgent \
    --statistic Average \
    --period 300 \
    --threshold 80 \
    --comparison-operator GreaterThanThreshold \
    --evaluation-periods 2
```

---

#### EBS Summary for Mechlib

**Quick Reference**:

```
Volume Type:    gp3 (General Purpose SSD)
Size:           30 GB (expandable to 50+ GB later)
IOPS:           3,000 (included free)
Throughput:     125 MB/s (included free)
Encryption:     Enabled (aws/ebs KMS key)
Delete on Term: Yes (dev), No (prod)
Cost:           $2.40/month
Performance:    ~50 concurrent DB queries/second
Resize:         5 minutes, no downtime
```

**Setup Checklist**:
- [ ] Select gp3 volume type
- [ ] Set size to 30 GB
- [ ] Leave IOPS at 3,000 (default)
- [ ] Leave throughput at 125 MB/s (default)
- [ ] Enable encryption
- [ ] Choose delete on termination based on environment
- [ ] Set up CloudWatch disk usage alarm (after launch)

---

### 4. AWS S3 (Object Storage)

**What**: Simple Storage Service - cloud file storage for your images and backups

**Two buckets**:

#### mechlib-images (Existing)
- **Purpose**: Store actual image files (JPG, PNG, WEBP)
- **Size**: ~100 GB currently
- **Access**: Presigned URLs (temporary, secure links)
- **Lifecycle**: Keep forever (or until manually deleted)
- **Cost**: $0.023/GB/month = $2.30/month for 100 GB

#### mechlib-backups (New)
- **Purpose**: Store daily database backups
- **Size**: ~50 GB (30 daily backups × 1.5 GB each)
- **Access**: Private only (admin access)
- **Lifecycle**:
  - Day 1-30: STANDARD_IA storage ($0.0125/GB)
  - Day 30-90: GLACIER storage ($0.004/GB)
  - Day 90+: Auto-delete
- **Cost**: ~$0.30/month (mixed storage classes)

**Why separate buckets**:
| Reason | Impact |
|--------|--------|
| Different lifecycle policies | Images keep forever, backups expire |
| Different access patterns | Images public, backups private |
| Security isolation | Backup compromise doesn't affect images |
| Cost tracking | Easy to see costs separately |
| Blast radius | Problem with one doesn't affect other |

**S3 vs EBS**:
| | EBS | S3 |
|---|-----|-----|
| **Type** | Block storage (hard drive) | Object storage (file bucket) |
| **Attached to** | One EC2 instance | Accessible from anywhere |
| **Use for** | OS, apps, databases | Images, backups, static files |
| **Speed** | Very fast (local disk) | Fast (network-based) |
| **Cost** | $0.08/GB/month | $0.023/GB/month |

---

### 4. Data Transfer (Bandwidth Costs)

**What**: Cost of sending data from AWS to the internet

**When you pay**:
```
┌──────────────────────────────────────────────────┐
│                  AWS Cloud                        │
│                                                   │
│  ┌─────────┐                    ┌──────────┐    │
│  │   S3    │                    │   EC2    │    │
│  │ Images  │                    │ Postgres │    │
│  └────┬────┘                    └─────┬────┘    │
│       │                               │          │
└───────┼───────────────────────────────┼──────────┘
        │                               │
        │ Data leaving AWS              │ Data leaving AWS
        │ = YOU PAY                     │ = YOU PAY
        ▼                               ▼
   ┌─────────┐                     ┌─────────┐
   │ User's  │                     │ User's  │
   │ Browser │                     │  App    │
   └─────────┘                     └─────────┘
```

**What triggers costs**:
1. **Image downloads** (biggest):
   - User views image → S3 sends 2 MB file → Internet
   - 100 users × 10 images/day × 2 MB = 2 GB/day = 60 GB/month

2. **API responses**:
   - User searches → EC2 sends JSON → Internet
   - Usually small (1-10 KB per response)

3. **Gallery pages**:
   - HTML + CSS + JavaScript served to users

**Pricing**:
- **Within AWS** (EC2 ↔ S3 same region): **FREE** ✅
- **S3 → Internet** (first 100 GB/month): $0.09/GB
- **Your estimate**: 10 GB/month × $0.09 = $0.90/month

**Example with 20 users**:
```
Scenario: Company with 20 active users
- Each views 50 images/day
- Average image size: 2 MB
- Working days: 22/month

Data transfer:
20 users × 50 images × 2 MB × 22 days = 44 GB/month
Cost: 44 GB × $0.09 = $3.96/month
```

**How to reduce costs**:
1. **CloudFront CDN**: Cache images closer to users, first 1TB free
2. **Image compression**: Optimize images before upload (5 MB → 1 MB = 80% savings)
3. **Lazy loading**: Only load images when user scrolls to them

---

### 5. CloudWatch (Monitoring & Logging)

**What**: AWS's monitoring service - "eyes and ears" for your infrastructure

**Three components**:

#### CloudWatch Logs ($2.50/month)
**What**: Collects and stores log messages from your applications

**Example logs**:
```bash
# Backup script logs:
[2024-12-21 02:00:00] Starting backup...
[2024-12-21 02:00:15] Backup created: 500 MB
[2024-12-21 02:00:45] ✓ Uploaded to S3 successfully

# Postgres logs:
[2024-12-21 10:23:15] Connection from 10.0.1.5
[2024-12-21 10:23:16] Query: SELECT * FROM images WHERE...
[2024-12-21 10:23:17] ERROR: disk full!  ← Critical alert!
```

**Your sources**:
- Postgres container: ~3 GB/month
- pgbouncer container: ~0.5 GB/month
- Backup scripts: ~0.5 GB/month
- Application logs: ~1 GB/month
- **Total**: ~5 GB/month × $0.50/GB = $2.50/month

#### CloudWatch Metrics (FREE)
**What**: Tracks numbers over time

**Metrics tracked**:
- CPU usage: 45% → 90% → Warning: need bigger instance!
- Disk space: 15 GB used / 30 GB total
- Memory usage: 1.2 GB / 2 GB
- Backup file size: 500 MB (trending)
- Query response time: 50ms average
- Number of connections: 12 active / 100 max

**Custom metrics** (from your backup script):
```bash
aws cloudwatch put-metric-data \
    --namespace MechlibBackups \
    --metric-name BackupSuccess \
    --value 1    # 1 = success, 0 = failure
```

#### CloudWatch Alarms (First 10 FREE)
**What**: Sends alerts when things go wrong

**Example alarms**:
```
┌────────────────────────────────────────┐
│ Alarm: Backup Failed                   │
├────────────────────────────────────────┤
│ Metric: BackupSuccess                  │
│ Condition: Value = 0                   │
│ Action: Send email to admin@company   │
└────────────────────────────────────────┘

┌────────────────────────────────────────┐
│ Alarm: Disk Almost Full                │
├────────────────────────────────────────┤
│ Metric: DiskSpaceUsed                  │
│ Condition: > 80% (24GB / 30GB)         │
│ Action: Email warning                  │
└────────────────────────────────────────┘

┌────────────────────────────────────────┐
│ Alarm: High CPU                        │
├────────────────────────────────────────┤
│ Metric: CPUUtilization                 │
│ Condition: > 90% for 5 minutes         │
│ Action: Send alert                     │
└────────────────────────────────────────┘
```

**Why you need CloudWatch**:

Without CloudWatch:
- ❌ Backup broken for 30 days → Data loss when needed
- ❌ Disk full → Database crashes → Downtime
- ❌ No idea why performance is slow

With CloudWatch:
- ✅ Backup fails → Email alert in 5 minutes → Fix immediately
- ✅ Disk at 80% → Warning → Add space proactively
- ✅ See performance trends → Upgrade before problems

---

## Identity & Access Management (IAM)

Understanding IAM is critical for secure AWS infrastructure. The mechlib project uses two different IAM identities for different purposes.

### Overview: IAM User vs IAM Role

```
┌──────────────────────────────────────────────────────┐
│ IAM User (mechlib_user)                              │
│ ──────────────────────────────────────────────────  │
│ Purpose: External access to AWS                      │
│ Used by:                                            │
│ - Your laptop (running Terraform, AWS CLI)          │
│ - Local development (Python scripts)                │
│ - CI/CD pipelines (if applicable)                   │
│                                                      │
│ Credentials: Static (access key + secret key)       │
│ Location: ~/.aws/credentials                        │
└──────────────────────────────────────────────────────┘

┌──────────────────────────────────────────────────────┐
│ IAM Role (mechlib-ec2-role)                         │
│ ──────────────────────────────────────────────────  │
│ Purpose: EC2 instance accessing AWS services        │
│ Used by:                                            │
│ - Backup script on EC2 (uploading to S3)            │
│ - Docker containers on EC2 (accessing S3)           │
│ - Applications running on EC2                       │
│ - CloudWatch agent on EC2                           │
│                                                      │
│ Credentials: Temporary (auto-rotate hourly)         │
│ Location: Instance metadata (automatic)             │
└──────────────────────────────────────────────────────┘
```

---

### IAM User (mechlib_user)

**What**: A permanent AWS identity with long-term credentials

**Purpose**: Allows you (the developer) to access AWS from your local machine

**Created in**: `terraform/iam.tf`

**Components**:
- IAM User: `mechlib-dev` (or `mechlib-prod`)
- Access Key ID: `AKIAIOSFODNN7EXAMPLE` (example)
- Secret Access Key: `wJalrXUtnFEMI/K7MDENG/bPxRfiCY` (example)
- IAM Policy: Full S3 access

**When to use**:

| Scenario | Use mechlib_user? |
|----------|-------------------|
| Running Terraform from your laptop | ✅ Yes |
| Running AWS CLI commands locally | ✅ Yes |
| Running `python main.py` for development | ✅ Yes |
| Local development and testing | ✅ Yes |
| Code running ON the EC2 instance | ❌ No (use role) |

**How it works**:

```bash
# 1. After terraform apply, get credentials
terraform output -json iam_access_key_id | jq -r .
terraform output -json iam_secret_access_key | jq -r .

# 2. Add to ~/.aws/credentials
[mechlib-dev]
aws_access_key_id = AKIAIOSFODNN7EXAMPLE
aws_secret_access_key = wJalrXUtnFEMI/K7MDENG/bPxRfiCY
region = us-east-1

# 3. Set in .env file
AWS_PROFILE=mechlib-dev
AWS_REGION=us-east-1

# 4. Now local commands use these credentials
terraform apply
aws s3 ls s3://mechlib-images/
python main.py  # Uploads to S3 using mechlib_user
```

**Credentials location**:
```
Your Laptop (Fedora)
├── ~/.aws/credentials   ← Static credentials stored here
│   └── [mechlib-dev]
│       ├── aws_access_key_id
│       └── aws_secret_access_key
│
└── .env                 ← Profile name referenced here
    └── AWS_PROFILE=mechlib-dev
```

**Security considerations**:
- ✅ Keep credentials in `~/.aws/credentials` (not in code)
- ✅ Add `.env` to `.gitignore`
- ✅ Never commit credentials to Git
- ✅ Rotate keys periodically
- ❌ Never hardcode in Python files
- ❌ Never put on EC2 instance (use role instead)

---

### IAM Role (mechlib-ec2-role)

**What**: A temporary AWS identity that EC2 instances can assume

**Purpose**: Allows the EC2 instance itself to access AWS services without hardcoded credentials

**Created in**: `terraform/iam_ec2_role.tf`

**Components**:
- IAM Role: `mechlib-ec2-role-dev`
- Instance Profile: `mechlib-ec2-profile-dev` (wrapper for EC2)
- Attached Policies:
  - `AmazonS3FullAccess` (upload backups, access images)
  - `CloudWatchLogsFullAccess` (write application logs)
  - `AmazonSSMManagedInstanceCore` (Session Manager access)

**When to use**:

| Scenario | Use ec2_role? |
|----------|---------------|
| Backup script running on EC2 | ✅ Yes |
| Docker container on EC2 accessing S3 | ✅ Yes |
| FastAPI application on EC2 | ✅ Yes |
| Any code running ON the instance | ✅ Yes |
| Your laptop running Terraform | ❌ No (use user) |
| Local development scripts | ❌ No (use user) |

**How it works**:

```bash
# 1. Attach role when launching EC2
aws ec2 run-instances \
    --iam-instance-profile Name=mechlib-ec2-profile-dev \
    ...

# 2. Or in Terraform:
resource "aws_instance" "mechlib" {
  iam_instance_profile = aws_iam_instance_profile.mechlib_ec2.name
}

# 3. Code on EC2 automatically uses this role
# No credentials needed in scripts!

# Example backup script on EC2:
#!/bin/bash
# No AWS credentials required - uses instance role automatically
aws s3 cp backup.sql.gz s3://mechlib-backups/
```

**How AWS SDK determines which identity to use**:

The SDK checks in this order:
```
1. Environment variables (AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY)
   ↓ Not set? Continue...

2. ~/.aws/credentials file (mechlib_user)
   ↓ Not found? Continue...

3. EC2 Instance Metadata (ec2_role)
   ↓ Not on EC2? Error

Result:
- On your laptop: Uses #2 (mechlib_user from ~/.aws/credentials)
- On EC2 instance: Uses #3 (ec2_role from instance metadata)
```

**Credentials location**:
```
EC2 Instance (Ubuntu)
└── http://169.254.169.254/latest/meta-data/iam/security-credentials/
    └── mechlib-ec2-role-dev/  ← Temporary credentials (auto-rotate)
        ├── AccessKeyId (changes hourly)
        ├── SecretAccessKey (changes hourly)
        └── Token (changes hourly)

Note: You never access this directly - AWS SDK handles it automatically
```

**Security advantages**:
- ✅ No static credentials stored on disk
- ✅ Temporary credentials (auto-rotate hourly)
- ✅ Can't be stolen from instance (AWS manages)
- ✅ Automatic rotation (no manual work)
- ✅ Audit trail in CloudTrail
- ✅ Follows principle of least privilege

---

### Instance Profile Explained

**What**: A container/wrapper that holds an IAM role so EC2 can use it

**Why it exists**: Historical AWS architecture decision

```
┌─────────────────────────────────────┐
│ Instance Profile                    │
│ (mechlib-ec2-profile-dev)          │
│                                     │
│   ┌─────────────────────────────┐  │
│   │ IAM Role                    │  │
│   │ (mechlib-ec2-role-dev)     │  │
│   │                             │  │
│   │ Permissions:                │  │
│   │ - S3 Full Access            │  │
│   │ - CloudWatch Logs           │  │
│   │ - Systems Manager           │  │
│   └─────────────────────────────┘  │
└─────────────────────────────────────┘
         ↓ attached to
    EC2 Instance
```

**The relationship**:
```
IAM Role → goes inside → Instance Profile → attached to → EC2
```

**Key points**:
- EC2 instances can't use roles directly (AWS design limitation)
- Instance profiles are the bridge between EC2 and IAM roles
- One instance profile contains exactly one role
- In AWS Console: Instance profile auto-created with same name as role
- In Terraform: Must create both explicitly

**Real-world analogy**:
```
IAM Role         = Driver's license (your permissions)
Instance Profile = Wallet (holds the license)
EC2 Instance     = You (can only carry wallet, not loose license)
```

---

### Comparison Table

| Aspect | IAM User (mechlib_user) | IAM Role (ec2_role) |
|--------|-------------------------|---------------------|
| **Used from** | Your laptop, external | EC2 instance |
| **Credentials type** | Static (permanent) | Temporary (hourly rotation) |
| **Stored where** | `~/.aws/credentials` | Instance metadata (AWS-managed) |
| **Security risk** | Keys can leak | ✅ No static keys |
| **Rotation** | Manual | ✅ Automatic |
| **Created in Terraform** | `iam.tf` | `iam_ec2_role.tf` |
| **Terraform usage** | ✅ Yes | ❌ No |
| **Backup script on EC2** | ❌ No | ✅ Yes |
| **Local development** | ✅ Yes | ❌ No |
| **Can assume** | Nothing | Itself (automatically) |

---

### Practical Examples

#### Example 1: Running Terraform (Your Laptop)

```bash
# Location: Your Fedora laptop
# Identity: mechlib_user ✅

cd terraform/
terraform plan -var-file="dev.tfvars"

# What happens:
# 1. Terraform reads AWS_PROFILE=mechlib-dev from environment
# 2. Loads credentials from ~/.aws/credentials [mechlib-dev]
# 3. Uses mechlib_user to authenticate
# 4. Creates/updates AWS resources
```

**Why mechlib_user**: Terraform runs on your laptop (outside AWS)

#### Example 2: Backup Script on EC2

```bash
# Location: EC2 instance (/home/ubuntu/backup.sh)
# Identity: ec2_role ✅

#!/bin/bash
DATE=$(date +%Y%m%d_%H%M%S)
BACKUP_FILE="/tmp/mechlib_backup_${DATE}.sql.gz"

# Create backup
docker exec mechlib-postgres pg_dump -U mechlib_admin mechlib | gzip > ${BACKUP_FILE}

# Upload to S3 (uses ec2_role automatically - no credentials needed!)
aws s3 cp ${BACKUP_FILE} s3://mechlib-backups/daily/ \
    --storage-class STANDARD_IA

# What happens:
# 1. AWS CLI detects it's running on EC2
# 2. Queries instance metadata for temporary credentials
# 3. Uses ec2_role permissions
# 4. Upload succeeds
```

**Why ec2_role**: Script runs on EC2 instance (inside AWS)

#### Example 3: Local Development (main.py)

```python
# Location: Your Fedora laptop
# Identity: mechlib_user ✅

from backend.src.mechlib.s3_store import S3_StoreManager
from backend.src.mechlib.img_processor import ImageProcessor

# Create S3 manager (uses mechlib_user from ~/.aws/credentials)
s3_manager = S3_StoreManager()

# Upload images
img_data = s3_manager.add_files(processed_files, directory)

# What happens:
# 1. boto3 reads AWS_PROFILE from .env
# 2. Loads mechlib_user credentials from ~/.aws/credentials
# 3. Uploads to S3 using mechlib_user permissions
```

**Why mechlib_user**: main.py runs on your laptop (outside AWS)

#### Example 4: FastAPI on EC2 (Future Production)

```python
# Location: EC2 instance (Docker container)
# Identity: ec2_role ✅

from fastapi import FastAPI
from backend.src.mechlib.s3_store import S3_StoreManager

app = FastAPI()


@app.post("/upload")
async def upload_image(file: UploadFile):
    # No credentials in code! Uses ec2_role automatically
    s3_manager = S3_StoreManager()
    s3_uri = s3_manager.upload_file(file)
    return {"s3_uri": s3_uri}

# What happens:
# 1. boto3 detects it's running on EC2
# 2. Automatically uses ec2_role from instance metadata
# 3. No credentials needed in code or environment
# 4. Upload succeeds using ec2_role permissions
```

**Why ec2_role**: FastAPI runs on EC2 instance (inside AWS)

---

### Verification Commands

**Check which identity you're currently using**:

```bash
# Shows your current AWS identity
aws sts get-caller-identity
```

**On your laptop** (using mechlib_user):
```json
{
    "UserId": "AIDAIOSFODNN7EXAMPLE",
    "Account": "123456789012",
    "Arn": "arn:aws:iam::123456789012:user/mechlib-dev"
                                        ↑ IAM USER
}
```

**On EC2 instance** (using ec2_role):
```json
{
    "UserId": "AROAIOSFODNN7EXAMPLE:i-1234567890abcdef0",
    "Account": "123456789012",
    "Arn": "arn:aws:sts::123456789012:assumed-role/mechlib-ec2-role-dev/i-xxx"
                                          ↑ IAM ROLE (assumed)
}
```

---

### Security Best Practices

#### ✅ DO These Things

**For local development (mechlib_user)**:
```bash
# Store credentials in ~/.aws/credentials
# Reference via AWS_PROFILE in .env
# Never commit .env to Git
# Rotate keys every 90 days
# Use principle of least privilege
```

**For EC2 production (ec2_role)**:
```bash
# Attach IAM role to instance
# Never hardcode credentials on EC2
# No ~/.aws/credentials on EC2
# Let AWS manage credential rotation
# Review attached policies regularly
```

#### ❌ DON'T Do These Things

```bash
# ❌ Hardcode credentials in code
AWS_ACCESS_KEY_ID = "AKIAIOSFODNN7EXAMPLE"  # BAD!

# ❌ Put IAM user credentials on EC2
# Use ec2_role instead

# ❌ Commit credentials to Git
git add .env  # BAD! (.env contains AWS_PROFILE)

# ❌ Use IAM user for EC2 workloads
# Use ec2_role with instance profile instead

# ❌ Share IAM user credentials
# Create separate users for each person

# ❌ Grant overly broad permissions
# Follow principle of least privilege
```

---

### Quick Decision Guide

**Where is your code running?**

```
┌─ On your laptop/computer?
│  └─ Use: mechlib_user ✅
│     Credentials: ~/.aws/credentials
│     Profile: AWS_PROFILE=mechlib-dev
│
└─ On EC2 instance?
   └─ Use: ec2_role ✅
      Credentials: Automatic (instance metadata)
      Setup: Attach instance profile when launching EC2
```

**What are you doing?**

| Task | Identity to Use |
|------|-----------------|
| Running `terraform apply` | mechlib_user |
| Running `aws s3 ls` locally | mechlib_user |
| Running `python main.py` locally | mechlib_user |
| Backup script on EC2 | ec2_role |
| Docker container on EC2 | ec2_role |
| FastAPI app on EC2 | ec2_role |

---

### Migration Path

**Phase 1: Development (Now)**
```
Your laptop → mechlib_user → AWS
- Run Terraform
- Run main.py locally
- Test S3 uploads
- Develop features
```

**Phase 2: Production Deployment (Later)**
```
Your laptop → mechlib_user → AWS (Terraform/management)
EC2 instance → ec2_role → AWS (Application workloads)
- EC2 runs FastAPI
- EC2 runs backups
- EC2 accesses S3
- No credential files on EC2
```

**No code changes needed!** AWS SDK automatically detects the environment.

---

### Summary

**Two IAM identities for two purposes:**

```
mechlib_user (IAM User)
├─ Purpose: YOU managing AWS from your laptop
├─ Credentials: Static (access key + secret)
├─ Location: ~/.aws/credentials
├─ Used by: Terraform, AWS CLI, local scripts
└─ Security: Keep credentials secret, rotate regularly

mechlib-ec2-role (IAM Role)
├─ Purpose: EC2 INSTANCE accessing AWS services
├─ Credentials: Temporary (auto-rotate hourly)
├─ Location: Instance metadata (AWS-managed)
├─ Used by: Backup scripts, Docker, applications on EC2
└─ Security: No static keys, automatic rotation

mechlib-ec2-profile (Instance Profile)
├─ Purpose: Wrapper that EC2 uses to access the role
├─ Contains: mechlib-ec2-role (exactly one role)
├─ Attached to: EC2 instance
└─ Why needed: Historical AWS design (EC2 can't use roles directly)
```

**Key takeaway**: Use the right identity for the right context. IAM users for external access, IAM roles for services within AWS.

---

## Data Flows

### 1. Image Upload Flow

```
User uploads image via FastAPI
            ↓
    Generate metadata
    (brand, materials, description)
            ↓
    Embed description with OpenAI
    (text → 1536-dim vector)
            ↓
    Upload image to S3
    (get s3_uri: s3://mechlib-images/img.jpg)
            ↓
    Insert into Postgres via pgbouncer
    (metadata + embedding + s3_uri)
            ↓
    Return success to user
```

**Code flow**:
```python
# 1. User uploads via FastAPI
image_file, metadata = request.files, request.form

# 2. Generate embedding
embedding = openai_client.embeddings.create(
    model="text-embedding-3-small",
    input=metadata['description']
).data[0].embedding  # 1536-dim vector

# 3. Upload to S3
s3_uri = s3_manager.upload_file(image_file)
# s3://mechlib-images/products/keyboard_switch.jpg

# 4. Insert into Postgres (via pgbouncer)
cursor.execute("""
    INSERT INTO images (filename, description, embedding, s3_uri)
    VALUES (%s, %s, %s, %s)
""", (filename, description, embedding, s3_uri))
```

---

### 2. Search Flow

```
User searches: "aluminum bayonet connector"
            ↓
    Embed query with OpenAI
    (text → 1536-dim vector)
            ↓
    pgvector similarity search
    (find nearest vectors in database)
            ↓
    Get top K results with metadata
    (filename, description, s3_uri, distance)
            ↓
    Generate presigned URLs for images
    (s3_uri → temporary public URL)
            ↓
    Return results to user
    (JSON with URLs + metadata)
```

**SQL query**:
```sql
-- Embed user query
query_embedding = [0.123, 0.456, ..., 0.789]  -- 1536 values

-- Find similar images
SELECT
    filename,
    description,
    brand,
    materials,
    s3_uri,
    embedding <=> %s AS distance  -- Cosine distance
FROM images
WHERE company_id = %s
ORDER BY embedding <=> %s  -- Order by similarity
LIMIT 10;
```

**pgvector does the magic**:
- Compares query vector to all image vectors
- Uses HNSW index for fast search (milliseconds, not seconds)
- Returns most similar images

---

### 3. Backup Flow

```
Cron triggers at 2 AM daily
            ↓
    Run pg_dump inside Docker container
    (export entire database to SQL)
            ↓
    Compress with gzip
    (mechlib_backup_20241221.sql.gz)
            ↓
    Upload to S3 mechlib-backups
    (with STANDARD_IA storage class)
            ↓
    Send success metric to CloudWatch
    (BackupSuccess = 1)
            ↓
    Delete local backup file
    (keep S3 copy only)
            ↓
    S3 Lifecycle manages retention
    (Day 30: → GLACIER, Day 90: Delete)
```

**Backup script**:
```bash
#!/bin/bash
DATE=$(date +%Y%m%d_%H%M%S)
BACKUP_FILE="/tmp/mechlib_backup_${DATE}.sql.gz"

# Create backup
docker exec mechlib-postgres pg_dump -U mechlib_admin mechlib \
    | gzip > ${BACKUP_FILE}

# Upload to S3
aws s3 cp ${BACKUP_FILE} s3://mechlib-backups/daily/ \
    --storage-class STANDARD_IA

# Send metric
aws cloudwatch put-metric-data \
    --namespace MechlibBackups \
    --metric-name BackupSuccess \
    --value 1

# Cleanup
rm ${BACKUP_FILE}
```

---

## Implementation Phases

### Phase 1: Infrastructure Setup (Week 1)

**Tasks**:
- [ ] Launch AWS EC2 instance (t3.small, Ubuntu 22.04)
- [ ] Create IAM role for EC2 with S3 access
- [ ] Configure Security Groups (firewall rules)
- [ ] Install Docker and docker-compose
- [ ] Create S3 bucket: mechlib-backups
- [ ] Set up SSH access

**Commands**:
```bash
# Launch EC2 (in AWS Console or via CLI)
aws ec2 run-instances \
    --image-id ami-0c55b159cbfafe1f0 \
    --instance-type t3.small \
    --key-name your-key \
    --security-group-ids sg-xxxxxxxxx

# SSH into instance
ssh -i your-key.pem ubuntu@ec2-ip-address

# Install Docker
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh
sudo usermod -aG docker ubuntu

# Create S3 bucket
aws s3 mb s3://mechlib-backups --region us-east-1
```

**Deliverables**:
- Running EC2 instance
- Docker installed
- S3 buckets created
- SSH access configured

---

### Phase 2: Database Setup (Week 1)

**Tasks**:
- [ ] Create docker-compose.yml
- [ ] Create init.sql with schema
- [ ] Deploy Postgres + pgvector
- [ ] Deploy pgbouncer
- [ ] Test connections
- [ ] Create database users

**docker-compose.yml**:
```yaml
version: '3.8'

services:
  postgres:
    image: pgvector/pgvector:pg16
    container_name: mechlib-postgres
    environment:
      POSTGRES_USER: mechlib_admin
      POSTGRES_PASSWORD: ${DB_PASSWORD}
      POSTGRES_DB: mechlib
    ports:
      - "127.0.0.1:5432:5432"
    volumes:
      - postgres_data:/var/lib/postgresql/data
      - ./init.sql:/docker-entrypoint-initdb.d/init.sql
    restart: unless-stopped
    shm_size: 256mb

  pgbouncer:
    image: pgbouncer/pgbouncer:latest
    container_name: mechlib-pgbouncer
    environment:
      DATABASES_HOST: postgres
      DATABASES_PORT: 5432
      DATABASES_USER: mechlib_admin
      DATABASES_PASSWORD: ${DB_PASSWORD}
      DATABASES_DBNAME: mechlib
      PGBOUNCER_POOL_MODE: transaction
      PGBOUNCER_MAX_CLIENT_CONN: 100
      PGBOUNCER_DEFAULT_POOL_SIZE: 20
    ports:
      - "6432:6432"
    depends_on:
      - postgres
    restart: unless-stopped

volumes:
  postgres_data:
```

**Deliverables**:
- Postgres + pgvector running
- pgbouncer configured
- Database schema created
- Connection tested

---

### Phase 3: Backup System (Week 2)

**Tasks**:
- [ ] Create backup script
- [ ] Test pg_dump backup
- [ ] Test S3 upload
- [ ] Configure S3 lifecycle policies
- [ ] Set up cron job (daily 2 AM)
- [ ] Test restore procedure
- [ ] Configure CloudWatch alarms

**backup.sh**:
```bash
#!/bin/bash
set -e

DB_NAME="mechlib"
DB_USER="mechlib_admin"
DB_CONTAINER="mechlib-postgres"
BACKUP_BUCKET="s3://mechlib-backups"
DATE=$(date +%Y%m%d_%H%M%S)
BACKUP_FILE="/tmp/mechlib_backup_${DATE}.sql.gz"

echo "[$(date)] Starting backup..."

# Create backup
if docker exec ${DB_CONTAINER} pg_dump -U ${DB_USER} ${DB_NAME} | gzip > ${BACKUP_FILE}; then
    # Upload to S3
    aws s3 cp ${BACKUP_FILE} ${BACKUP_BUCKET}/daily/ \
        --storage-class STANDARD_IA

    # Send success metric
    aws cloudwatch put-metric-data \
        --namespace MechlibBackups \
        --metric-name BackupSuccess \
        --value 1

    # Cleanup
    rm ${BACKUP_FILE}
    echo "[$(date)] Backup completed"
else
    # Send failure metric
    aws cloudwatch put-metric-data \
        --namespace MechlibBackups \
        --metric-name BackupSuccess \
        --value 0
    echo "[$(date)] Backup failed"
    exit 1
fi
```

**Cron setup**:
```bash
# Add to crontab
crontab -e

# Add this line (runs daily at 2 AM)
0 2 * * * /home/ubuntu/mechlib/backup.sh >> /home/ubuntu/mechlib/backup.log 2>&1
```

**Deliverables**:
- Automated daily backups
- S3 lifecycle policies configured
- CloudWatch alarms set up
- Restore procedure documented and tested

---

### Phase 4: Application Integration (Week 2-3)

**Tasks**:
- [ ] Update config.py for pgvector
- [ ] Update vector_store.py to use Postgres
- [ ] Add OpenAI embeddings integration
- [ ] Migrate existing data from Pinecone (if any)
- [ ] Test multi-user scenarios
- [ ] Update FastAPI endpoints
- [ ] Deploy application

**vector_store.py update**:
```python
import psycopg2
from pgvector.psycopg2 import register_vector
from openai import OpenAI

class VectorStoreManager:
    def __init__(self):
        self.conn = psycopg2.connect(
            host="ec2-ip-address",
            port=6432,  # pgbouncer port
            database="mechlib",
            user="mechlib_admin",
            password=os.getenv("DB_PASSWORD")
        )
        register_vector(self.conn)
        self.openai_client = OpenAI(api_key=os.getenv("OPENAI_API_KEY"))

    def add_documents(self, docs: List[Document], company_id: int):
        cursor = self.conn.cursor()

        for doc in docs:
            # Generate embedding
            response = self.openai_client.embeddings.create(
                model="text-embedding-3-small",
                input=doc.page_content
            )
            embedding = response.data[0].embedding

            # Insert into database
            cursor.execute("""
                INSERT INTO images (
                    filename, description, brand, materials,
                    s3_uri, embedding, company_id
                ) VALUES (%s, %s, %s, %s, %s, %s, %s)
            """, (
                doc.metadata['filename'],
                doc.metadata['description'],
                doc.metadata['brand'],
                doc.metadata['materials'],
                doc.metadata['s3_uri'],
                embedding,
                company_id
            ))

        self.conn.commit()

    def search(self, query: str, company_id: int, k: int = 5):
        # Embed query
        response = self.openai_client.embeddings.create(
            model="text-embedding-3-small",
            input=query
        )
        query_embedding = response.data[0].embedding

        # Search database
        cursor = self.conn.cursor()
        cursor.execute("""
            SELECT
                filename, description, brand, s3_uri,
                embedding <=> %s AS distance
            FROM images
            WHERE company_id = %s
            ORDER BY embedding <=> %s
            LIMIT %s
        """, (query_embedding, company_id, query_embedding, k))

        return cursor.fetchall()
```

**Deliverables**:
- Application using pgvector
- OpenAI embeddings integrated
- Multi-user access working
- Data migrated (if applicable)

---

### Phase 5: Production Hardening (Week 3-4)

**Tasks**:
- [ ] Enable SSL for database connections
- [ ] Set up CloudWatch dashboards
- [ ] Configure automated alerts
- [ ] Document disaster recovery procedures
- [ ] Perform load testing
- [ ] Security audit
- [ ] Team training

**SSL Configuration**:
```yaml
# Add to postgres service in compose.yaml
postgres:
  command:
    - "postgres"
    - "-c"
    - "ssl=on"
    - "-c"
    - "ssl_cert_file=/var/lib/postgresql/server.crt"
    - "-c"
    - "ssl_key_file=/var/lib/postgresql/server.key"
```

**CloudWatch Alarms**:
```bash
# Disk space alarm
aws cloudwatch put-metric-alarm \
    --alarm-name mechlib-disk-full \
    --metric-name DiskSpaceUsed \
    --namespace AWS/EC2 \
    --statistic Average \
    --period 300 \
    --threshold 80 \
    --comparison-operator GreaterThanThreshold \
    --evaluation-periods 1 \
    --alarm-actions arn:aws:sns:us-east-1:xxx:admin-alerts
```

**Deliverables**:
- Production-ready system
- Monitoring dashboards
- Documented procedures
- Team trained

---

## Terraform Infrastructure as Code

### Overview

This project includes Terraform configurations for infrastructure automation. However, **not all infrastructure is currently managed by Terraform** - you have a choice between manual setup and Infrastructure as Code.

**Current State:**
- ✅ **Terraform exists**: S3 buckets (`mechlib-images`)
- ❌ **Terraform missing**: EC2, security groups, CloudWatch, backup bucket

**Philosophy:**
- Start with **manual setup** to learn (Phases 1-2)
- Once working, optionally **migrate to Terraform** for repeatability
- Terraform is recommended for production but not required

---

### Decision Guide: Manual vs Terraform

| Approach | Pros | Cons | Best For |
|----------|------|------|----------|
| **Manual First** | Learn by doing, easier debugging, flexible experimentation | Harder to reproduce, manual documentation | First-time DevOps, learning AWS/Docker |
| **Terraform First** | Repeatable, version-controlled, self-documenting | Steeper learning curve, harder to debug | Experienced with IaC, production-critical |
| **Hybrid** (Recommended) | Learn manually, then codify knowledge | Takes longer initially | Most real-world scenarios |

**Recommended Path:**
```
Week 1: Manual EC2 + Docker setup → Understand the pieces
Week 2: Get database working → Validate architecture
Week 3: Write Terraform → Codify your working setup
Week 4: Destroy manual → Recreate with Terraform → Verify automation
```

---

### What's Currently in Terraform

**Location:** `terraform/` directory

**Managed Resources:**
```
terraform/
├── main.tf           # Provider configuration (AWS)
├── variables.tf      # Input variables
├── s3.tf            # S3 bucket for images
├── iam.tf           # IAM user and policies
├── kms.tf           # KMS encryption (commented out)
├── outputs.tf       # Output values
└── dev.tfvars       # Development environment config
```

**What it creates:**
- ✅ S3 bucket: `mechlib-images` (product images)
- ✅ IAM user: `mechlib-dev` with access keys
- ✅ IAM policies: S3 read/write permissions
- ✅ Lifecycle rules: Auto-transition to cheaper storage (90/365 days)
- ✅ Security: TLS enforcement, secure transport policies

**What it does NOT create:**
- ❌ EC2 instance for PostgreSQL
- ❌ Security groups for EC2
- ❌ S3 bucket: `mechlib-backups`
- ❌ CloudWatch log groups and alarms
- ❌ IAM roles for EC2 instance

---

### Using Existing Terraform (S3 Setup)

This Terraform works with **both Pinecone (current) and pgvector (future)** since both need S3 for image storage.

#### Step 1: Prerequisites

```bash
# Install Terraform
brew install terraform  # macOS
# or
sudo apt install terraform  # Ubuntu

# Verify installation
terraform --version

# Configure AWS credentials
aws configure --profile mechlib-dev
```

#### Step 2: Initialize Terraform

```bash
cd terraform/

# Download required providers and modules
terraform init

# Validate configuration
terraform validate
```

#### Step 3: Configure Your Environment

Edit `dev.tfvars` (or create a new file):

```hcl
# AWS Configuration
aws_region  = "us-east-1"
aws_profile = "mechlib-dev"  # Your AWS CLI profile
environment = "dev"

# S3 Bucket Configuration
# CRITICAL: Must be globally unique across ALL of AWS
bucket_name = "mechlib-images-yourname-12345"

# Feature Toggles
enable_versioning      = false  # Save old versions of images
enable_lifecycle_rules = true   # Auto-transition to cheaper storage
enable_cors            = false  # Enable for web browser access
create_app_role        = false  # IAM role for EC2 (not implemented yet)
```

**Bucket Naming Tips:**
- Must be globally unique (not just in your account!)
- Lowercase only, no underscores
- Use pattern: `mechlib-images-{company}-{env}-{random}`
- Example: `mechlib-images-acme-dev-x7k2p`

#### Step 4: Plan and Apply

```bash
# Preview what will be created
terraform plan -var-file="dev.tfvars"

# Review the output carefully - look for:
# - S3 bucket name
# - IAM user creation
# - Policies being attached

# Apply changes
terraform apply -var-file="dev.tfvars"

# Type 'yes' when prompted
```

**Expected Output:**
```
Plan: 4 to add, 0 to change, 0 to destroy.

Changes:
  + aws_iam_user.mechlib_user
  + aws_iam_access_key.mechlib_user
  + aws_iam_user_policy.mechlib_s3_kms_access
  + module.mechlib_bucket.aws_s3_bucket.this
```

#### Step 5: Get Credentials

```bash
# View all outputs
terraform output

# Get specific values
terraform output bucket_name
terraform output iam_user_name

# Get sensitive values (access keys)
terraform output -json iam_access_key_id | jq -r .
terraform output -json iam_secret_access_key | jq -r .
```

#### Step 6: Update Your .env File

Add the outputs to your `.env`:

```bash
# From Terraform outputs
AWS_S3_BUCKET=mechlib-images-yourname-12345
AWS_REGION=us-east-1

# Copy these from terraform output
AWS_ACCESS_KEY_ID=AKIA...
AWS_SECRET_ACCESS_KEY=xyz...

# Existing keys (not from Terraform)
PINECONE_API_KEY=...
EMBEDDING_PROVIDER=ollama
```

#### Step 7: Test S3 Access

```bash
# Test with AWS CLI
aws s3 ls s3://mechlib-images-yourname-12345/ --profile mechlib-dev

# Test with Python
python main.py  # Should upload to S3 successfully
```

---

### Managing Terraform State

**Important:** Terraform tracks resources in a `terraform.tfstate` file.

**For Development (Current Setup):**
```bash
# State is stored locally in terraform/terraform.tfstate
# This file is in .gitignore - NEVER commit it!

# View current state
terraform show

# List managed resources
terraform state list
```

**For Production (Recommended):**
Store state in S3 with locking:

```hcl
# Add to main.tf
terraform {
  backend "s3" {
    bucket         = "mechlib-terraform-state"
    key            = "prod/terraform.tfstate"
    region         = "us-east-1"
    encrypt        = true
    dynamodb_table = "terraform-lock"
  }
}
```

---

### Common Terraform Operations

#### Destroy Infrastructure
```bash
# DANGER: This deletes everything!
terraform destroy -var-file="dev.tfvars"

# Preview what will be deleted first
terraform plan -destroy -var-file="dev.tfvars"
```

#### Update Configuration
```bash
# 1. Edit .tf files or .tfvars
vim s3-data.tf

# 2. Preview changes
terraform plan -var-file="dev.tfvars"

# 3. Apply changes
terraform apply -var-file="dev.tfvars"
```

#### Check for Drift
```bash
# Compare actual AWS resources to Terraform state
terraform plan -var-file="dev.tfvars"

# If no changes, output: "No changes. Infrastructure is up-to-date."
# If drift detected, shows differences
```

---

### Expanding Terraform for Full Infrastructure

To manage the complete infrastructure from `infrastructure_plan.md`, you would need to add:

#### 1. EC2 Instance (`ec2.tf`)
```hcl
resource "aws_instance" "mechlib" {
  ami           = data.aws_ami.ubuntu.id
  instance_type = var.instance_type  # t3.small or t3.medium

  vpc_security_group_ids = [aws_security_group.mechlib.id]
  iam_instance_profile   = aws_iam_instance_profile.mechlib.name

  user_data = file("user_data.sh")  # Install Docker, docker-compose

  tags = {
    Name = "mechlib-${var.environment}"
  }
}
```

#### 2. Security Groups (`security_groups.tf`)
```hcl
resource "aws_security_group" "mechlib" {
  name        = "mechlib-${var.environment}"
  description = "Security group for mechlib EC2"

  # SSH access
  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.admin_ip]  # Your office IP
  }

  # pgbouncer
  ingress {
    from_port   = 6432
    to_port     = 6432
    protocol    = "tcp"
    cidr_blocks = [var.app_server_ip]
  }

  # Outbound
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
```

#### 3. Backup S3 Bucket (`s3_backups.tf`)
```hcl
module "mechlib_backups_bucket" {
  source = "terraform-aws-modules/s3-bucket/aws"

  bucket = "mechlib-backups-${var.environment}"

  lifecycle_rule = [
    {
      id      = "backup-retention"
      enabled = true

      transition = [
        {
          days          = 30
          storage_class = "GLACIER"
        }
      ]

      expiration = {
        days = 90
      }
    }
  ]
}
```

#### 4. CloudWatch (`cloudwatch.tf`)
```hcl
resource "aws_cloudwatch_log_group" "mechlib" {
  name              = "/mechlib/${var.environment}"
  retention_in_days = 30
}

resource "aws_cloudwatch_metric_alarm" "disk_space" {
  alarm_name          = "mechlib-disk-full-${var.environment}"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "DiskSpaceUsed"
  namespace           = "AWS/EC2"
  period              = 300
  statistic           = "Average"
  threshold           = 80
  alarm_actions       = [aws_sns_topic.alerts.arn]
}
```

#### 5. IAM Roles for EC2 (`iam_roles.tf`)
```hcl
resource "aws_iam_role" "mechlib_ec2" {
  name = "mechlib-ec2-${var.environment}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "ec2.amazonaws.com"
      }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "s3_access" {
  role       = aws_iam_role.mechlib_ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonS3FullAccess"
}
```

**To implement this:**
```bash
# 1. Create new .tf files
touch terraform/ec2.tf
touch terraform/security_groups.tf
touch terraform/s3_backups.tf
touch terraform/cloudwatch.tf
touch terraform/iam_roles.tf

# 2. Add configurations above

# 3. Update variables.tf with new variables
# 4. Plan and apply
terraform plan -var-file="dev.tfvars"
terraform apply -var-file="dev.tfvars"
```

---

### Recommendation

**For now (Development):**
1. ✅ Use existing Terraform for S3 bucket setup (works with Pinecone)
2. ✅ Follow Phases 1-5 with **manual setup** for EC2/PostgreSQL
3. ✅ Learn Docker, PostgreSQL, pgvector hands-on

**When ready (Production):**
1. Write Terraform for EC2, security groups, backups bucket
2. Use `user_data.sh` script to automate Docker installation
3. Destroy manual setup → Recreate with Terraform
4. Store Terraform state in S3 backend

**Benefit of Manual First:**
- You'll understand what Terraform is automating
- Easier to debug when things break
- Can experiment without fear of breaking IaC

---

## Cost Breakdown

| Component | Service | Details | Monthly Cost |
|-----------|---------|---------|--------------|
| **Compute** | AWS EC2 t3.small | 2 vCPU, 2 GB RAM, runs Docker | $15.00 |
| **Storage (EBS)** | GP3 SSD | 30 GB virtual hard drive for database | $2.40 |
| **Image Storage** | S3 STANDARD | 100 GB for product images | $2.30 |
| **Backup Storage** | S3 STANDARD_IA/GLACIER | 50 GB with lifecycle policies | $0.30 |
| **Bandwidth** | Data Transfer Out | ~10 GB/month to users' browsers | $0.90 |
| **Monitoring** | CloudWatch Logs | 5 GB/month of application logs | $2.50 |
| **Embeddings** | OpenAI API | text-embedding-3-small for vectors | $0.15 |
| **TOTAL** | | | **$23.55/month** |

### Cost Comparison

| Solution | Monthly Cost | Pros | Cons |
|----------|--------------|------|------|
| **This plan (pgvector)** | $23.55 | Full control, cost-effective, scalable | Requires DevOps |
| **Pinecone Starter** | $70.00 | Fully managed, easy | Limited free tier, vendor lock-in |
| **AWS RDS + Pinecone** | $100+ | Managed database | Most expensive |
| **Qdrant Cloud Free** | $0-25 | Good free tier | May need upgrade soon |

### Scaling Costs

As usage grows:

| Users | Images | EC2 Type | Monthly Cost |
|-------|--------|----------|--------------|
| 5-10 | 1-5k | t3.small | $23.55 |
| 10-30 | 5-20k | t3.medium | $35.00 |
| 30-100 | 20-50k | t3.large | $60.00 |
| 100+ | 50k+ | t3.xlarge or RDS | $100+ |

---

## Security & Best Practices

### 1. Network Security

**Firewall Rules (Security Groups)**:
```bash
# SSH access (port 22)
- Allow from: Your office IP only
- Protocol: TCP
- Port: 22

# pgbouncer (port 6432)
- Allow from: Your app server IPs only
- Protocol: TCP
- Port: 6432

# Postgres (port 5432)
- Allow from: localhost only (127.0.0.1)
- Block all external access
```

### 2. Database Security

**User Permissions**:
```sql
-- Admin user (for backend API)
CREATE USER api_user WITH PASSWORD 'strong_password';
GRANT ALL PRIVILEGES ON DATABASE mechlib TO api_user;

-- Read-only user (for analysts)
CREATE USER analyst_user WITH PASSWORD 'another_password';
GRANT CONNECT ON DATABASE mechlib TO analyst_user;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO analyst_user;
```

**Connection String Security**:
```bash
# NEVER hardcode passwords
# Use environment variables
DATABASE_URL=postgresql://api_user:${DB_PASSWORD}@host:6432/mechlib

# Store in .env file (add to .gitignore!)
DB_PASSWORD=super_secure_password_here
```

### 3. S3 Security

**Backup Bucket - Block Public Access**:
```bash
aws s3api put-public-access-block \
    --bucket mechlib-backups \
    --public-access-block-configuration \
    "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true"
```

**Enable Encryption**:
```bash
aws s3api put-bucket-encryption \
    --bucket mechlib-backups \
    --server-side-encryption-configuration \
    '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
```

### 4. IAM Best Practices

**Use IAM Roles, Not Access Keys**:
```bash
# Attach role to EC2 instance
# EC2 can now access S3 without hardcoded credentials
aws ec2 associate-iam-instance-profile \
    --instance-id i-xxxxxxxxx \
    --iam-instance-profile Name=mechlib-ec2-role
```

**Principle of Least Privilege**:
```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "s3:PutObject",
        "s3:GetObject"
      ],
      "Resource": "arn:aws:s3:::mechlib-backups/*"
    }
  ]
}
```

### 5. Backup Best Practices

**Test Restores Monthly**:
```bash
# Once a month, verify backups work!
# Download backup
aws s3 cp s3://mechlib-backups/daily/latest.sql.gz .

# Create test database
docker exec -it mechlib-postgres psql -U mechlib_admin \
    -c "CREATE DATABASE mechlib_test;"

# Restore
gunzip -c latest.sql.gz | \
    docker exec -i mechlib-postgres psql -U mechlib_admin -d mechlib_test

# Verify
docker exec -it mechlib-postgres psql -U mechlib_admin -d mechlib_test \
    -c "SELECT COUNT(*) FROM images;"

# If successful, drop test DB
docker exec -it mechlib-postgres psql -U mechlib_admin \
    -c "DROP DATABASE mechlib_test;"
```

---

## Connection Information

### Development (Local)
```bash
# When testing locally with Docker
DATABASE_URL=postgresql://postgres:postgres@localhost:5432/mechlib
```

### Production (via pgbouncer)
```bash
# Regular users connect through pgbouncer
DATABASE_URL=postgresql://api_user:${DB_PASSWORD}@ec2-xx-xx-xx-xx.compute-1.amazonaws.com:6432/mechlib

# Python example
import psycopg2
conn = psycopg2.connect(
    host="ec2-xx-xx-xx-xx.compute-1.amazonaws.com",
    port=6432,  # pgbouncer
    database="mechlib",
    user="api_user",
    password=os.getenv("DB_PASSWORD")
)
```

### Admin (Direct to Postgres)
```bash
# Admins can connect directly for maintenance
DATABASE_URL=postgresql://mechlib_admin:${DB_PASSWORD}@ec2-xx-xx-xx-xx.compute-1.amazonaws.com:5432/mechlib

# Only use for:
# - Database maintenance
# - Schema changes
# - Backups
```

---

## Monitoring & Alerts

### Key Metrics to Watch

1. **Backup Success Rate**
   - Metric: `MechlibBackups/BackupSuccess`
   - Alert if: Value = 0 (failure)
   - Action: Email admin immediately

2. **Disk Space**
   - Metric: `AWS/EC2/DiskSpaceUsed`
   - Alert if: > 80% (24 GB / 30 GB)
   - Action: Email warning, plan to add storage

3. **CPU Usage**
   - Metric: `AWS/EC2/CPUUtilization`
   - Alert if: > 90% for 5 minutes
   - Action: Investigate, may need larger instance

4. **Memory Usage**
   - Metric: Custom metric from EC2
   - Alert if: > 90%
   - Action: Investigate, may need larger instance

5. **Database Connections**
   - Metric: Custom from pgbouncer
   - Alert if: > 80 active (80/100)
   - Action: Check for connection leaks

6. **Query Performance**
   - Metric: Custom average query time
   - Alert if: > 500ms average
   - Action: Investigate slow queries, check indexes

---

## Disaster Recovery Procedures

### Scenario 1: Database Corruption

**Steps**:
1. Stop application (prevent further writes)
2. Download latest backup from S3
3. Create new database or drop corrupted one
4. Restore from backup
5. Verify data integrity
6. Resume application

**Commands**:
```bash
# Download latest backup
aws s3 cp s3://mechlib-backups/daily/mechlib_backup_latest.sql.gz .

# Stop application
docker-compose down

# Restore
gunzip -c mechlib_backup_latest.sql.gz | \
    docker exec -i mechlib-postgres psql -U mechlib_admin -d mechlib

# Verify
docker exec -it mechlib-postgres psql -U mechlib_admin -d mechlib \
    -c "SELECT COUNT(*) FROM images;"

# Restart
docker-compose up -d
```

**RTO (Recovery Time Objective)**: 30 minutes
**RPO (Recovery Point Objective)**: 24 hours (daily backups)

---

### Scenario 2: EC2 Instance Failure

**Steps**:
1. Launch new EC2 instance (same size/config)
2. Install Docker
3. Restore docker-compose.yml
4. Download latest backup from S3
5. Restore database
6. Update DNS/IP addresses
7. Test and resume

**Prevention**:
- Keep docker-compose.yml in Git
- Keep init.sql in Git
- Keep backup script in Git
- Document all setup steps (this document!)

**RTO**: 2-4 hours
**RPO**: 24 hours

---

### Scenario 3: Accidental Data Deletion

**Steps**:
1. Identify when deletion occurred
2. Find backup from before deletion
3. Restore to temporary database
4. Extract deleted data
5. Re-insert into production database

**Commands**:
```bash
# Find backup before deletion (e.g., 2 days ago)
aws s3 ls s3://mechlib-backups/daily/

# Download it
aws s3 cp s3://mechlib-backups/daily/mechlib_backup_20241219.sql.gz .

# Restore to temp database
docker exec -it mechlib-postgres psql -U mechlib_admin \
    -c "CREATE DATABASE mechlib_recovery;"

gunzip -c mechlib_backup_20241219.sql.gz | \
    docker exec -i mechlib-postgres psql -U mechlib_admin -d mechlib_recovery

# Extract deleted data
docker exec -it mechlib-postgres psql -U mechlib_admin -d mechlib_recovery \
    -c "COPY (SELECT * FROM images WHERE id IN (1,2,3)) TO STDOUT WITH CSV HEADER;" \
    > deleted_data.csv

# Re-insert into production
# (Write custom script based on data)
```

**RTO**: 1-2 hours
**RPO**: 24 hours

---

## Next Steps

### Immediate Actions (This Week)

1. **Provision AWS Infrastructure**
   - [ ] Create AWS account (if needed)
   - [ ] Launch EC2 instance (t3.small)
   - [ ] Create S3 bucket: mechlib-backups
   - [ ] Set up IAM roles

2. **Set Up Local Development**
   - [ ] Create docker-compose.yml
   - [ ] Create init.sql
   - [ ] Test locally: `docker-compose up -d`
   - [ ] Verify pgvector works

3. **Test OpenAI Embeddings**
   - [ ] Get OpenAI API key
   - [ ] Test embedding generation locally
   - [ ] Verify 1536 dimensions

### Next Week

4. **Deploy to AWS**
   - [ ] SSH into EC2
   - [ ] Install Docker
   - [ ] Deploy docker-compose
   - [ ] Test remote connections

5. **Set Up Backups**
   - [ ] Create backup script
   - [ ] Test backup and restore
   - [ ] Configure cron job
   - [ ] Set up S3 lifecycle

6. **Configure Monitoring**
   - [ ] Enable CloudWatch logs
   - [ ] Create alarms
   - [ ] Test alert notifications

### Following Weeks

7. **Migrate Application**
   - [ ] Update vector_store.py
   - [ ] Migrate from Pinecone (if applicable)
   - [ ] Deploy FastAPI application
   - [ ] Test end-to-end

8. **Production Hardening**
   - [ ] Enable SSL
   - [ ] Security audit
   - [ ] Load testing
   - [ ] Documentation
   - [ ] Team training

---

## Support & Resources

### Documentation
- **pgvector**: https://github.com/pgvector/pgvector
- **OpenAI Embeddings**: https://platform.openai.com/docs/guides/embeddings
- **pgbouncer**: https://www.pgbouncer.org/
- **AWS EC2**: https://docs.aws.amazon.com/ec2/
- **Docker**: https://docs.docker.com/

### Monitoring
- CloudWatch Dashboard: https://console.aws.amazon.com/cloudwatch/
- EC2 Console: https://console.aws.amazon.com/ec2/
- S3 Console: https://console.aws.amazon.com/s3/

### Emergency Contacts
- AWS Support: https://console.aws.amazon.com/support/
- On-call rotation: [To be defined]
- Escalation path: [To be defined]

---

## Appendix: Complete File Examples

### docker-compose.yml
See Phase 2 section

### init.sql
See Core Components section

### backup.sh
See Phase 3 section

### .env.example
```bash
# Database
DB_PASSWORD=your_secure_password_here

# OpenAI
OPENAI_API_KEY=sk-your-key-here

# AWS (if not using IAM roles)
AWS_ACCESS_KEY_ID=your_key
AWS_SECRET_ACCESS_KEY=your_secret
AWS_REGION=us-east-1

# Application
DATABASE_URL=postgresql://mechlib_admin:${DB_PASSWORD}@localhost:6432/mechlib
```

---

**Document Version**: 1.0
**Last Updated**: December 21, 2024
**Status**: Ready for Implementation
