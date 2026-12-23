# Learn Traefik

[![CI](https://github.com/FrizDoc/learn-traefik/actions/workflows/ci.yaml/badge.svg)](https://github.com/FrizDoc/learn-traefik/actions/workflows/ci.yaml)

A small, working example of [Traefik](https://traefik.io/traefik/) as a reverse proxy: two Node.js apps on one server, each on its own domain, with optional automatic HTTPS from Let's Encrypt.

```mermaid
flowchart LR
    Browser --> Traefik
    Traefik -->|app-one.localhost| A[app-one :8081]
    Traefik -->|app-two.localhost| B[app-two :8082]
    Traefik -->|dashboard.localhost| D[Traefik dashboard]
```

## Run it locally

You need Docker with Docker Compose 2.24.4 or newer, and port 80 free.

```sh
git clone https://github.com/FrizDoc/learn-traefik.git
cd learn-traefik
docker compose up -d --build
```

| URL | What you see |
| --- | --- |
| http://app-one.localhost | App One |
| http://app-two.localhost | App Two |
| http://dashboard.localhost | Traefik dashboard |

Each app shows the request headers it received, so you can see what Traefik adds.

Most browsers resolve `*.localhost` automatically. If yours doesn't, add this to `/etc/hosts`:

```
127.0.0.1 app-one.localhost app-two.localhost canary.localhost dashboard.localhost grafana.localhost notes.localhost auth.localhost
```

Stop everything with `docker compose down --remove-orphans`.

Once this works, try the optional setups:

| Setup | What it teaches |
| --- | --- |
| [Traffic management](#traffic-management) | Load balancing, health checks, sticky sessions, canary releases |
| [Security](#security) | Rate limiting, headers, IP allowlists, protecting the Docker socket |
| [Monitoring](#monitoring) | Prometheus metrics and a Grafana dashboard |
| [Login, API and database](#login-api-and-database) | Path routing, forward authentication, private networks |
| [HTTPS](#deploy-with-https) | Let's Encrypt certificates on a public server |

## Architecture

This is the full local setup with every optional file enabled. Traefik is the only container with a published port.

![Architecture: a browser connects to Traefik on port 80, which routes requests to the apps, the notes app, Grafana and the login service](docs/architecture.png)

<details>
<summary>Diagram source</summary>

```mermaid
flowchart LR
    Browser([Browser]) -->|"port 80"| Traefik["Traefik<br/>routing, rate limit, headers"]

    subgraph traffic["Traffic management"]
        AppOne["app-one v1<br/>3 copies"]
        AppOneV2["app-one v2<br/>canary"]
        AppTwo["app-two<br/>2 copies, sticky sessions"]
    end

    subgraph notes["Notes app"]
        NotesWeb["notes-web"]
        NotesApi["notes-api"] --> Postgres[("PostgreSQL")]
        OAuth["oauth2-proxy"] -.-> Dex["Dex login"]
    end

    subgraph monitoring["Monitoring"]
        Grafana["Grafana"] --> Prometheus[("Prometheus")]
    end

    subgraph security["Security"]
        SocketProxy["socket-proxy"] -.-> Docker[["Docker socket"]]
    end

    Traefik -->|"app-one, 90% of canary"| AppOne
    Traefik -->|"10% of canary"| AppOneV2
    Traefik -->|"app-two"| AppTwo
    Traefik -->|"notes"| NotesWeb
    Traefik -->|"notes/api"| NotesApi
    Traefik -.->|"login check"| OAuth
    Traefik -->|"grafana"| Grafana
    Traefik -.->|"finds containers"| SocketProxy
```

</details>

Solid lines carry user requests and data. Dotted lines are supporting traffic. Not shown: Prometheus collects metrics from Traefik, and the browser reaches the Dex login page through Traefik.

The containers are split across four Docker networks, so each one only reaches what it needs:

| Network | Who is on it |
| --- | --- |
| `proxy` | Traefik, both apps, the notes web and API, oauth2-proxy, Dex, Grafana |
| `monitoring` | Traefik, Prometheus, Grafana |
| `socket` (internal) | Traefik, socket-proxy |
| `database` (internal) | notes-api, PostgreSQL |

## How it works

Traefik watches Docker and builds its routes from container labels:

```yaml
labels:
  traefik.enable: "true"
  traefik.http.routers.app-one.rule: Host(`app-one.localhost`)
  traefik.http.routers.app-one.entrypoints: web
  traefik.http.services.app-one.loadbalancer.server.port: "8081"
```

| Concept | Meaning | In this project |
| --- | --- | --- |
| Provider | Where Traefik finds routes | Docker labels, files in `traefik/dynamic/` |
| Entrypoint | A port Traefik listens on | `web` (80), `websecure` (443) |
| Router | Matches a request to a service | One per domain |
| Service | Where the request is sent | The app's container port |
| Middleware | Checks or changes a request on the way | Rate limit, headers, logins |

The apps publish no ports of their own. Traefik reaches them over the shared `proxy` network.

## Traffic management

This optional setup adds load balancing, health checks, sticky sessions and a canary release:

```sh
docker compose -f compose.yaml -f compose.traffic.yaml up -d --build
```

| Feature | Try it |
| --- | --- |
| Load balancing | Refresh http://app-one.localhost. **Container** changes between three copies. |
| Health checks | Pick an App One container from `docker compose ps`, run `docker pause <name>`, wait about 10 seconds and refresh. Traefik skips that copy. Bring it back with `docker unpause <name>`. |
| Sticky sessions | Refresh http://app-two.localhost. A cookie keeps you on the same copy. A private window may get the other one. |
| Canary release | Refresh http://canary.localhost. About 1 in 10 requests shows **Version** v2. |

To change the canary split, edit the weights in `traefik/dynamic/canary.yaml`. Traefik applies the change without a restart.

## Security

This optional setup hardens Traefik and the apps:

```sh
docker compose -f compose.yaml -f compose.security.yaml up -d --build
```

| Feature | Try it |
| --- | --- |
| Rate limiting | Run `seq 600 \| xargs -P 30 -I{} curl -s -o /dev/null -w '%{http_code}\n' http://app-one.localhost \| sort \| uniq -c`. Requests over the limit get `429`. |
| Security headers | Run `curl -I http://app-one.localhost`. |
| IP allowlist | http://app-one.localhost/health only answers private networks. Others get `403`. |
| Socket proxy | Traefik reads container details through a proxy that blocks writes, instead of using the Docker socket directly. |
| Read-only containers | Traefik and the apps can't write to their own filesystem. |

The limits, headers and IP ranges are in `traefik/dynamic/security.yaml`.

## Monitoring

This optional setup records Traefik's metrics in Prometheus and shows them in Grafana:

```sh
docker compose -f compose.yaml -f compose.traffic.yaml -f compose.monitoring.yaml up -d --build
```

Open http://grafana.localhost and log in as `admin` with the password `admin`. The home page shows requests, errors, response times and the canary split. Send some traffic to fill the charts:

```sh
for i in $(seq 200); do curl -s -o /dev/null http://canary.localhost; sleep 0.2; done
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
| Private database | PostgreSQL is on an internal network that only the API can reach. |

The passwords and secrets in `compose.notes.yaml` and `auth/dex.yaml` are public demo values. This setup is only served over HTTP on your own machine, so don't deploy it as it is.

## Combine setups

Add any of the optional files with more `-f` flags. To run everything locally:

```sh
docker compose -f compose.yaml -f compose.traffic.yaml -f compose.security.yaml -f compose.monitoring.yaml -f compose.notes.yaml up -d --build
```

Then check every route:

```sh
tests/smoke-test.sh basic traffic security monitoring notes
```

GitHub Actions runs the same checks on every push and pull request.

## Deploy with HTTPS

You need a server with ports 80 and 443 open to the internet, and DNS records for `app-one`, `app-two` and `dashboard` under your domain pointing to it.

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

HTTP requests are redirected to HTTPS, and the dashboard asks for the login.

The HTTPS setup always applies the rate limit and security headers. Traefik's access to the Docker socket effectively gives it control of the host, even when mounted read-only, so add `compose.security.yaml` on a real server:

```sh
docker compose -f compose.yaml -f compose.security.yaml -f compose.https.yaml up -d --build
```

## Project structure

```
compose.yaml              Traefik and two apps over HTTP
compose.traffic.yaml      Replicas, health checks, sticky sessions and a canary
compose.security.yaml     Rate limiting, headers, an allowlist and a socket proxy
compose.monitoring.yaml   Prometheus and Grafana
compose.notes.yaml        Notes app with a login, an API and a database
compose.https.yaml        HTTPS, redirects and dashboard login
apps/                     Node.js source code for the apps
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
