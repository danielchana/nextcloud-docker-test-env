# Configure the reverse proxy

Every service in this test environment runs in its own Docker container, and none of them publishes a port on the host. A single `nginx` container, `reverseproxy`, receives every HTTPS request for `*.<yourdomain>`, terminates SSL with your wildcard certificate, and forwards the request to the right container.

It runs a slightly modified `nginx` image. The `reverseproxy` folder contains:

- `conf/`: one file per site (Nextcloud instances, Nextcloud AIO, Collabora, Keycloak, ...). It is **mounted** into the container at `/etc/nginx/conf.d`, so changes need a reload, not a rebuild.
- `includes/`: settings shared by all sites, such as SSL (`ssl.conf`) and proxy headers (`proxy.conf`). It is **built into** the image, so changes need a rebuild.
- `page-not-found.html`: shown for unknown hostnames and for Nextcloud instances that are not running.
- `Dockerfile` and `build.sh`: build the `reverseproxy` image from the standard `nginx` one.

# How requests are routed

nginx picks a site by the hostname in the request. There are two kinds of site configs in `conf/`.

## Sites with a fixed name

Most services have one fixed hostname and their own config file with an exact `server_name`, for example:

| Hostname | Config | Forwards to |
|---|---|---|
| `cloud.<yourdomain>` | `nextcloud-aio.conf` | Nextcloud AIO (`nextcloud-aio-apache:11000`) |
| `office.<yourdomain>` | Collabora config, see its README | Collabora container |

## Nextcloud instances: one pattern for all of them

The test Nextcloud instances (the "standard" stack) don't need a config each. `conf/nextcloud.conf` takes the instance name from the hostname:

```nginx
server_name ~^(?<instance>[a-z][a-z0-9-]*)\.;

set $nextcloud http://$instance-nextcloud;
set $push      http://$instance-push:7867;
set $appapi    http://$instance-harp:8780;
```

| Request | Forwarded to |
|---|---|
| `https://nc1.<yourdomain>/...` | container `nc1-nextcloud`, port 80 |
| `https://nc1.<yourdomain>/push/...` | container `nc1-push`, port 7867 (notify_push) |
| `https://nc1.<yourdomain>/exapps/...` | container `nc1-harp`, port 8780 (AppAPI HaRP, optional, see [AppAPI](../appapi/README.md#harp)) |
| `https://nc2.<yourdomain>/...` | container `nc2-nextcloud` |

The instance name is the project name given to `docker compose -p <instance>`, which the compose files use to name the containers (see [the Nextcloud README](../nextcloud/standard/README.md)). So starting a new instance needs **no proxy change**: `docker compose -p nc3 ... up -d`, then open `https://nc3.<yourdomain>`.

This works because:

- **Exact names win over patterns.** nginx always prefers an exact `server_name`, so `cloud.<yourdomain>`, `office.<yourdomain>` and any other site with its own config keep their routing. Only hostnames that no other config claims reach the pattern.
- **Containers are looked up on each request.** `resolver 127.0.0.11` makes nginx ask Docker's DNS for `nc3-nextcloud` when a request arrives, not at startup. nginx therefore starts while instances are down, and sees new instances without a restart.
- **Stopped instances get a clean page.** If the container doesn't exist (instance stopped, or a typo in the hostname), nginx shows `page-not-found.html` instead of a bare "502 Bad Gateway".

An instance name must start with a letter and use only lowercase letters, digits and dashes, because it is also a hostname.

To reach an instance, its containers must share a network with the proxy: `<instance>-nextcloud` on `apps` and `<instance>-push` on `push`. The standard compose files already do this. An optional `<instance>-harp` goes on `apps`.

The ports in these addresses (`7867`, `8780`) are ports **inside** each container, not on the host. Every container has its own address, so `nc1-push` and `nc2-push` can both listen on 7867 without conflict. None of these containers publishes a port on the host.

# Set up the reverse proxy

Run every command from the root of the `nextcloud-docker-test-env` folder.

## 1. Point to your SSL certificate

Copy the example and set the two certificate paths, as seen **inside** the container:

```sh
cp apps/reverseproxy/includes/ssl.conf.example apps/reverseproxy/includes/ssl.conf
```

```nginx
ssl_certificate     /etc/letsencrypt/live/<yourdomain>/fullchain.pem;
ssl_certificate_key /etc/letsencrypt/live/<yourdomain>/privkey.pem;
```

With the Let's Encrypt DNS challenge, replace `<yourdomain>` with the name of the folder certbot created under `/etc/letsencrypt/live/` (`sudo ls /etc/letsencrypt/live/`). With mkcert, use the path where you mount your certificates in the `docker run` command below.

`ssl.conf` is specific to your machine and is listed in `.gitignore`.

## 2. Build the `reverseproxy` image

```sh
bash apps/reverseproxy/build.sh
```

## 3. Start the container

```sh
docker run -d --name reverseproxy --restart unless-stopped \
    --network name=apps,ip=172.19.0.1 \
    --network push \
    --volume /etc/letsencrypt/:/etc/letsencrypt/:ro \
    --volume ${PWD}/apps/reverseproxy/conf:/etc/nginx/conf.d:ro \
    reverseproxy
```

- `--network name=apps,ip=172.19.0.1` gives the proxy the fixed address your DNS points `*.<yourdomain>` to. The `apps` network's gateway must therefore be another address, such as `172.19.1.0`, see the [network setup](../../doc/Network%20setup.md).
- `--network push` lets the proxy reach the notify_push containers.
- Mount the whole `/etc/letsencrypt/` folder, not only `live/`: the files in `live/` are links into `archive/`.
- With mkcert, replace the `/etc/letsencrypt/` mount with the folder holding your certificates.

## 4. Check it

```sh
docker logs reverseproxy
```

You should see nginx `start worker process` lines and no `[emerg]` errors. Then open `https://<instance>.<yourdomain>` for a running instance.

# Day-to-day

## After a change in `conf/`

Test the config, then reload it. The reload keeps the container running:

```sh
docker exec reverseproxy nginx -t && docker exec reverseproxy nginx -s reload
```

`nginx -t` only checks the files. Until you reload, nginx keeps serving the old config.

## After a change in `includes/`

`includes/` is part of the image, so rebuild it and recreate the container:

```sh
docker stop reverseproxy && docker rm reverseproxy
bash apps/reverseproxy/build.sh
```

Then run the `docker run` command again.

## After renewing the certificate

nginx keeps the old certificate in memory until it reloads:

```sh
docker exec reverseproxy nginx -s reload
```

To automate it, add `--deploy-hook "docker exec reverseproxy nginx -s reload"` to your certbot renewal.

## Add a site that isn't a Nextcloud instance

Create a new file in `conf/` with an **exact** `server_name` (for example `server_name office.<yourdomain>;`), include `/etc/nginx/includes/ssl.conf`, and forward to the container by name through a variable, so nginx still starts when that container is down:

```nginx
resolver 127.0.0.11 valid=10s;
set $upstream http://my-container:8080;
location / {
    proxy_pass $upstream;
}
```

Then test and reload as above. Because the name is exact, it takes priority over the Nextcloud pattern.

## Add a setting to every Nextcloud instance

Settings added to the `server` block of `conf/nextcloud.conf` apply to all instances at once. To route a path to a per-instance container, build its name from `$instance`, the way `$appapi` points `/exapps/` to `<instance>-harp`.
