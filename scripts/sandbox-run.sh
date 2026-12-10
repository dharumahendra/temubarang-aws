#!/bin/bash
# Deploy + seluruh pengujian dari EC2 deployer, lalu unggah log & bukti ke bucket S3
# temubarang-evidence-<account> (privat) agar bisa dibaca lewat Console dan disalin ke repo.
#   MODE=all (default) | deploy | tests | cleanup
set -x
export HOME=/root AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=""
export PATH=/usr/local/bin:$PATH
cd /root/temubarang-aws || exit 1
MODE=${MODE:-all}
URL=${ARTIFACT_URL:-https://github.com/dharumahendra/temubarang-aws/releases/download/v1.1.0/temubarang-app.tar.gz}
ACCT=$(aws sts get-caller-identity --query Account --output text)
EVB="temubarang-evidence-$ACCT"
aws s3api head-bucket --bucket "$EVB" 2>/dev/null || {
  aws s3api create-bucket --bucket "$EVB"
  aws s3api put-public-access-block --bucket "$EVB" --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
}
put() { aws s3 cp "$1" "s3://$EVB/$2" --content-type "text/plain; charset=utf-8" --only-show-errors; }
status() { echo "$(date -u +%FT%TZ) $*" >> /root/status.txt; put /root/status.txt status.txt; }

bundle() {
  local out=/root/evidence-bundle.txt
  : > "$out"
  for f in docs/evidence/*.md; do printf '\n=====FILE: %s\n' "$f" >> "$out"; cat "$f" >> "$out"; done
  put "$out" evidence-bundle.txt
  tar -czf /root/evidence-raw.tgz docs/evidence
  aws s3 cp /root/evidence-raw.tgz "s3://$EVB/evidence-raw.tgz" --only-show-errors
}

stack_status() { aws cloudformation describe-stacks --stack-name temubarang --query 'Stacks[0].StackStatus' --output text 2>/dev/null; }

if [ "$MODE" = all ] || [ "$MODE" = deploy ]; then
  # Stack gagal dari percobaan sebelumnya -> hapus dulu (resource yang tidak boleh dihapus lab di-retain)
  for i in $(seq 1 90); do st=$(stack_status); case "$st" in *_IN_PROGRESS) sleep 10;; *) break;; esac; done
  case "$st" in
    ROLLBACK_COMPLETE|ROLLBACK_FAILED|DELETE_FAILED|CREATE_FAILED)
      status "hapus stack gagal sebelumnya ($st)"
      aws cloudformation delete-stack --stack-name temubarang
      for i in $(seq 1 60); do st=$(stack_status); [ -z "$st" ] || [ "$st" = DELETE_FAILED ] && break; sleep 10; done
      if [ "$st" = DELETE_FAILED ]; then
        keep=$(aws cloudformation describe-stack-resources --stack-name temubarang --query "StackResources[?ResourceStatus=='DELETE_FAILED'].LogicalResourceId" --output text)
        aws cloudformation delete-stack --stack-name temubarang --retain-resources $keep
        aws cloudformation wait stack-delete-complete --stack-name temubarang
      fi
      status "stack lama terhapus: $(stack_status)";;
  esac
  status "deploy mulai"
  pwsh -NoProfile -File scripts/deploy.ps1 -ArtifactUrl "$URL" -SsmSecrets -NoDbParamGroup > /root/deploy.log 2>&1; rc=$?
  put /root/deploy.log deploy.log
  status "deploy selesai rc=$rc"
  [ $rc -ne 0 ] && { aws cloudformation describe-stack-events --stack-name temubarang --max-items 40 --output text > /root/events.txt 2>&1; put /root/events.txt stack-events.txt; exit 1; }
fi

if [ "$MODE" = all ] || [ "$MODE" = tests ]; then
  status "npm ci (unit test)"
  (cd app && npm ci --no-audit --no-fund --loglevel=error) > /root/npm.log 2>&1
  status "tes mulai"
  pwsh -NoProfile -File scripts/run-all-tests.ps1 > /root/tests.log 2>&1; rc=$?
  put /root/tests.log tests.log
  bundle
  status "tes selesai rc=$rc"
fi

# Ulang sebagian: uji keamanan infra + skenario kegagalan tertentu (SCENARIOS="C,D,E")
if [ "$MODE" = retest ]; then
  status "retest mulai (infra + skenario ${SCENARIOS:-C,D,E})"
  [ -d app/node_modules ] || (cd app && npm ci --no-audit --no-fund --loglevel=error) > /root/npm.log 2>&1
  {
    pwsh -NoProfile -File scripts/test-security-infra.ps1
    pwsh -NoProfile -Command "& ./scripts/test-failure-recovery.ps1 -Scenarios $(echo "${SCENARIOS:-C,D,E}" | sed "s/[^A-E,]//g")"
  } > /root/tests-retest.log 2>&1; rc=$?
  put /root/tests-retest.log tests-retest.log
  bundle
  status "retest selesai rc=$rc"
fi

if [ "$MODE" = cleanup ]; then
  status "cleanup mulai"
  pwsh -NoProfile -File scripts/cleanup.ps1 -Force > /root/cleanup.log 2>&1; rc=$?
  put /root/cleanup.log cleanup.log
  status "cleanup selesai rc=$rc"
fi
status "SELESAI mode=$MODE"
