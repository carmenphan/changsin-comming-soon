# Changsin Coming Soon

Static landing page served by Nginx in Docker Compose.

For the complete EC2 migration procedure starting from the old running
container, follow [EC2_SSL_SETUP.md](EC2_SSL_SETUP.md).

## Production SSL on a direct EC2 instance

The production flow uses Let's Encrypt with Certbot's `webroot` authenticator.
The EC2 instance must accept inbound TCP ports 80 and 443, and both
`changsin.com.au` and `www.changsin.com.au` must resolve to its public IP.

### 1. Start HTTP for the initial ACME challenge

```bash
mkdir -p certbot/www
docker compose up -d
docker compose exec nginx nginx -t
```

Confirm that the site is reachable over HTTP before requesting a certificate:

```bash
curl -I http://changsin.com.au
curl -I http://www.changsin.com.au
```

### 2. Install Certbot on the EC2 host

On an Ubuntu EC2 instance with Snap available:

```bash
sudo snap install --classic certbot
sudo ln -s /snap/bin/certbot /usr/local/bin/certbot
```

### 3. Issue the production certificate

Run this command from the project directory, replacing the email address:

```bash
sudo certbot certonly \
  --webroot \
  --webroot-path "$PWD/certbot/www" \
  -d changsin.com.au \
  -d www.changsin.com.au \
  --email YOUR_EMAIL@example.com \
  --agree-tos \
  --no-eff-email
```

Do not start the production Compose override before this succeeds because
Nginx cannot load certificate files that do not exist yet.

### 4. Start production HTTPS

```bash
docker compose \
  -f docker-compose.yml \
  -f docker-compose.prod.yml \
  config

docker compose \
  -f docker-compose.yml \
  -f docker-compose.prod.yml \
  up -d --force-recreate

docker compose \
  -f docker-compose.yml \
  -f docker-compose.prod.yml \
  exec nginx nginx -t
```

HTTP remains open only for ACME challenges and redirects all other requests to
HTTPS.

### 5. Reload Nginx after automatic renewal

The Certbot installation normally provides its own renewal timer. Register the
repository script as a deploy hook:

```bash
chmod +x scripts/reload-nginx-prod.sh
sudo ln -s "$PWD/scripts/reload-nginx-prod.sh" \
  /etc/letsencrypt/renewal-hooks/deploy/reload-changsin-nginx

sudo certbot renew --dry-run --run-deploy-hooks
```

The hook reloads Nginx only after Certbot successfully renews a certificate.

## Local trusted HTTPS

Use `mkcert` for development; never copy the production private key to a local
machine.

Install `mkcert`, then run:

```bash
mkcert -install
mkdir -p certs/local

mkcert \
  -cert-file certs/local/cert.pem \
  -key-file certs/local/key.pem \
  changsin.test localhost 127.0.0.1 ::1
```

Add this entry to the local hosts file:

```text
127.0.0.1 changsin.test
```

Start the local HTTPS configuration:

```bash
docker compose \
  -f docker-compose.yml \
  -f docker-compose.local.yml \
  up -d --force-recreate
```

Open `https://changsin.test`.

The `certs/` directory is ignored by Git so local private keys are not
committed.
