#!/usr/bin/env bash
# Points the Coolify application at a commit's image in GHCR, deploys it and waits until it
# is live. Needs curl, jq, docker, read access to the image, COOLIFY_TOKEN, COOLIFY_APP_UUID,
# DEPLOY_HOST, and GITHUB_REPOSITORY (<owner>/<repo>), which names the image.
set -euo pipefail

sha=${1:?usage: deploy.sh <full commit sha>}
[[ $sha =~ ^[0-9a-f]{40}$ ]] || { echo "Expected a full commit SHA, got: $sha"; exit 1; }
: "${COOLIFY_TOKEN:?}" "${COOLIFY_APP_UUID:?}" "${DEPLOY_HOST:?}" "${GITHUB_REPOSITORY:?}"
# GHCR takes lower case only. The same in .github/workflows/cd.yml
image=ghcr.io/${GITHUB_REPOSITORY,,}

# coolify <method> <path> [curl option...] prints the response, or an error on stderr
coolify() {
  local method=$1 path=$2 response
  shift 2
  response=$(curl --silent --show-error --max-time 30 --request "$method" \
    --header "Authorization: Bearer $COOLIFY_TOKEN" \
    --header "Accept: application/json" \
    "$@" "https://app.coolify.io/api/v1$path") ||
    { echo "Coolify: $method $path failed: $response" >&2; return 1; }
  echo "$response"
}

# First, so a missing image leaves the application as it was
docker buildx imagetools inspect "$image:$sha" > /dev/null

coolify PATCH "/applications/$COOLIFY_APP_UUID" --fail-with-body \
  --header "Content-Type: application/json" \
  --data "{\"docker_registry_image_tag\": \"$sha\"}" > /dev/null

# Without force, Coolify answers with a deployment that is already running, if there is one,
# and that may have started with the previous tag. There is nothing to rebuild
response=$(coolify POST "/deploy?uuid=$COOLIFY_APP_UUID&force=true" --fail-with-body)
deployment=$(jq --raw-output '.deployments[0].deployment_uuid // empty' <<< "$response")
[[ -n $deployment ]] || { echo "Coolify didn't queue the deployment: $response"; exit 1; }
echo "Coolify queued deployment $deployment"

# Only the status is printed: the response can hold the deployment's logs, and ours are public
deadline=$((SECONDS + 900))
status=
until [[ $status == finished ]]; do
  if ((SECONDS > deadline)); then
    echo "Deployment $deployment is still $status after 15 minutes; see its logs in Coolify"
    exit 1
  fi
  sleep 5
  previous=$status
  # Not --fail-with-body: with --retry, the body of each failed attempt would precede the JSON
  status=$(coolify GET "/deployments/$deployment" --fail --retry 5 --retry-connrefused | jq --raw-output .status)
  [[ $status == "$previous" ]] || echo "Deployment $deployment: $status"
  case $status in
    queued | in_progress | finished) ;;
    *) echo "The deployment did not finish; see its logs in Coolify"; exit 1 ;;
  esac
done

deadline=$((SECONDS + 120))
until [[ $(curl --silent --max-time 10 "https://$DEPLOY_HOST/health/live") == ok ]]; do
  if ((SECONDS > deadline)); then
    echo "https://$DEPLOY_HOST/health/live doesn't answer ok, 2 minutes after the deployment"
    exit 1
  fi
  sleep 5
done
echo "https://$DEPLOY_HOST is healthy on $sha"
