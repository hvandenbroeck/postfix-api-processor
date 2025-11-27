# Postfix API Processor

A production-ready solution for processing incoming Postfix emails and forwarding them to a REST API with SAML token authentication.  Designed for RHEL 9 with synchronous processing to ensure proper error handling and delivery confirmation.

## Features

✅ **Synchronous Processing** - Postfix waits for API response and handles errors properly  
✅ **SAML Token Caching** - In-memory token storage with automatic refresh (30-minute validity)  
✅ **HTTP/2 Support** - Efficient connection handling with curl  
✅ **Proper Error Handling** - Returns correct exit codes to Postfix for retry logic  
✅ **Security** - Secure token storage in `/dev/shm` with file locking  
✅ **Production Ready** - Includes logging, monitoring, and logrotate configuration  

## Architecture

```
┌─────────────┐         ┌──────────────┐         ┌──────────┐
│   Sending   │  SMTP   │   Postfix    │  calls  │  Script  │
│   Server    │ ──────> │   Server     │ ──────> │  (sync)  │
└─────────────┘         └──────────────┘         └────┬─────┘
                             ↑                         │
                             │ Exit Code               │ HTTP/2
                             │ (0=OK, 75=Retry)        │
                             │                         ↓
                             │                    ┌─────────┐
                             └────────────────────│   API   │
                                                  └─────────┘
```

## Requirements

- **OS**: RHEL 9 (or compatible)
- **Postfix**: 3.x or later
- **curl**: With HTTP/2 support
- **jq**: For JSON parsing
- **bash**: 4. 0 or later

## Quick Start

```bash
# 1. Clone the repository
git clone https://github.com/hvandenbroeck/postfix-api-processor. git
cd postfix-api-processor

# 2. Run installation
sudo bin/install.sh

# 3. Configure credentials
sudo nano /etc/postfix-api-processor/config
# Edit: API_ENDPOINT, SAML_TOKEN_ENDPOINT, CLIENT_ID, CLIENT_SECRET

# 4. Configure Postfix
sudo nano /etc/postfix/master.cf
# Add content from config/postfix-master.cf.example

sudo nano /etc/postfix/main. cf
# Add content from config/postfix-main.cf.example

sudo nano /etc/postfix/transport
# Add your routing rules (see config/transport.example)

# 5. Apply changes
sudo postmap /etc/postfix/transport
sudo postfix reload

# 6. Test
sudo bin/test.sh

# 7. Monitor
sudo bin/monitor.sh
```

## Installation

### Step 1: Install Dependencies

```bash
sudo dnf install -y postfix curl jq
```

### Step 2: Run Installation Script

```bash
sudo bin/install.sh
```

This will:
- Create `/etc/postfix-api-processor/` configuration directory
- Install the processing script to `/usr/local/bin/`
- Set up logging with logrotate
- Configure systemd timer for token cleanup

### Step 3: Configure API Credentials

Edit `/etc/postfix-api-processor/config`:

```bash
API_ENDPOINT="https://api. yourcompany.com/emails"
SAML_TOKEN_ENDPOINT="https://auth.yourcompany. com/token"
CLIENT_ID="your_actual_client_id"
CLIENT_SECRET="your_actual_client_secret"
```

### Step 4: Configure Postfix

Add to `/etc/postfix/master.cf`:

```
api-processor unix - n n - - pipe
  flags=Rq user=postfix argv=/usr/local/bin/process-email-sync.sh
  time_limit=120s
```

Add to `/etc/postfix/main.cf`:

```
transport_maps = hash:/etc/postfix/transport
bounce_queue_lifetime = 5d
minimal_backoff_time = 300s
maximal_backoff_time = 4000s
```

Create `/etc/postfix/transport`:

```
example.com              api-processor:
@example.com             api-processor:
```

Apply changes:

```bash
sudo postmap /etc/postfix/transport
sudo postfix reload
```

## Configuration

### Configuration File

Located at `/etc/postfix-api-processor/config`:

| Option | Description | Default |
|--------|-------------|---------|
| `API_ENDPOINT` | REST API URL for email submission | Required |
| `SAML_TOKEN_ENDPOINT` | OAuth/SAML token endpoint | Required |
| `CLIENT_ID` | API client ID | Required |
| `CLIENT_SECRET` | API client secret | Required |
| `TOKEN_VALIDITY` | Token lifetime in seconds | 1800 (30 min) |
| `TOKEN_REFRESH` | Refresh token after seconds | 1500 (25 min) |
| `LOG_FILE` | Log file path | /var/log/postfix-api-sender.log |

