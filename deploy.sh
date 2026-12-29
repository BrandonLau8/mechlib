#!/bin/bash
# Deployment script for mechlib application
# Deploys code and restarts services on EC2

set -e  # Exit on any error

echo "Starting deployment..."

# Change to terraform directory to get outputs
cd "$(dirname "$0")/terraform"

# Get EC2 IP from Terraform output
echo "Getting EC2 IP address..."
EC2_IP=$(terraform output -raw ec2_public_ip 2>/dev/null || echo "")

if [ -z "$EC2_IP" ]; then
  echo "Error: Could not get EC2 IP. Make sure Terraform is applied."
  exit 1
fi

# SSH key path
KEY_PATH="$HOME/.ssh/mechlib-key.pem"

if [ ! -f "$KEY_PATH" ]; then
  echo "Error: SSH key not found at $KEY_PATH"
  exit 1
fi

echo "Deploying to EC2: $EC2_IP"

# Go back to project root
cd ..

# Get git repository URL (customize this)
GIT_REPO="${GIT_REPO:-git@github.com:yourusername/mechlib.git}"
GIT_BRANCH="${GIT_BRANCH:-main}"

echo "Pulling latest code from git..."
ssh -i "$KEY_PATH" -o StrictHostKeyChecking=no ubuntu@$EC2_IP << ENDSSH
  set -eo pipefail

  # Clone repo if it doesn't exist, otherwise pull latest
  if [ ! -d "/opt/mechlib/.git" ]; then
    echo "Cloning repository..."
    git clone -b $GIT_BRANCH $GIT_REPO /opt/mechlib
  else
    echo "Pulling latest changes..."
    cd /opt/mechlib
    git fetch origin
    git reset --hard origin/$GIT_BRANCH
  fi

  cd /opt/mechlib

  # These hold credentials, so they are gitignored and must be created on the server once
  for f in init.sql pgbouncer.ini userlist.txt; do
    if [ ! -f "docker/\$f" ]; then
      echo "Error: /opt/mechlib/docker/\$f is missing. See Quick Start in README.md."
      exit 1
    fi
  done

  # Fetch secrets (a JSON object) and convert them to the KEY='value' lines Compose reads.
  # Written to a temp file first so a failed fetch leaves the working .env in place.
  echo "Fetching secrets from AWS Secrets Manager..."
  umask 077
  aws secretsmanager get-secret-value \
    --secret-id mechlib/dev/env \
    --query SecretString \
    --output text | jq -r 'to_entries[] | "\(.key)=\(.value | @sh)"' > backend/.env.tmp
  mv backend/.env.tmp backend/.env

  # --env-file supplies the PSQL_* values that compose.yaml interpolates
  echo "Restarting Docker containers..."
  cd docker
  docker compose --env-file ../backend/.env down
  BIND_ADDR=0.0.0.0 docker compose --env-file ../backend/.env up -d --build

  echo "Deployment successful!"
ENDSSH

echo "Deployment complete!"
echo "Check logs with: ssh -i $KEY_PATH ubuntu@$EC2_IP 'docker logs -f mechlib-api'"
