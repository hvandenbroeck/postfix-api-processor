#!/bin/bash
# Installation script for synchronous API processor

set -e

echo "=== Installing Postfix API Processor (Synchronous) ==="

# Check for root
if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: Must run as root"
    exit 1
fi

# Create configuration directory
echo "Creating configuration directory..."
mkdir -p /etc/postfix-api-processor
chmod 755 /etc/postfix-api-processor

# Create config file if it doesn't exist
if [ !  -f /etc/postfix-api-processor/config ]; then
    cat > /etc/postfix-api-processor/config << 'EOF'
# Postfix API Processor Configuration

# API Endpoints
API_ENDPOINT="https://api.example.com/emails"
SAML_TOKEN_ENDPOINT="https://auth.example. com/token"

# Authentication credentials
CLIENT_ID="your_client_id_here"
CLIENT_SECRET="your_client_secret_here"

# Token settings
TOKEN_VALIDITY=1800
TOKEN_REFRESH=1500

# Logging
LOG_FILE="/var/log/postfix-api-sender.log"
EOF
    chmod 600 /etc/postfix-api-processor/config
    chown postfix:postfix /etc/postfix-api-processor/config
    echo "✓ Created configuration file - PLEASE EDIT /etc/postfix-api-processor/config"
else
    echo "✓ Configuration file already exists"
fi

# Install main script
echo "Installing processing script..."
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cp "$SCRIPT_DIR/process-email-sync.sh" /usr/local/bin/
chmod 755 /usr/local/bin/process-email-sync.sh
chown root:root /usr/local/bin/process-email-sync.sh
echo "✓ Installed /usr/local/bin/process-email-sync.sh"

# Create log file
echo "Setting up logging..."
touch /var/log/postfix-api-sender.log
chmod 640 /var/log/postfix-api-sender.log
chown postfix:postfix /var/log/postfix-api-sender. log
echo "✓ Created log file"

# Setup logrotate
cat > /etc/logrotate. d/postfix-api-processor << 'EOF'
/var/log/postfix-api-sender.log {
    daily
    rotate 30
    compress
    delaycompress
    notifempty
    create 640 postfix postfix
    sharedscripts
    postrotate
        /usr/bin/killall -HUP rsyslogd 2>/dev/null || true
    endscript
}
EOF
echo "✓ Configured logrotate"

# Setup token storage cleanup (on reboot)
cat > /etc/tmpfiles.d/postfix-api-processor. conf << 'EOF'
# Clean up token cache on boot
R /dev/shm/postfix-api-token* - - - -
EOF
echo "✓ Configured tmpfiles.d"

echo ""
echo "=== Installation Complete ==="
echo ""
echo "Next steps:"
echo "1. Edit /etc/postfix-api-processor/config with your API credentials"
echo "2. Update /etc/postfix/master.cf (see config/postfix-master.cf.example)"
echo "3. Update /etc/postfix/main.cf (see config/postfix-main.cf. example)"
echo "4. Create /etc/postfix/transport (see config/transport.example)"
echo "5. Run: postmap /etc/postfix/transport"
echo "6. Run: postfix reload"
echo "7. Test with: ./bin/test. sh"
echo ""