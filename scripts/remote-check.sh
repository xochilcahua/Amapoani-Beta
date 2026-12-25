#!/usr/bin/env bash
# Test one committed branch on a second computer over SSH. Checks run one at a time.
#   CHECK_HOST=<ssh name> CHECK_CMD='make test' remote-check.sh <branch>
# Needs git, bash and key-based SSH login on the other computer. Use an account without admin rights.
set -euo pipefail
branch=${1:?usage: remote-check.sh <branch>}
host=${CHECK_HOST:?set CHECK_HOST to an SSH host name}
cmd=${CHECK_CMD:?set CHECK_CMD to the build and test command}
root=$(git rev-parse --show-toplevel)
name=${CHECK_NAME:-$(basename "$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")")}
[[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "set CHECK_NAME to letters, digits, dot, dash or underscore"; exit 2; }
sha=$(git -C "$root" rev-parse "$branch^{commit}")
ref=check-$sha-$$-$RANDOM
ssh "$host" "mkdir -p ~/checks/$name && cd ~/checks/$name && { mkdir repo.git 2>/dev/null && git init -q --bare repo.git; n=0; until git --git-dir=repo.git rev-parse 2>/dev/null; do n=\$((n+1)); [ \$n -lt 20 ] || exit 1; sleep 0.5; done; }"
git -C "$root" push -q -f "$host:checks/$name/repo.git" "$sha:refs/heads/$ref"
ssh "$host" "bash -s -- $(printf '%q ' "$name" "$sha" "$cmd" "$ref")" <<'REMOTE'
set -uo pipefail
cd ~/checks/"$1" || exit 1
sha=$2; cmd=$3; ref=$4
until mkdir lock 2>/dev/null; do
  if [ -f lock/pid ] && ! kill -0 "$(cat lock/pid)" 2>/dev/null; then rm -rf lock; continue; fi
  sleep 5
done
echo $$ > lock/pid
trap 'rm -rf ~/checks/"'"$1"'"/lock' EXIT
[ -d work ] || git init -q work || exit 1
cd work && git fetch -q ../repo.git "$ref" && git checkout -q -f --detach "$sha" || exit 1
start=$(date +%s)
bash -c "$cmd" > ../last.log 2>&1 < /dev/null; rc=$?
[ $rc = 0 ] || tail -40 ../last.log
git -C ../repo.git update-ref -d "refs/heads/$ref"
echo "remote-check: $([ $rc = 0 ] && echo success || echo failure) $sha $(( $(date +%s) - start )) s"
exit $rc
REMOTE
