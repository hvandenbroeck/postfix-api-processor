#!/bin/bash
# Test the API processor

set -e

echo "=== Testing Postfix API Processor ==="

# Check installation
echo ""
echo "1.  Checking installation..."
if [ !  -f /usr/local/bin/process-email-sync.sh ]; then
    echo "✗ Script not installed"
    exit 1
fi
echo "✓ Script installed"

if [ ! -f /etc/postfix-api-processor/config ]; then
    echo "✗ Configuration not found"
    exit 1
fi
echo "✓ Configuration found"

# Check permissions
echo ""
echo "2.  Checking permissions..."
script_perms=$(stat -c '%a' /usr/local/bin/process-email-sync.sh)
if [ "$script_perms" != "755" ]; then
    echo "⚠ Script permissions: $script_perms (expected 755)"
else
    echo "✓ Script permissions correct"
fi

config_perms=$(stat -c '%a' /etc/postfix-api-processor/config)
if [ "$config_perms" != "600" ]; then
    echo "⚠ Config permissions: $config_perms (expected 600)"
else
    echo "✓ Config permissions correct"
fi

# Check configuration
echo ""
echo "3. Checking configuration..."
source /etc/postfix-api-processor/config

if [ "$API_ENDPOINT" = "https://api.example.com/emails" ]; then
    echo "⚠ API_ENDPOINT not configured (still default)"
else
    echo "✓ API_ENDPOINT configured: $API_ENDPOINT"
fi

if [ "$CLIENT_ID" = "your_client_id_here" ]; then
    echo "⚠ CLIENT_ID not configured (still default)"
else
    echo "✓ CLIENT_ID configured"
fi

# Test with sample email
echo ""
echo "4. Testing with sample email..."
echo "Subject: Test Email
From: test@example.com
To: recipient@example.com

This is a test email." | sudo -u postfix /usr/local/bin/process-email-sync.sh

exit_code=$?

echo ""
case $exit_code in
    0)
        echo "✓ Test PASSED - Email sent successfully"
        ;;
    75)
        echo "⚠ Test returned TEMPFAIL - Check logs and API connectivity"
        ;;
    69)
        echo "✗ Test returned UNAVAILABLE - Check API configuration"
        ;;
    *)
        echo "✗ Test returned unexpected code: $exit_code"
        ;;
esac

# Show recent logs
echo ""
echo "5. Recent logs:"
tail -n 10 /var/log/postfix-api-sender.log

echo ""
echo "=== Test Complete ==="