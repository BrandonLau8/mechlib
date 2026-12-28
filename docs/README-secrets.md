# AWS Secrets Manager Setup

## Step 1: Create your secrets.json file

Copy the template and fill in your actual values:

```bash
cp secrets.json.template secrets.json
```

Edit `secrets.json` with your actual credentials:

```json
{
  "AWS_S3_BUCKET": "mechlib-images-prod",
  "AWS_REGION": "us-east-1",
  "PSQL_HOST": "pgbouncer",
  "PSQL_PORT": "6432",
  "PSQL_DATABASE": "mechlib",
  "PSQL_USER": "mechlib_user",
  "PSQL_PASSWORD": "your-actual-password",
  "EMBEDDING_PROVIDER": "ollama",
  "EMBEDDING_MODEL": "nomic-embed-text",
  "OPENAI_API_KEY": "your-openai-key-if-using",
  "GEMINI_API_KEY": "your-gemini-key-if-using",
  "GOOGLE_CLIENT_ID": "your-client-id.apps.googleusercontent.com",
  "JWT_SECRET_KEY": "generate-with-openssl-rand-hex-32",
  "JWT_ALGORITHM": "HS256",
  "JWT_EXPIRATION_HOURS": "24",
  "LANGSMITH_API_KEY": "your-langsmith-key-if-using",
  "LANGSMITH_TRACING": "true"
}
```

`JWT_SECRET_KEY` is required: the API refuses to start if it is empty or still the sample value. Generate one with `openssl rand -hex 32`.

Leave `AWS_PROFILE` out. EC2 has no AWS profiles, so setting it makes S3 access fail with `ProfileNotFound`; without it, the API uses the server's IAM role.

## Step 2: Apply Terraform to create the secret

```bash
terraform apply
```

This creates the AWS Secrets Manager secret with a placeholder value.

## Step 3: Update the secret with your actual values

After Terraform creates the secret, update it with your actual values:

```bash
aws secretsmanager update-secret \
  --secret-id mechlib/dev/env \
  --secret-string file://secrets.json
```

Or get the exact command from Terraform output:

```bash
terraform output update_secrets_command
```

## Step 4: Verify the secret was created

```bash
aws secretsmanager get-secret-value \
  --secret-id mechlib/dev/env \
  --query SecretString \
  --output text | jq
```

## Important Security Notes

1. **Never commit secrets.json** - It's already in .gitignore
2. The `secrets.json.template` file is safe to commit (contains no real credentials)
3. Store your actual `secrets.json` securely (password manager, encrypted storage)
4. After uploading to AWS Secrets Manager, you can delete the local `secrets.json` file

## Retrieving Secrets in Your Application

Your EC2 instance will retrieve these secrets using the IAM role attached to it:

```python
import boto3
import json

def get_secrets():
    client = boto3.client('secretsmanager', region_name='us-east-1')
    response = client.get_secret_value(SecretId='mechlib/dev/env')
    return json.loads(response['SecretString'])

secrets = get_secrets()
# Access like: secrets['PSQL_PASSWORD']
```

## Updating Secrets

When you need to change a secret value:

1. Edit your local `secrets.json`
2. Run the update command again:
   ```bash
   aws secretsmanager update-secret \
     --secret-id mechlib/dev/env \
     --secret-string file://secrets.json
   ```

Thanks to the `ignore_changes` lifecycle rule in Terraform, this won't be overwritten on the next `terraform apply`.
