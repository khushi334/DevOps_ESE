#!/bin/bash
# GitHub Actions helper: look up this deployment's AWS resources by name and export them to
# later workflow steps ($GITHUB_ENV). These are the same variables CodeBuild receives from
# Terraform (local.traffic_env and the deploy project's variables in terraform/cicd.tf), so
# pipeline/deploy-idle.sh and pipeline/switch-traffic.sh run unchanged in GitHub Actions.
# Values are resource names/ARNs, not secrets.
set -euo pipefail

name="${PROJECT_NAME:-uc03-bf}"
: "${AWS_REGION:?AWS_REGION must be set}"
: "${GITHUB_ENV:?run this inside GitHub Actions}"

fail() { echo "[github-env] ERROR: $*" >&2; exit 1; }

alb="$(aws elbv2 describe-load-balancers --names "${name}-alb" \
  --query 'LoadBalancers[0].[LoadBalancerArn,DNSName]' --output text)" || fail "load balancer ${name}-alb not found"
alb_arn="${alb%%$'\t'*}"
alb_dns="${alb##*$'\t'}"

listener() {
  aws elbv2 describe-listeners --load-balancer-arn "$alb_arn" \
    --query "Listeners[?Port==\`$1\`].ListenerArn | [0]" --output text
}
target_group() {
  aws elbv2 describe-target-groups --names "${name}-$1-tg" \
    --query 'TargetGroups[0].TargetGroupArn' --output text
}
account="$(aws sts get-caller-identity --query Account --output text)"

values=(
  "LIVE_LISTENER_ARN=$(listener 80)"
  "TEST_LISTENER_ARN=$(listener 8080)"
  "TG_BLUE_ARN=$(target_group blue)"
  "TG_GREEN_ARN=$(target_group green)"
  "ALB_DNS=${alb_dns}"
  "TEST_PORT=8080"
  "CODEDEPLOY_APP=${name}-app"
  "DG_BLUE=${name}-blue"
  "DG_GREEN=${name}-green"
  "RELEASE_BUCKET=${name}-artifacts-${account}-${AWS_REGION}"
)
for pair in "${values[@]}"; do
  case "${pair#*=}" in ""|None) fail "could not resolve ${pair%%=*}" ;; esac
  echo "$pair" >> "$GITHUB_ENV"
  echo "[github-env] ${pair%%=*} resolved"
done
