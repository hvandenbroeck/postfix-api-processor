#!/bin/bash
# Synchronous email processing - called by Postfix for each email
# Returns proper exit codes for Postfix to handle

set -euo pipefail

# Configuration - can be overridden by environment or config file
CONFIG_FILE="${CONFIG_FILE:-/etc/postfix-api-processor/config}"
[ -f "$CONFIG_FILE" ] && source "$CONFIG_FILE"

API_ENDPOINT="${API_ENDPOINT:-https://api.example.com/emails}"
SAML_TOKEN_ENDPOINT="${SAML_TOKEN_ENDPOINT:-https://auth.example.com/token}"
CLIENT_ID="${CLIENT_ID:-}"
CLIENT_SECRET="${CLIENT_SECRET:-}"

# Token storage (in-memory tmpfs for security)
TOKEN_CACHE="/dev/shm/postfix-api-token"
TOKEN_TIMESTAMP="/dev/shm/postfix-api-token-timestamp"
TOKEN_LOCK="/dev/shm/postfix-api-token. lock"

LOG_FILE="${LOG_FILE:-/var/log/postfix-api-sender.log}"

# Postfix exit codes
EX_OK=0           # Success - email delivered
EX_TEMPFAIL=75    # Temporary failure - Postfix will retry
EX_UNAVAILABLE=69 # Service unavailable - Postfix will retry
EX_SOFTWARE=70    # Internal software error - Postfix will retry
EX_NOPERM=77      # Permission denied - permanent failure

# Token validity settings
TOKEN_VALIDITY=1800    # 30 minutes
TOKEN_REFRESH=1500     # Refresh after 25 minutes (5 min buffer)

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] PID:$$ $*" >> "$LOG_FILE"
}

# Atomic file locking for token operations
lock_token() {
    exec 200>"$TOKEN_LOCK"
    flock -x -w 5 200 || {
        log "ERROR: Cannot acquire token lock"
        return 1
    }
}

unlock_token() {
    flock -u 200 2>/dev/null || true
}

# Get or refresh SAML token with caching
get_token() {
    local current_time=$(date +%s)
    local token_time=0
    local token=""
    
    # Acquire lock for token operations
    lock_token || return 1
    
    # Check if token exists and is valid
    if [ -f "$TOKEN_TIMESTAMP" ] && [ -f "$TOKEN_CACHE" ]; then
        token_time=$(cat "$TOKEN_TIMESTAMP" 2>/dev/null || echo 0)
        local token_age=$((current_time - token_time))
        
        # Token still valid
        if [ $token_age -lt $TOKEN_REFRESH ]; then
            token=$(cat "$TOKEN_CACHE" 2>/dev/null)
            if [ -n "$token" ] && [ "$token" != "null" ]; then
                unlock_token
                echo "$token"
                return 0
            fi
        fi
    fi
    
    # Fetch new token
    log "Fetching new SAML token..."
    
    local response
    local curl_exit
    
    response=$(curl -s -w "\n%{http_code}" \
        -X POST "$SAML_TOKEN_ENDPOINT" \
        -H "Content-Type: application/json" \
        -d '{"client_id":"'${CLIENT_ID}'","client_secret":"'${CLIENT_SECRET}'"}' \
        --connect-timeout 10 \
        --max-time 30 \
        2>&1) || curl_exit=$?
    
    if [ -n "${curl_exit:-}" ]; then
        log "ERROR: Token fetch failed (curl exit: $curl_exit)"
        unlock_token
        return 1
    fi
    
    local http_code=$(echo "$response" | tail -n1)
    local body=$(echo "$response" | sed '$d')
    
    if [ "$http_code" = "200" ] || [ "$http_code" = "201" ]; then
        token=$(echo "$body" | jq -r '.access_token' 2>/dev/null)
        
        if [ -n "$token" ] && [ "$token" != "null" ]; then
            # Store token atomically with secure permissions
            (umask 077; echo "$token" > "$TOKEN_CACHE")
            (umask 077; echo "$current_time" > "$TOKEN_TIMESTAMP")
            
            log "Token fetched successfully"
            unlock_token
            echo "$token"
            return 0
        else
            log "ERROR: Invalid token in response"
            unlock_token
            return 1
        fi
    else
        log "ERROR: Token fetch failed (HTTP $http_code)"
        unlock_token
        return 1
    fi
}

