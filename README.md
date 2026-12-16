# First Hop

An interactive networking course with progress that follows you to every device.
It runs on one server with Docker: `web` (nginx), `api` (save service, several copies),
`db` (PostgreSQL) and `backup` (daily copy).

## Install on the VPS

You need Docker with the compose plugin, and a web address that points to the VPS.
The examples use `networklab.api.onpointdev.site`.

    git clone https://github.com/MrSolution03/first-hop.git
    cd first-hop
    cp .env.example .env
    sed -i "s/^DB_PASSWORD=.*/DB_PASSWORD=$(openssl rand -hex 24)/" .env
    docker compose up -d --build
    docker compose ps
    curl -I http://127.0.0.1:8010          # expect 200 OK

Create your private sync code. It is shown once, so write it down:

    docker compose exec api python server.py new "Michael"

## Give it an HTTPS address

The course listens on port 8010 inside the VPS only. Your existing web server makes it public.

1. DNS: in Cloudflare, add an A record named `networklab.api` with the VPS IP address. Set it to "DNS only"
   (grey cloud): Cloudflare's free certificate does not cover names with two levels, so the VPS makes its own.
2. Add the site to the web server you already use.

nginx (save as `/etc/nginx/sites-available/first-hop`, link it in `sites-enabled`):

    server {
        listen 80;
        server_name networklab.api.onpointdev.site;
        location / {
            proxy_pass http://127.0.0.1:8010;
            proxy_set_header Host $host;
        }
    }

    sudo nginx -t && sudo systemctl reload nginx
    sudo certbot --nginx -d networklab.api.onpointdev.site

Caddy (in the Caddyfile):

    networklab.api.onpointdev.site {
        reverse_proxy 127.0.0.1:8010
    }

Open the address on each device, go to My progress, and enter the sync code once.

## Scale

    docker compose up -d --scale api=4     # or change API_COPIES in .env

## Update

    git pull
    docker compose up -d --build

## Backup and restore

Copies are in `backups/`. Also keep some outside the VPS. To restore one:

    docker compose exec -T db pg_restore -U firsthop -d firsthop --clean --if-exists < backups/FILE.dump

## Stop and clean up

    docker compose down         # stops everything, keeps the progress
    docker compose down -v      # also deletes all saved progress
