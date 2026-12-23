# Learn Traefik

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
127.0.0.1 app-one.localhost app-two.localhost dashboard.localhost
```

Stop everything with `docker compose down`.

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
| Provider | Where Traefik finds routes | Docker labels |
| Entrypoint | A port Traefik listens on | `web` (80), `websecure` (443) |
| Router | Matches a request to a service | One per domain |
| Service | Where the request is sent | The app's container port |
| Middleware | Changes a request on the way | Dashboard login (HTTPS setup) |

The apps publish no ports of their own. Traefik reaches them over the shared `proxy` network.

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

Traefik has access to the Docker socket, which effectively gives it control of the host, even when mounted read-only. For production, consider putting a socket proxy in front of it.

## Project structure

```
apps/app-one/        Node.js server, no dependencies
apps/app-two/        Node.js server, no dependencies
compose.yaml         Traefik and both apps over HTTP
compose.https.yaml   Adds HTTPS, redirects and dashboard login
.env.example         Settings for the HTTPS setup
```

## Contributing

Issues and pull requests are welcome.

## License

[MIT](LICENSE)
