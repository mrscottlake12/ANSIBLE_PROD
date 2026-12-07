#!/usr/bin/env bash
set -euo pipefail

SPECS_FILE="${1:-aws-infra-specs.json}"
KEY_NAME="${2:-}"
SUBNET_ID="${3:-}"
INVENTORY_FILE="inventory.ini"

if [[ ! -f "$SPECS_FILE" ]]; then
  echo "Error: Specs file '$SPECS_FILE' not found."
  echo "Usage: ./rebuild.sh <specs-file.json> <ec2-key-pair-name> [subnet-id]"
  exit 1
fi

if [[ -z "$KEY_NAME" ]]; then
  echo "Error: EC2 Key Pair name is required."
  echo "Usage: ./rebuild.sh <specs-file.json> <ec2-key-pair-name> [subnet-id]"
  exit 1
fi

for cmd in aws jq; do
  if ! command -v "$cmd" &> /dev/null; then
    echo "Error: '$cmd' is required but not installed."
    exit 1
  fi
done

INSTANCES=$(jq -c '[.[][] | select(. != null)]' "$SPECS_FILE")
COUNT=$(echo "$INSTANCES" | jq 'length')

if [[ "$COUNT" -eq 0 ]]; then
  echo "No instances found in $SPECS_FILE."
  exit 1
fi

echo "Found $COUNT instance(s) to rebuild."
echo "[aws_lab]" > "$INVENTORY_FILE"
LAUNCHED_IDS=()

for i in $(seq 0 $((COUNT - 1))); do
  SPEC=$(echo "$INSTANCES" | jq -c ".[$i]")

  INSTANCE_TYPE=$(echo "$SPEC" | jq -r '.Type')
  IMAGE_ID=$(echo "$SPEC" | jq -r '.Image')
  SG_IDS=$(echo "$SPEC" | jq -r '[.SG[].GroupId] | join(" ")')
  NAME_TAG=$(echo "$SPEC" | jq -r '(.Tags // [] | map(select(.Key=="Name")) | .[0].Value) // "rebuilt-lab-node"')

  TAG_SPECS=$(echo "$SPEC" | jq -r '
    (.Tags // [])

    | map(select(.Key | startswith("aws:") | not))
    | map("{Key=\(.Key),Value=\(.Value)}")
    | join(",")
  ')

  echo "Launching '$NAME_TAG' ($INSTANCE_TYPE | $IMAGE_ID)..."

  RUN_ARGS=(
    --image-id "$IMAGE_ID"
    --instance-type "$INSTANCE_TYPE"
    --key-name "$KEY_NAME"
    --security-group-ids $SG_IDS
    --query "Instances[0].InstanceId"
    --output text
  )

  [[ -n "$SUBNET_ID" ]] && RUN_ARGS+=(--subnet-id "$SUBNET_ID")
  [[ -n "$TAG_SPECS" ]] && RUN_ARGS+=(--tag-specifications "ResourceType=instance,Tags=[$TAG_SPECS]")

  NEW_ID=$(aws ec2 run-instances "${RUN_ARGS[@]}")
  LAUNCHED_IDS+=("$NEW_ID")
  echo "  -> Launched Instance ID: $NEW_ID"
done

echo "Waiting for instances to reach 'running' state..."
aws ec2 wait instance-running --instance-ids "${LAUNCHED_IDS[@]}"

for ID in "${LAUNCHED_IDS[@]}"; do
  PUBLIC_IP=$(aws ec2 describe-instances \
    --instance-ids "$ID" \
    --query "Reservations[0].Instances[0].PublicIpAddress" \
    --output text)

  NODE_NAME=$(aws ec2 describe-instances \
    --instance-ids "$ID" \
    --query "Reservations[0].Instances[0].Tags[?Key=='Name'].Value |" \
    --output text)

  echo "${NODE_NAME:-$ID} ansible_host=${PUBLIC_IP} ansible_user=ec2-user" >> "$INVENTORY_FILE"
done

echo "Rebuild complete! Generated $INVENTORY_FILE:"
cat "$INVENTORY_FILE"
