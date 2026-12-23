# Learn Traefik

[![CI](https://github.com/FrizDoc/learn-traefik/actions/workflows/ci.yaml/badge.svg)](https://github.com/FrizDoc/learn-traefik/actions/workflows/ci.yaml)

A small, working example of [Traefik](https://traefik.io/traefik/) as a reverse proxy. Start with Traefik on its own, then add a notes app with a login, security rules, monitoring and HTTPS, one Compose file at a time.

![Architecture: a browser connects to Traefik on port 80, which routes requests to the notes app, the login service and Grafana](docs/architecture.png)

## Run it locally

You need Docker with Docker Compose 2.24.4 or newer, and port 80 free.

```sh
git clone https://github.com/FrizDoc/learn-traefik.git
cd learn-traefik
docker compose -f compose.yaml -f compose.notes.yaml up -d --build
```

| URL | What you see |
| --- | --- |
| http://notes.localhost | Notes app. Log in as `demo@example.com` with the password `password`. |
| http://dashboard.localhost | Traefik dashboard |

Most browsers resolve `*.localhost` automatically. If yours doesn't, add this to `/etc/hosts`:

```
127.0.0.1 dashboard.localhost grafana.localhost notes.localhost auth.localhost
```

Stop everything with `docker compose down --remove-orphans`.

To run only Traefik and its dashboard, use `docker compose up -d`. The other files each add one topic:

| Setup | What it teaches |
| --- | --- |
| [Security](#security) | Rate limiting, headers, protecting the Docker socket |
| [Monitoring](#monitoring) | Prometheus metrics and a Grafana dashboard |
| [Login, API and database](#login-api-and-database) | Path routing, forward authentication, IP allowlists, private networks |
| [HTTPS](#deploy-with-https) | Let's Encrypt certificates on a public server |

## Architecture

This is the full local setup with every optional file enabled. Traefik is the only container with a published port.

The diagram at the top shows this setup. Solid arrows carry user requests and data. Dashed arrows are supporting traffic such as login checks, container discovery and metrics.

The containers are split across four Docker networks, so each one only reaches what it needs:

| Network | Who is on it |
| --- | --- |
| `proxy` | Traefik, the notes web and API, oauth2-proxy, Dex, Grafana |
| `monitoring` | Traefik, Prometheus, Grafana |
| `socket` (internal) | Traefik, socket-proxy |
| `database` (internal) | notes-api, PostgreSQL |

## How it works

Traefik watches Docker and builds its routes from container labels:

```yaml
labels:
  traefik.enable: "true"
  traefik.http.routers.notes-web.rule: Host(`notes.localhost`)
  traefik.http.routers.notes-web.entrypoints: web
  traefik.http.services.notes-web.loadbalancer.server.port: "8083"
```

| Concept | Meaning | In this project |
| --- | --- | --- |
| Provider | Where Traefik finds routes | Docker labels, files in `traefik/dynamic/` |
| Entrypoint | A port Traefik listens on | `web` (80), `websecure` (443) |
| Router | Matches a request to a service | One per domain or path |
| Service | Where the request is sent | The app's container port |
| Middleware | Checks or changes a request on the way | Rate limit, headers, logins |

The apps publish no ports of their own. Traefik reaches them over the shared `proxy` network.

## Security

This optional setup hardens Traefik:

```sh
docker compose -f compose.yaml -f compose.security.yaml up -d --build
```

| Feature | Try it |
| --- | --- |
| Rate limiting | Run `seq 600 \| xargs -P 30 -I{} curl -s -o /dev/null -w '%{http_code}\n' http://dashboard.localhost/dashboard/ \| sort \| uniq -c`. Requests over the limit get `429`. |
| Security headers | Run `curl -I http://dashboard.localhost/dashboard/`. |
| Socket proxy | Traefik reads container details through a proxy that blocks writes, instead of using the Docker socket directly. |
| Read-only container | Traefik can't write to its own filesystem. |

The limits and headers are in `traefik/dynamic/security.yaml`.

## Monitoring

This optional setup records Traefik's metrics in Prometheus and shows them in Grafana:

```sh
docker compose -f compose.yaml -f compose.notes.yaml -f compose.monitoring.yaml up -d --build
```

Open http://grafana.localhost and log in as `admin` with the password `admin`. The home page shows requests, errors and response times. Send some traffic to fill the charts:

```sh
for i in $(seq 200); do curl -s -o /dev/null http://notes.localhost/api/health; sleep 0.2; done
```

Grafana is only served over HTTP on your own machine. Set `GRAFANA_PASSWORD` in `.env` before the first start to choose another password.

## Login, API and database

This optional setup adds a small notes app that looks more like a real project:

```sh
docker compose -f compose.yaml -f compose.notes.yaml up -d --build
```

Open http://notes.localhost and log in as `demo@example.com` with the password `password`.

```mermaid
flowchart LR
    Browser --> Traefik
    Traefik -.->|"is this user logged in?"| O[oauth2-proxy]
    O -.-> Dex[Dex login]
    Traefik -->|"/"| W[notes-web]
    Traefik -->|"/api"| A[notes-api]
    A --> P[(PostgreSQL)]
```

| Feature | How it works |
| --- | --- |
| Path routing | `/api` goes to `notes-api`, everything else to `notes-web`. A middleware removes `/api` before the request reaches the API. |
| Login | Before each request, Traefik asks oauth2-proxy whether the user is logged in (forward authentication). Dex is the OpenID Connect provider. |
| User identity | Traefik passes the verified email to the API in a header and discards any value the browser sends. |
| IP allowlist | http://notes.localhost/api/health skips the login but only answers private networks. Others get `403`. The ranges are in `traefik/dynamic/security.yaml`. |
| Private database | PostgreSQL is on an internal network that only the API can reach. |

The passwords and secrets in `compose.notes.yaml` and `auth/dex.yaml` are public demo values. This setup is only served over HTTP on your own machine, so don't deploy it as it is.

## Combine setups

Add any of the optional files with more `-f` flags. To run everything locally:

```sh
docker compose -f compose.yaml -f compose.security.yaml -f compose.monitoring.yaml -f compose.notes.yaml up -d --build
```

Then check every route:

```sh
tests/smoke-test.sh basic security monitoring notes
```

GitHub Actions runs the same checks on every push and pull request.

## Deploy with HTTPS

You need a server with ports 80 and 443 open to the internet, and a DNS record for `dashboard` under your domain pointing to it.

1. Create your settings file:

   ```sh
   cp .env.example .env
   ```

2. Generate a dashboard login and paste the output into `DASHBOARD_AUTH` in `.env`, keeping the single quotes:

   ```sh
   docker run --rm -it httpd:alpine htpasswd -nB admin
   ```

3. Set `DOMAIN` and `ACME_EMAIL` in `.env`, then start:

   ```sh
   docker compose -f compose.yaml -f compose.https.yaml up -d --build
   ```

HTTP requests are redirected to HTTPS, and the dashboard asks for the login. To serve your own app, add it on the `proxy` network with the labels shown in [How it works](#how-it-works), using your domain and the `websecure` entrypoint.

The HTTPS setup always applies the rate limit and security headers. Traefik's access to the Docker socket effectively gives it control of the host, even when mounted read-only, so add `compose.security.yaml` on a real server:

```sh
docker compose -f compose.yaml -f compose.security.yaml -f compose.https.yaml up -d --build
```

## Project structure

```
compose.yaml              Traefik and its dashboard over HTTP
compose.security.yaml     Rate limiting, headers and a socket proxy
compose.monitoring.yaml   Prometheus and Grafana
compose.notes.yaml        Notes app with a login, an API and a database
compose.https.yaml        HTTPS, redirects and dashboard login
apps/                     Node.js source code for the notes app
auth/                     Dex login config
docs/                     Images used in this README
monitoring/               Prometheus config and Grafana dashboard
traefik/dynamic/          Traefik config shared by the setups
tests/smoke-test.sh       Checks every route of a running setup
.env.example              Settings for the HTTPS setup
```

## Contributing

Issues and pull requests are welcome.

## License

[MIT](LICENSE)
