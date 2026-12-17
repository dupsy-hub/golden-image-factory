#!/usr/bin/env bash
# Keeps the newest KEEP images of one app and deletes the older ones, with
# their snapshots, so storage costs stay flat.
#
# Usage: scripts/prune-amis.sh APP [KEEP]
#   KEEP defaults to 2. Set DRY_RUN=true to only list what would go.
set -euo pipefail

app=${1:?usage: prune-amis.sh APP [KEEP]}
keep=${2:-2}
region=${AWS_REGION:-us-east-1}
dry_run=${DRY_RUN:-false}

# Oldest first. Only images this pipeline made, for this app.
mapfile -t images < <(
  aws ec2 describe-images --region "$region" --owners self --include-deprecated \
    --filters "Name=tag:ManagedBy,Values=golden-image-factory" "Name=tag:App,Values=$app" \
    --query 'sort_by(Images, &CreationDate)[].ImageId' --output text |
    tr '\t' '\n' | sed '/^$/d'
)

count=${#images[@]}
if ((count <= keep)); then
  echo "Nothing to prune: $count image(s) of $app, keeping $keep."
  exit 0
fi

for image in "${images[@]:0:count-keep}"; do
  snapshots=$(aws ec2 describe-images --region "$region" --image-ids "$image" \
    --query 'Images[0].BlockDeviceMappings[].Ebs.SnapshotId' --output text)

  if [[ $dry_run == true ]]; then
    echo "Would delete $image and snapshot(s) $snapshots"
    continue
  fi

  echo "Deleting $image and snapshot(s) $snapshots"
  aws ec2 deregister-image --region "$region" --image-id "$image"
  for snapshot in $snapshots; do
    aws ec2 delete-snapshot --region "$region" --snapshot-id "$snapshot"
  done
done
