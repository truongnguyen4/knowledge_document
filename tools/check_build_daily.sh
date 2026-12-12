#!/usr/bin/env bash
# Check the 5 latest builds of job Luca, stop at the first one on branch "dev".
# If that build FAILED, save its console log to logs/.

JENKINS_URL="https://cldeujenk201.dl.net"
JOB="Luca"
BRANCH="dev"
AUTH_FILE="$HOME/.jenkins_auth"
LOG_DIR="$(dirname "$0")/logs"

unset JENKINS_USER_ID JENKINS_API_TOKEN   # CLI aborts if only one of them is set

jcli() {
    jenkins-cli -s "$JENKINS_URL" -auth "@$AUTH_FILE" "$@"
}

api() {
    curl -gsS -u "$(cat "$AUTH_FILE")" "$JENKINS_URL/job/$JOB/$1"
}

last=$(api "lastBuild/buildNumber")

for n in $(seq "$last" -1 $((last - 4))); do
    info=$(api "$n/api/json?tree=result,actions[parameters[name,value]]")
    branch=$(echo "$info" | jq -r '.actions[].parameters[]? | select(.name == "DL_MANIFEST_REVISION") | .value')
    result=$(echo "$info" | jq -r '.result')   # null = still running
    echo "#$n  $branch  $result"

    if [[ "$branch" == "$BRANCH" ]]; then
        if [[ "$result" == "FAILURE" ]]; then
            mkdir -p "$LOG_DIR"
            log="$LOG_DIR/${JOB}_$n.log"
            # sed strips the hidden "ha://..." annotations Pipeline puts in the log
            jcli console "$JOB" "$n" | sed 's/\x1b\[8mha:[^\x1b]*\x1b\[0m//g' > "$log"
            echo "Saved log: $log"
        fi
        break
    fi
done
