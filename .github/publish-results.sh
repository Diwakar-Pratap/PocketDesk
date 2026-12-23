#!/bin/bash
# Puts a job's results and screenshots on a branch of their own: publish-results.sh <branch> <token>
cd out || exit 0
grep -E "^(ok|FAIL|PASS|Monitor|Site|Speed)|error:|Test Case.*(passed|failed)|Executed|SUCCEEDED|FAILED|PocketDesk input error|Fatal error" full.log | awk '!seen[$0]++' > summary.txt
tail -250 full.log > tail.txt
rm -f full.log
git init -q -b "$1"
git add -A
git -c user.name=ci -c user.email=ci@users.noreply.github.com commit -qm "Results for $GITHUB_SHA"
git push -qf "https://x-access-token:$2@github.com/$GITHUB_REPOSITORY" "$1"