# Send email to API
send_to_api() {
    local email_data="$1"
    local token="$2"
    
    # Base64 encode email for safe JSON embedding
    local encoded_email=$(echo "$email_data" | base64 -w 0)
    local payload="{\"email\":\"$encoded_email\"}"
    
    log "Sending email to API..."
    
    # Send to API with proper timeout and error handling
    local response
    local curl_exit
    
    response=$(curl -s -w "\n%{http_code}" \
        --http2 \
        -X POST "$API_ENDPOINT" \
        -H "Authorization: Bearer $token" \
        -H "Content-Type: application/json" \
        -H "Connection: keep-alive" \
        -d "$payload" \
        --connect-timeout 10 \
        --max-time 30 \
        2>&1) || curl_exit=$?
    
    # Check if curl itself succeeded
    if [ -n "${curl_exit:-}" ]; then
        case $curl_exit in
            6|7)
                # Connection/DNS failure - temporary
                log "ERROR: Connection failed (curl exit: $curl_exit)"
                return $EX_TEMPFAIL
                ;;
            28)
                # Timeout - temporary
                log "ERROR: Request timeout"
                return $EX_TEMPFAIL
                ;;
            *)
                # Other curl error - temporary
                log "ERROR: curl failed (exit: $curl_exit)"
                return $EX_TEMPFAIL
                ;;
        esac
    fi
    
    local http_code=$(echo "$response" | tail -n1)
    local body=$(echo "$response" | sed '$d')
    
    # Handle HTTP response codes according to RFC and best practices
    case "$http_code" in
        200|201|202)
            # Success
            log "✓ Email sent successfully (HTTP $http_code)"
            return $EX_OK
            ;;
        400)
            # Bad request - likely our fault, but might be transient
            log "✗ Bad request (HTTP 400) - temporary failure"
            return $EX_TEMPFAIL
            ;;
        401)
            # Unauthorized - token might be invalid, retry to refresh
            log "⚠ Unauthorized (HTTP 401) - will retry with new token"
            # Clear token cache to force refresh
            rm -f "$TOKEN_CACHE" "$TOKEN_TIMESTAMP"
            return $EX_TEMPFAIL
            ;;
        403)
            # Forbidden - permanent failure
            log "✗ Forbidden (HTTP 403) - permanent failure"
            return $EX_NOPERM
            ;;
        404)
            # Not found - configuration error, but treat as temporary
            log "✗ Endpoint not found (HTTP 404)"
            return $EX_UNAVAILABLE
            ;;
        408)
            # Request timeout - temporary
            log "⚠ Request timeout (HTTP 408) - will retry"
            return $EX_TEMPFAIL
            ;;
        429)
            # Rate limited - temporary failure
            log "⚠ Rate limited (HTTP 429) - will retry"
            return $EX_TEMPFAIL
            ;;
        500|502|503|504)
            # Server errors - temporary failure
            log "⚠ Server error (HTTP $http_code) - will retry"
            return $EX_TEMPFAIL
            ;;
        *)
            # Unknown status - treat as temporary
            log "✗ Unexpected HTTP code: $http_code"
            return $EX_TEMPFAIL
            ;;
    esac
}

# Main processing function
main() {
    log "=== Processing email ==="
    
    # Validate configuration
    if [ -z "$API_ENDPOINT" ] || [ -z "$SAML_TOKEN_ENDPOINT" ]; then
        log "ERROR: Missing API configuration"
        exit $EX_SOFTWARE
    fi
    
    if [ -z "$CLIENT_ID" ] || [ -z "$CLIENT_SECRET" ]; then
        log "ERROR: Missing authentication credentials"
        exit $EX_SOFTWARE
    fi
    
    # Read entire email from stdin
    local email_content
    email_content=$(cat)
    
    if [ -z "$email_content" ]; then
        log "ERROR: Empty email content"
        exit $EX_SOFTWARE
    fi
    
    local email_size=${#email_content}
    log "Email size: $email_size bytes"
    
    # Get valid token (with retries)
    local token
    local token_attempts=0
    local max_token_attempts=2
    
    while [ $token_attempts -lt $max_token_attempts ]; do
        if token=$(get_token); then
            break
        fi
        token_attempts=$((token_attempts + 1))
        log "Token fetch attempt $token_attempts/$max_token_attempts failed"
        [ $token_attempts -lt $max_token_attempts ] && sleep 2
    done
    
    if [ -z "${token:-}" ]; then
        log "ERROR: Cannot obtain authentication token after $max_token_attempts attempts"
        exit $EX_TEMPFAIL
    fi
    
    # Send to API (with one retry on auth failure)
    local exit_code
    send_to_api "$email_content" "$token"
    exit_code=$? 
    
    # If auth failed, try once more with fresh token
    if [ $exit_code -eq $EX_TEMPFAIL ] && [ !  -f "$TOKEN_CACHE" ]; then
        log "Retrying with fresh token..."
        if token=$(get_token); then
            send_to_api "$email_content" "$token"
            exit_code=$?
        fi
    fi
    
    log "=== Processing complete (exit: $exit_code) ==="
    exit $exit_code
}

# Run main
main