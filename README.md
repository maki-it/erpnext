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
The smoke test fails the build if an installed version differs from its pin.

Images are tagged with the ERPNext version (e.g. `16.64.1`) and additionally with the commit (e.g. `16.64.1-abc1234`).

### Renovate

[Renovate](https://docs.renovatebot.com/) is configured via [`renovate.json`](./renovate.json)
to watch those tags and automatically open a pull request whenever a new release is published
upstream. Merging the PR into `main` triggers a new Docker image build and push.

## Local image build

1. Clone this repository with submodules:
2. Define custom apps in `apps.json` (optional, see above).
3. Build the image:
```bash
docker build \
 --build-arg=FRAPPE_PATH=https://github.com/frappe/frappe \
 --build-arg=FRAPPE_BRANCH=$(cat frappe-version.txt) \
 --secret=id=apps_json,src=apps.json \
 --tag=custom:16 \
 --file=frappe_docker/images/layered/Containerfile frappe_docker
```
