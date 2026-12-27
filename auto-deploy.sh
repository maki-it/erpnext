#!/usr/bin/env bash

# Builds the image locally and deploys a demo instance with it.
# https://github.com/frappe/frappe_docker/issues/1640#issuecomment-3303368460

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

# easy-install.py uses ./frappe_docker if it exists
git submodule update --init frappe_docker

curl -fsSL -o easy-install.py https://raw.githubusercontent.com/frappe/bench/develop/easy-install.py

python3 easy-install.py build \
  --frappe-branch="$(cat frappe-version.txt)" \
  --python-version=3.14.2 \
  --node-version=24.14.1 \
  --apps-json=apps.json

python3 easy-install.py deploy \
  --image=custom-apps \
  --version=latest \
  --no-ssl --http-port=8080 \
  --project erp-with-crm \
  --sitename=erp-demo.maki-it.de \
  --app=erpnext \
  --app=crm
