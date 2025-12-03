#!/bin/bash

# Where to log incoming requests
LOGFILE="/tmp/health_requests.log"

# Log headers
echo "=== $(date) ===" >> "$LOGFILE"
while read line
do
    [[ "$line" = $'\r' ]] && break
    echo "$line" >> "$LOGFILE"
done < <(env | grep -E '^HTTP_' | sed 's/^/Header: /')

# Log request body (if any)
CONTENT_LENGTH=${CONTENT_LENGTH:-0}
if [ "$CONTENT_LENGTH" -gt 0 ]; then
    read -n "$CONTENT_LENGTH" BODY
    echo "Body: $BODY" >> "$LOGFILE"
fi

echo "-------------" >> "$LOGFILE"

# Return OK response
echo "Content-Type: text/plain"
echo ""
echo "OK"