### Postfix Exit Codes

The script returns proper exit codes for Postfix:

| Exit Code | Meaning | Postfix Action |
|-----------|---------|----------------|
| 0 | Success | Email delivered |
| 75 | Temporary failure | Retry delivery |
| 69 | Service unavailable | Retry delivery |
| 77 | Permission denied | Permanent failure (bounce) |

### HTTP Status Code Mapping

| HTTP Status | Exit Code | Action |
|-------------|-----------|--------|
| 200, 201, 202 | 0 (Success) | Delivered |
| 401 | 75 (Retry) | Refresh token and retry |
| 429 | 75 (Retry) | Rate limited, retry later |
| 500, 502, 503, 504 | 75 (Retry) | Server error, retry |
| 403 | 77 (Permanent) | Forbidden, bounce |

## Usage

### Testing

```bash
# Test the configuration
sudo bin/test.sh

# Test with a real email
echo "Subject: Test
From: sender@example.com
To: recipient@example.com

Test email body" | sudo -u postfix /usr/local/bin/process-email-sync.sh

# Check result
echo $?  # 0 = success, 75 = retry, etc.
```

### Monitoring

```bash
# Show statistics and status
sudo bin/monitor.sh

# Check Postfix queue
sudo postqueue -p

# View logs
sudo tail -f /var/log/postfix-api-sender.log

# Check token status
ls -lh /dev/shm/postfix-api-token*
```

### Queue Management

```bash
# View deferred emails
sudo mailq

# Flush queue (retry all)
sudo postqueue -f

# Delete specific message
sudo postsuper -d <queue_id>

# Delete all deferred
sudo postsuper -d ALL deferred
```

## Troubleshooting

### "Cannot obtain authentication token"

**Cause**: Invalid credentials or network issue  
**Solution**: 
- Verify `CLIENT_ID` and `CLIENT_SECRET` in config
- Test token endpoint: `curl -X POST $SAML_TOKEN_ENDPOINT -d '.. .'`
- Check firewall rules

### Emails stuck in queue

**Cause**: Temporary API failures  
**Solution**:
- Check logs: `sudo tail /var/log/postfix-api-sender.log`
- Check API status
- Force retry: `sudo postqueue -f`

### "Connection failed"

**Cause**: Network connectivity or DNS issues  
**Solution**:
- Test connectivity: `curl -v $API_ENDPOINT`
- Check DNS: `nslookup api.yourcompany.com`
- Verify firewall allows HTTPS outbound

### Rate limiting (HTTP 429)

**Cause**: Too many requests to API  
**Solution**:
- Increase `minimal_backoff_time` in main.cf
- Reduce `queue_run_delay` frequency
- Contact API provider about rate limits

See [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) for more details.

## Security

- **Token Storage**: Tokens are cached in `/dev/shm` (RAM) with `600` permissions
- **Credentials**: Config file has `600` permissions, owned by `postfix:postfix`
- **File Locking**: Prevents race conditions during token refresh
- **HTTPS Only**: All API communication over TLS
- **No Disk Storage**: Sensitive data never written to disk

See [docs/SECURITY.md](docs/SECURITY.md) for detailed security considerations.

## Monitoring

The `monitor.sh` script provides:
- Success/failure statistics for the last hour
- Token refresh count
- Postfix queue status
- Recent errors
- Current token age and validity

Schedule regular monitoring:

```bash
# Add to crontab
*/15 * * * * /path/to/bin/monitor.sh | mail -s "Postfix API Status" admin@example.com
```

## Documentation

- [Architecture](docs/ARCHITECTURE. md) - Detailed design and flow
- [Configuration](docs/CONFIGURATION.md) - Complete configuration reference
- [Troubleshooting](docs/TROUBLESHOOTING.md) - Common issues and solutions
- [Security](docs/SECURITY.md) - Security best practices

## Contributing

Contributions are welcome! Please:
1. Fork the repository
2. Create a feature branch
3.  Make your changes
4. Test thoroughly
5. Submit a pull request

## License

MIT License - see [LICENSE](LICENSE) file for details. 

## Author

Created by [@hvandenbroeck](https://github.com/hvandenbroeck)

## Support

For issues, questions, or suggestions:
- Open an issue on GitHub
- Check existing documentation in `docs/`