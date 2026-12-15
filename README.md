# FABRIC Redirect

Redirect traffic from legacy FABRIC sites to portal using Nginx

## Legacy sites and redirect targets

All `http` traffic (port 80) is first redirected to `https` (port 443), then redirects occur as denoted below.

> **Note:** The `/events` rules are nginx prefix matches — any path beginning with `/events` (e.g. `/events/2024`) is caught, and the original subpath is discarded. All matching requests land on the same [https://learn.fabric-testbed.net/article-categories/events]() category page; deep event links do not survive the redirect.

### redirect.fabric-testbed.net

- [https://redirect.fabric-testbed.net]() --> [https://portal.fabric-testbed.net]()

### dev.fabric-testbed.net

- [https://dev.fabric-testbed.net]() --> [https://portal.fabric-testbed.net]()
- [https://dev.fabric-testbed.net/events]() --> [https://learn.fabric-testbed.net/article-categories/events]()

### www.fabric-testbed.net

- [https://www.fabric-testbed.net]() --> [https://portal.fabric-testbed.net]()
- [https://www.fabric-testbed.net/events]() --> [https://learn.fabric-testbed.net/article-categories/events]()

### fabric-testbed.net

- [https://fabric-testbed.net]() --> [https://portal.fabric-testbed.net]()
- [https://fabric-testbed.net/events]() --> [https://learn.fabric-testbed.net/article-categories/events]()

## Renew Let's Encrypt certificates

Many of the certificates are managed by Let's Encrypt, and as such are checked regularly for renewal.

A certificate renewal script named `renew-certs.sh` is in the `scripts/` directory and should be run periodically to check certificate status.

The script is set to make a renewal attempt if a Let's Encrypt certificate is found to be expiring within the next 15 or fewer days.

The script can be run manually or using a tool like `cron`.

### Safety features

- **Lock file** — prevents concurrent runs (`/tmp/fabric-redirect-renew.lock`)
- **Docker preflight check** — exits with a clear error if the Docker daemon is unavailable
- **Port conflict detection** — verifies `redirect-nginx` is stopped and port 80 is free before attempting renewal
- **Unreachable host detection** — warns and skips hosts when the certificate check returns empty output
- **Non-zero exit code on failure** — exits `1` if any renewal fails, enabling cron alerting

### Certificate storage

On the deployment host, Let's Encrypt cert state lives under `/root/cert/<name>/` — one subdirectory per domain (`dev/`, `www/`, `base/`), each containing a full certbot state tree (`accounts/`, `archive/`, `live/`, `renewal/`). These same paths are bind-mounted read-only into the `redirect-nginx` container by `docker-compose.yml`, so the script and nginx must agree on the location or `certbot renew` will report `No renewals were attempted.` against an empty directory.

`renew-certs.sh` resolves the cert tree through the `CERT_BASE_DIR` environment variable (default `/root/cert`). To run the script against a different cert tree (e.g. a local test setup), override the variable at invocation time:

```console
CERT_BASE_DIR=/path/to/certs ./renew-certs.sh
```

The `redirect.fabric-testbed.net` certificate is managed externally by UKY (not Let's Encrypt) and is skipped by the renewal logic.

### Run script manually

```console
./renew-certs.sh
```

Example:

```console
$ ./renew-certs.sh
Run at: Sat Feb 28 21:39:58 UTC 2026
#############
### Checking certificate expiry for redirect.fabric-testbed.net ###
issuer=C = US, O = Internet2, CN = InCommon RSA Server CA 2
subject=C = US, ST = Kentucky, O = University of Kentucky, CN = fabric-other-services.fabric-testbed.net
notBefore=Sep 23 00:00:00 2025 GMT
notAfter=Sep 15 23:59:59 2026 GMT
-- [0] is_lets_encrypt
-- [0] time_to_renew
-- Renew Cert? No
### Checking certificate expiry for dev.fabric-testbed.net ###
issuer=C = US, O = Let's Encrypt, CN = E7
subject=CN = dev.fabric-testbed.net
notBefore=Feb 20 15:16:04 2026 GMT
notAfter=May 21 15:16:03 2026 GMT
-- [1] is_lets_encrypt
-- [0] time_to_renew
-- Renew Cert? No
### Checking certificate expiry for www.fabric-testbed.net ###
issuer=C = US, O = Let's Encrypt, CN = E8
subject=CN = www.fabric-testbed.net
notBefore=Feb 20 15:16:25 2026 GMT
notAfter=May 21 15:16:24 2026 GMT
-- [1] is_lets_encrypt
-- [0] time_to_renew
-- Renew Cert? No
### Checking certificate expiry for fabric-testbed.net ###
issuer=C = US, O = Let's Encrypt, CN = E8
subject=CN = fabric-testbed.net
notBefore=Feb 20 15:15:41 2026 GMT
notAfter=May 21 15:15:40 2026 GMT
-- [1] is_lets_encrypt
-- [0] time_to_renew
-- Renew Cert? No
```

### Run script using `cron`

Using `crontab -e`, set up a cron job to check the renewal status of Let's Encrypt certificates daily at midnight EST (5:00 UTC). Output is logged to a file, and a Slack notification is sent if any renewal fails.

```console
0 5 * * * /home/nrig-service/fabric-redirect/scripts/renew-certs.sh >> /home/nrig-service/fabric-redirect/scripts/fabric-redirect.log 2>&1 || curl -X POST -H 'Content-type: application/json' --data '{"text":"[FABRIC] Cert renewal failed — check logs"}' https://hooks.slack.com/services/YOUR/WEBHOOK/URL
```

> **Note:** The cron entry must be a single line. The `||` ensures the `curl` command only runs when the script exits with a non-zero status.

Alternatively, to receive email alerts instead of Slack notifications, add a `MAILTO` line above the cron entry:

```console
MAILTO=your@email.com
0 5 * * * /home/nrig-service/fabric-redirect/scripts/renew-certs.sh >> /home/nrig-service/fabric-redirect/scripts/fabric-redirect.log 2>&1
```

## Keep nginx up to date

`docker-compose.yml` pins nginx to an exact release (`nginx:1.31.11`), so the repo states which version is deployed. A floating tag such as `nginx:1` only advances on the host when the image is pulled again, so the running version depended on when that last happened. When upstream ships a security release, bump the tag in `docker-compose.yml`, then pull the change on the host and run `update-nginx.sh` (or let the weekly cron job apply it).

The `update-nginx.sh` script in the `scripts/` directory pulls the image the compose file names and, only if it differs from the running one, tests the current config against the new image (`nginx -t`) and recreates `redirect-nginx` (a few seconds of downtime). If the pull or config test fails, the running container is left untouched and the script exits `1`. It shares the lock file with `renew-certs.sh`, so the two never run at the same time.

### Run script manually

```console
./update-nginx.sh
```

### Run script using `cron`

Using `crontab -e`, set up a weekly cron job (Sundays at 7:00 UTC, after the daily cert check), with the same logging and Slack alerting as the cert renewal job.

```console
0 7 * * 0 /home/nrig-service/fabric-redirect/scripts/update-nginx.sh >> /home/nrig-service/fabric-redirect/scripts/fabric-redirect.log 2>&1 || curl -X POST -H 'Content-type: application/json' --data '{"text":"[FABRIC] nginx update failed — check logs"}' https://hooks.slack.com/services/YOUR/WEBHOOK/URL
```

### Hardening notes

- **HTTP/2 is off** — the site only issues 301 redirects, so HTTP/2 offers no benefit, and leaving it off removes a recurring source of nginx CVEs
- **`server_tokens off`** — the nginx version is not advertised in response headers or error pages
- **Read-only config mounts** — `nginx.conf` and `default.conf` are mounted `:ro` in the container
