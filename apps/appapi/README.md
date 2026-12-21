# AppAPI

## Docker Socket Proxy

**Note:** AppAPI via Docker Socket Proxy will be deprecated sooner or later. Using [HaRP](#harp) instead is now advised.

**Warning:** currently, it is not possible to run several AppAPI docker socket proxy on the same docker host or as a shared component between several Nextcloud instances, because exApps names would conflict. There is a public Github issue about it [there](https://github.com/nextcloud/app_api/issues/523). So until this is fixed, you can only have one test instance connected to the docker socket proxy.

## Run the container

```sh
docker run -e NC_HAPROXY_PASSWORD="nextcloud" \
  -v /var/run/docker.sock:/var/run/docker.sock \
  --name appapi -h appapi \
  --restart unless-stopped \
  --privileged \
  --network apps \
  -d ghcr.io/nextcloud/nextcloud-appapi-dsp:release
```

_NB: I removed this part as it seems not to be needed `-e EX_APPS_NET="ipv4@172.19.0.1" \`. However, when installing Flow, I notice that Flow publishes port 8000, so I wonder if their is an interest to keep or not the environment variable. So far, it works without for me._

To stop the container:
```sh
docker stop appapi && docker rm appapi
```

## Connect your Nextcloud instance

- Disaply Name: `Docker Socket Proxy`
- Deployment method: `docker-install`
- Daemon host: `appapi:2375` (`appapi` being the name of the AppAPI container stated in the `docker run` command)
- Nextcloud URL: Nextcloud URL 🙃
- Network: specify the docker network name, in our case `apps`
- HA Proxy password: in our case `nextcloud`
- Compute device: CPU, unless you have a GPU :)

Once configured, you can click the three dots and `Test deploy`. Launch the test, the docker pull image might stay stucked at 76% and a yellow warning may pop up, but wait a bit, and the test should finish all fine.

Then, you can install the Flow app. I always struggle a bit to find it in the app store, so here is the path: select the `Tools` category, and search for `Flow`. It should appear. I don't know why it does not show up in the `Flow` category, nor pops up when you search in the whole app list :/

## HaRP

**Note:** HaRP is the replacement for the previous Docker Socket Proxy. It is the recommended component to deploy ExApps from Nextcloud 32 onward.

Each Nextcloud instance that needs ExApps gets **its own HaRP container, named `<instance>-harp`**, like its other containers (`<instance>-nextcloud`, `<instance>-push`). The reverse proxy already routes `https://<instance>.<yourdomain>/exapps/` to `<instance>-harp` (see `conf/nextcloud.conf`), so nothing changes in the proxy. Instances without a HaRP show the "page not found" page on `/exapps/`.

**Limitation: one instance per ExApp.** All HaRPs share the same Docker engine, and HaRP names ExApp containers `nc_app_<appid>`, with no instance prefix. If two instances deploy the same ExApp, the second deployment **replaces** the first one's container, and the first instance's ExApp stops working. This was tested with AppAPI's `test-deploy` ExApp on nc1 and nc2. Different ExApps on different instances are fine. This is the same container-name problem described for the Docker Socket Proxy above.

### Start HaRP for an instance

Example for `nc1`. Replace `nc1` and `<yourdomain>`, and choose your own shared key:

```sh
docker run -d \
  -e HP_SHARED_KEY="some_very_secure_password" \
  -e NC_INSTANCE_URL="https://nc1.<yourdomain>" \
  -e HP_TRUSTED_PROXY_IPS="172.19.0.0/16,127.0.0.1" \
  -e HP_FRP_DISABLE_TLS="true" \
  -v /var/run/docker.sock:/var/run/docker.sock \
  --name nc1-harp -h nc1-harp \
  --network apps \
  --restart unless-stopped \
  ghcr.io/nextcloud/nextcloud-appapi-harp:release
```

- `NC_INSTANCE_URL`: the one instance this HaRP serves.
- `HP_TRUSTED_PROXY_IPS`: the reverse proxy reaches HaRP from `172.19.0.1`, on the `apps` network.
- **No `-p` options.** Nextcloud, the reverse proxy and the ExApp containers all reach HaRP by its name over the `apps` network, so no port is published on the host. That is also what lets several HaRPs run side by side: each listens on 8780 and 8782 inside its own container, the same way every `<instance>-push` listens on 7867. Publishing `-p 8780:8780` would only allow one HaRP per host.

It is ready when `docker ps` shows it as `healthy`.

### Register it in Nextcloud

With `occ`:

```sh
docker exec -u 33 nc1-nextcloud php occ app_api:daemon:register \
  nc1_harp "HaRP (nc1)" docker-install http nc1-harp:8780 https://nc1.<yourdomain> \
  --net apps --harp --harp_frp_address nc1-harp:8782 \
  --harp_shared_key some_very_secure_password --set-default
```

Or in `Nextcloud admin interface > AppAPI > Register daemon`, choose the **HaRP Proxy (Docker)** template and set:

- HaRP host: `nc1-harp:8780`
- FRP server address: `nc1-harp:8782`
- HaRP shared key: the same as `HP_SHARED_KEY`
- Nextcloud URL: `https://nc1.<yourdomain>`
- Docker network: `apps`

Don't use the **HaRP Proxy (Host)** template or `localhost:8780` addresses. That template is for a Nextcloud installed directly on the host. Inside the Nextcloud and ExApp containers, `localhost` is the container itself, so HaRP can't be reached there. The old screenshot `harp_daemon_config.png` shows that template and is kept for reference only.

### Test deploy

In the AppAPI admin page, click the three dots next to the daemon and `Test deploy`. Or with `occ`:

```sh
docker exec -u 33 nc1-nextcloud php occ app_api:app:register test-deploy nc1_harp \
  --test-deploy-mode --wait-finish \
  --info-xml https://raw.githubusercontent.com/nextcloud/test-deploy/main/appinfo/info.xml
```

It should end with `ExApp test-deploy successfully registered.`, and `docker ps` should show a healthy `nc_app_test-deploy` container on the `apps` network. Remove it afterwards:

```sh
docker exec -u 33 nc1-nextcloud php occ app_api:app:unregister test-deploy --rm-data
```

### Remove HaRP from an instance

```sh
docker exec -u 33 nc1-nextcloud php occ app_api:daemon:unregister nc1_harp
docker rm -f nc1-harp
```

## Troubleshooting

If test deploy fails, checking the logs of all components involved is useful:
- check for 404 or 502 in `docker logs -f reverseproxy`
- check for error messages in `docker logs -f nc1-harp` and `docker logs -f nc_app_test-deploy`
- HaRP refuses direct requests to internal ExApp endpoints such as `/exapps/<app>/heartbeat` and logs `Refusing a request to an internal endpoint`: that is expected, and these requests count as failures for HaRP's brute-force protection, so don't test with them repeatedly
- check for AppAPI related error messages in nextcloud docker logs and in `Nextcloud admin interface > Logging`
