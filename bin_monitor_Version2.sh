#!/bin/bash
# Monitor API processor performance and errors

LOG_FILE="/var/log/postfix-api-sender.log"

echo "=== Postfix API Processor Status ==="
echo ""

# Check if log exists
if [ ! -f "$LOG_FILE" ]; then
    echo "✗ Log file not found: $LOG_FILE"
    exit 1
fi

# Statistics for last hour
echo "Statistics (last hour):"
since_time=$(date -d '1 hour ago' '+%Y-%m-%d %H:%M:%S' 2>/dev/null || date -v-1H '+%Y-%m-%d %H:%M:%S')

success_count=$(grep "Email sent successfully" "$LOG_FILE" 2>/dev/null | \
    awk -v since="[$since_time" '$0 > since' | wc -l)
echo "  Successful: $success_count"

tempfail_count=$(grep "will retry" "$LOG_FILE" 2>/dev/null | \
    awk -v since="[$since_time" '$0 > since' | wc -l)
echo "  Temp failures: $tempfail_count"

permfail_count=$(grep "permanent failure" "$LOG_FILE" 2>/dev/null | \
    awk -v since="[$since_time" '$0 > since' | wc -l)
echo "  Permanent failures: $permfail_count"

token_refresh=$(grep "Token fetched successfully" "$LOG_FILE" 2>/dev/null | \
    awk -v since="[$since_time" '$0 > since' | wc -l)
echo "  Token refreshes: $token_refresh"

echo ""
echo "Postfix queue:"
postqueue -p 2>/dev/null | tail -n 1 || echo "  (postqueue not available)"

echo ""
echo "Recent errors (last 10):"
grep "ERROR\|✗" "$LOG_FILE" 2>/dev/null | tail -n 10 || echo "  No recent errors"

echo ""
echo "Token status:"
if [ -f /dev/shm/postfix-api-token-timestamp ]; then
    token_time=$(cat /dev/shm/postfix-api-token-timestamp)
    current_time=$(date +%s)
    token_age=$((current_time - token_time))
    echo "  Token age: $token_age seconds"
    if [ $token_age -lt 1500 ]; then
        echo "  Status: ✓ Valid"
    else
        echo "  Status: ⚠ Needs refresh"
    fi
else
    echo "  Status: ✗ No cached token"
fi

echo ""
echo "=== End Status ==="