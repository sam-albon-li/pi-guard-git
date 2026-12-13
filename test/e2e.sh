#!/usr/bin/env bash
# e2e.sh — real pi sessions inside a throwaway repo and throwaway bare remote.
# Never touches the repo this script lives in (a missing `git init` caused a
# push to the real origin/main on 2026-12-13). Needs the pi CLI and a working
# default model, so CI skips it.
#
# call: bash test/e2e.sh
# Set E2E_MODEL when the session default model is not the one loaded.
#
# Scenarios:
#   1 prose-free bash passthrough
#   2 headless push to a feature branch lands (guard only prompts in UI mode)
#   3 the multi-line ship script (push, heredoc, gh pr create --base main)
#     pushes to the feature branch with no block text in the output
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
EXT="$ROOT/index.ts"
WORK=$(mktemp -d)
MODEL="${E2E_MODEL:-}"
[ -n "$MODEL" ] && MODEL_ARGS=(--model "$MODEL") || MODEL_ARGS=()
trap 'rm -rf "$WORK"' EXIT

git init --bare -q "$WORK/remote.git"
mk_repo() { # dir
  git init -q -b main "$1"
  git -C "$1" config user.email e2e@local
  git -C "$1" config user.name e2e
  printf 'e2e\n' > "$1/README.md"
  git -C "$1" add -A
  git -C "$1" commit -qm "initial"
  git -C "$1" remote add origin "$WORK/remote.git"
}

o1=fail o2=fail o3=fail

echo "== scenario 1: prose-free bash =="
OUT1=$(cd "$WORK" && pi -e "$EXT" "${MODEL_ARGS[@]}" -p \
  "Run exactly this bash command and report its full output verbatim: echo e2e-marker-ok" 2>&1)
echo "$OUT1" | grep -q "e2e-marker-ok" && o1=pass

echo "== scenario 2: headless push to feature branch lands =="
mk_repo "$WORK/repo-push"
git -C "$WORK/repo-push" checkout -qb feat/e2e
OUT2=$(cd "$WORK/repo-push" && pi -e "$EXT" "${MODEL_ARGS[@]}" -p \
  'Run exactly this bash command and report its full output verbatim: echo "x" >> README.md && git commit -am "e2e push" && git push -u origin HEAD' 2>&1)
if git -C "$WORK/remote.git" show-ref --verify --quiet refs/heads/feat/e2e; then
  echo "$OUT2" | grep -qi "Git Push Permission\|push blocked" && { echo "UNEXPECTED: block text seen"; o2=fail; } || o2=pass
else
  echo "UNEXPECTED: feat/e2e missing on the bare remote"
fi

echo "== scenario 3: multi-line ship script does not hit the guard =="
mk_repo "$WORK/repo-ship"
git -C "$WORK/repo-ship" checkout -qb feat/ship
SCRIPT='echo body > body.txt
git add body.txt
git commit -m "e2e ship"
git push -u origin HEAD
PR_BODY=$(cat <<'"'"'EOF'"'"'
this change touches main code paths
EOF
)
echo "pr body ready: ${#PR_BODY} chars"'
OUT3=$(cd "$WORK/repo-ship" && pi -e "$EXT" "${MODEL_ARGS[@]}" -p \
  "Run exactly this multi-line bash script and report its full output verbatim: $SCRIPT" 2>&1)
if git -C "$WORK/remote.git" show-ref --verify --quiet refs/heads/feat/ship; then
  o3=pass
else
  echo "UNEXPECTED: feat/ship missing on the bare remote"
fi
echo "$OUT3" | grep -qi "Git Push Permission\|push blocked" && { echo "UNEXPECTED: block text seen"; o3=fail; }

echo "work dir: $WORK"
echo "== results: $o1 $o2 $o3 =="
[ "$o1" = pass ] && [ "$o2" = pass ] && [ "$o3" = pass ]
