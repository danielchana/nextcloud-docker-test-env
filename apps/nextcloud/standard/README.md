# Launch a Nextcloud instance

A "standard" Nextcloud instance is a small set of containers started together with `docker compose`. You can run as many instances side by side as you like: each one gets its own name, its own containers, its own data, and its own address.

**The instance name is the only thing you choose.** It is the project name given to `docker compose -p <instance>`, and everything else follows from it:

| | For an instance named `nc1` |
|---|---|
| Address | `https://nc1.<yourdomain>` |
| Containers | `nc1-nextcloud`, `nc1-cron`, `nc1-push`, `nc1-db`, `nc1-cache` |
| Volumes (data) | `nc1_nextcloud`, `nc1_db` |
| Instance name shown in Nextcloud | `nc1` |

The reverse proxy routes `https://<instance>.<yourdomain>` to the `<instance>-nextcloud` container with a single hostname pattern, so a new instance needs no proxy change. See [the reverse proxy README](../../reverseproxy/README.md#how-requests-are-routed).

An instance name must start with a letter and use only lowercase letters, digits and dashes, because it is also a hostname.

# What an instance is made of

## Compose files

| File | Services |
|---|---|
| `nextcloud.yml` | `nextcloud` (web server, Apache + PHP), `cron` (background jobs), `push` (notify_push) |
| `mariadb.yml` | `db` (MariaDB) |
| `redis.yml` | `cache` (Redis) |

All three files are passed together to every `docker compose` command.

## Container names

By default, Docker Compose names containers `<project>-<service>-<number>`, such as `nc1-nextcloud-1`. The number is the replica index: Compose can run several copies of one service (`docker compose up --scale nextcloud=3` would create `-1`, `-2` and `-3`).

The compose files here set `container_name: ${COMPOSE_PROJECT_NAME}-<service>` instead, which gives `nc1-nextcloud` with no number. `COMPOSE_PROJECT_NAME` is filled in by Compose with the `-p` value. The trade-off is that these services can't be scaled to several copies, which a test instance doesn't need.

## Networks

| Network | Used by | Purpose |
|---|---|---|
| `apps` (shared) | `nextcloud`, `cron` | reached by the reverse proxy and other services (Collabora, Keycloak, ...) |
| `push` (shared) | `push` | reached by the reverse proxy for `/push/` |
| `databases` (shared) | `db` | reached by Adminer |
| `<instance>_local` | all five | private to the instance; services find each other by service name (`db`, `cache`, `nextcloud`) |

## Configuration

Settings come from four places:

- **The compose files**: admin account (`admin`/`admin`), database credentials, Redis host, trusted proxies, and `INSTANCE_NAME` (the project name).
- **[versions.env](../versions.env)**: image versions, see [Choose the versions](#choose-the-versions).
- **`nextcloud.env`**: your domain and mail settings, see below.
- **The [post-installation hook](./hooks/post-installation/script.sh)**: runs once, when the instance is first installed. It disables a few apps, enables notify_push, creates test users (alice, bob, charlie, david, eve, with their name as password), and applies the per-instance settings.

The per-instance settings used to be a manual step. The hook now sets them from `INSTANCE_NAME` and `NC_DOMAIN`:

- instance name (theming): `<instance>`
- `overwrite.cli.url`: `https://<instance>.<yourdomain>`
- notify_push endpoint: `https://<instance>.<yourdomain>/push`

All the environment variables of the Nextcloud image are listed [here](https://github.com/nextcloud/docker#auto-configuration-via-environment-variables), and the hook folders [here](https://github.com/nextcloud/docker#auto-configuration-via-hook-folders).

# One-time preparation

Run every command from the root of the `nextcloud-docker-test-env` folder. The reverse proxy must already be running, see [its README](../../reverseproxy/README.md).

## Create `nextcloud.env`

```sh
cp apps/nextcloud/nextcloud.env.example apps/nextcloud/nextcloud.env
```

Replace `<yourdomain>` in two places:

- `NC_DOMAIN=<yourdomain>`: the domain the instances live under. An instance named `nc1` answers at `https://nc1.<yourdomain>`.
- `NEXTCLOUD_TRUSTED_DOMAINS=nextcloud *.<yourdomain>`: keep `nextcloud` in the list, because notify_push reaches Nextcloud by that internal name.

`nextcloud.env` can hold real mail passwords, so it is listed in `.gitignore`.

## Choose the versions

The Nextcloud and notify_push versions are set in [versions.env](../versions.env):

- `NC_VERSION`: the `nextcloud` image tag for the `nextcloud` and `cron` services (default `35`). Pin a major version (`34`, `35`) rather than `latest`/`stable`, which move to the next major on their own.
- `NOTIFY_PUSH_VERSION`: the notify_push binary built into the `notify_push` image. It must have the same major.minor as the notify_push app installed in Nextcloud, otherwise `occ notify_push:self-test` fails.

Every `docker compose` command below passes this file with `--env-file apps/nextcloud/versions.env`.

## Build the notify_push image

Once, and again whenever `NOTIFY_PUSH_VERSION` changes:

```sh
bash apps/nextcloud/notify_push/build.sh
```

# Launch an instance

```sh
docker compose --env-file apps/nextcloud/versions.env -p nc1 \
    -f apps/nextcloud/standard/mariadb.yml \
    -f apps/nextcloud/standard/nextcloud.yml \
    -f apps/nextcloud/standard/redis.yml \
    up -d
```

The first start installs Nextcloud and runs the post-installation hook, which takes a minute or two. Follow it with:

```sh
docker logs -f nc1-nextcloud
```

It is ready when you see:

```log
[core:notice] [pid 1:tid 1] AH00094: Command line: 'apache2 -D FOREGROUND'
```

Then open `https://nc1.<yourdomain>` and log in with `admin`/`admin`. There is nothing else to set up: the proxy already routes the new name, and the hook has set the instance name, URL and notify_push.

## Check it

```sh
docker ps --filter name=nc1-
```

```sh
docker exec -u 33 nc1-nextcloud php occ notify_push:self-test
```

All self-test lines should start with `✓`.

## Several instances

Run the same command with another name: `-p nc2`, `-p test`, `-p demo`, and so on. Each instance is reachable at its own address right away.

# Stop, restart, remove

Stop an instance (containers removed, data kept):

```sh
docker compose --env-file apps/nextcloud/versions.env -p nc1 -f apps/nextcloud/standard/mariadb.yml -f apps/nextcloud/standard/nextcloud.yml -f apps/nextcloud/standard/redis.yml down
```

Start it again with the same `up -d` command. While it is stopped, `https://nc1.<yourdomain>` shows the "page not found" page.

Remove it completely, for a fresh start, after `down`:

```sh
docker volume rm nc1_nextcloud nc1_db
```

# Upgrade an instance to a newer Nextcloud

A new instance can start directly on any supported version. An existing instance can only move up **one major version at a time** (for example 33 → 34 → 35): the image refuses to start if you skip one.

For each step:

1. Set `NC_VERSION` in [versions.env](../versions.env) to the next major version.
2. Run the same `docker compose [...] up -d` command again. The image upgrades the instance and runs the `post-upgrade` hook.
3. Run cron two or three times so background migrations finish before the next step:
   ```sh
   docker exec -u 33 nc1-cron php -f /var/www/html/cron.php
   ```
4. If the notify_push app was updated to a new major.minor, set `NOTIFY_PUSH_VERSION` to match, rebuild the image with `build.sh`, and run `docker compose [...] up -d` again.

# Instances created before the naming change

Instances started with older versions of these files have containers named `<instance>-nextcloud-1`, `<instance>-push-1`, and so on. Running the `up -d` command again recreates them with the new names. The data is kept, since it lives in the volumes.

The per-instance settings were applied by hand on those instances, and the hook only runs on a first install, so nothing else needs to change.

# Change the cron frequency

Background jobs run every 5 minutes. To run them every minute instead:

```sh
docker exec nc1-cron sh -c "echo '* * * * * php -f /var/www/html/cron.php' > /var/spool/cron/crontabs/www-data"
```

The change lasts until the `cron` container is recreated.
