# erpnext

Custom Frappe/ERPNext Docker image, automatically built and pushed to
[ghcr.io](https://github.com/maki-it/erpnext/pkgs/container/erpnext).

## Installed apps

See [apps.json](./apps.json) for the default list of apps included in the image. 
You can customize this list by modifying `apps.json` and rebuilding the image (see below).

## Versioning

Apps in `apps.json` are pinned to release tags via the `branch` field (e.g. `v16.64.1`).
The field must be named `branch`: other names such as `version` are ignored and the app's default branch (`develop`) is built instead.
[Frappe Framework](https://github.com/frappe/frappe) is pinned in `frappe-version.txt` (e.g. `v16.68.0`).
The build fails if a pin is not a release tag or an installed version differs from its pin.

Images are tagged with the ERPNext version (e.g. `16.64.1`) and additionally with the commit (e.g. `16.64.1-abc1234`).
The version tag moves when another app is updated, so use the commit tag or a digest in deployments.

### Renovate

[Renovate](https://docs.renovatebot.com/) is configured via [`renovate.json`](./renovate.json)
to watch those tags and automatically open a pull request whenever a new release is published
upstream. Frappe and its apps are updated together and are never merged automatically. New major
versions get their own pull request.
Merging the PR into `main` releases the image that was tested in the PR (see [below](#build-and-release)).

### Upgrading an instance

Take a backup, use a specific image tag and run `bench --site <site> migrate` afterwards.
Downgrading a site is not supported, so test major upgrades on a copy first.

### Configuration

`common_site_config.json` must contain the internal address of the backend. Otherwise the `websocket` service
checks sign-ins through the public address:

```bash
bench set-config -g webserver_host backend
bench set-config -gp webserver_port 8000
```

Set these variables if a proxy such as Traefik terminates HTTPS, and only if clients cannot bypass that proxy:

| Service | Variable | Without it |
|---|---|---|
| `frontend` | `TRUST_UPSTREAM_FORWARDED_PROTO: "on"` | Live updates are rejected |
| `backend` | `FORWARDED_ALLOW_IPS: "*"` | OAuth and MCP use `http://` addresses |

[`scripts/compose.test.yml`](./scripts/compose.test.yml) shows a complete stack. It is only meant for tests.

## Local image build

1. Clone this repository:
```bash
git clone https://github.com/maki-it/erpnext
```
2. Define custom apps in `apps.json` (optional, see above).
3. Build the image:
```bash
docker build \
 --build-arg=FRAPPE_VERSION=$(cat frappe-version.txt) \
 --tag=erpnext:local \
 --file=Containerfile .
```

[`Containerfile`](./Containerfile) installs the apps on top of the base images that Frappe publishes for every release.
[`image/`](./image) contains the two start scripts. They are based on
[frappe_docker](https://github.com/frappe/frappe_docker), so check its release notes before a new major version.

## Build and release

Every pull request that changes the image builds it and runs these checks:

- **App compatibility:** each app must support the pinned Frappe version according to its `pyproject.toml`
  ([`scripts/check-compatibility.py`](./scripts/check-compatibility.py)).
- **Upgrade test:** a fresh site with a custom DocType and a custom field is created with the version on `main`
  and migrated to the new version ([`scripts/test-upgrade.sh`](./scripts/test-upgrade.sh)).
- **Stack test:** the migrated site runs with all services behind an HTTPS proxy. Login, files, live updates,
  background jobs and OAuth addresses must work ([`scripts/check-stack.py`](./scripts/check-stack.py)).

They do not cover existing data, so test major upgrades on a copy of the real site as well.

If all checks pass, the image is pushed as `candidate-<hash>`. The hash covers `Containerfile`, `image/`,
`apps.json`, `frappe-version.txt` and the workflow. After the merge, `main` tags exactly this image as the release. It only builds
and tests again if there is no candidate for its content, e.g. because another PR was merged in between.
