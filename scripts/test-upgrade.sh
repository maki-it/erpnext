#!/usr/bin/env bash

# Creates a site with OLD_IMAGE, migrates it with NEW_IMAGE and checks that it still works.
# Usage: test-upgrade.sh OLD_IMAGE NEW_IMAGE

# -E: also report failures inside functions
set -Eeuo pipefail

old_image="$1"
new_image="$2"
site="upgrade.localhost"
id="upgrade-test-$$"
db_password="upgrade-test"

cleanup() {
  docker rm -f "${id}-db" "${id}-redis" >/dev/null 2>&1 || true
  docker volume rm -f "${id}-sites" >/dev/null 2>&1 || true
  docker network rm "${id}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

step="setup"
trap 'echo "::error title=Upgrade test failed::Step \"${step}\" failed (${old_image} -> ${new_image})"' ERR

# Runs a bash script from stdin in the bench of the given image
in_bench() {
  docker run --rm -i --network "${id}" -v "${id}-sites:/home/frappe/frappe-bench/sites" \
    -e SITE="${site}" -e DB_PASSWORD="${db_password}" "$1" bash -euo pipefail -s
}

echo "::group::Start database and Redis"
docker network create "${id}" >/dev/null
docker volume create "${id}-sites" >/dev/null
docker run -d --name "${id}-redis" --network "${id}" --network-alias redis redis:8.6-alpine >/dev/null
docker run -d --name "${id}-db" --network "${id}" --network-alias db \
  -e MARIADB_ROOT_PASSWORD="${db_password}" mariadb:11.8 \
  --character-set-server=utf8mb4 --collation-server=utf8mb4_unicode_ci --skip-character-set-client-handshake >/dev/null
for _ in $(seq 60); do
  docker exec "${id}-db" healthcheck.sh --connect --innodb_initialized >/dev/null 2>&1 && ready=1 && break
  sleep 2
done
[ -n "${ready:-}" ]
echo "::endgroup::"

echo "::group::Create site with ${old_image}"
step="create site with old version"
in_bench "${old_image}" <<'SCRIPT'
ls -1 apps > sites/apps.txt
bench set-config -g db_host db
bench set-config -g redis_cache redis://redis:6379/0
bench set-config -g redis_queue redis://redis:6379/1
bench set-config -g redis_socketio redis://redis:6379/1
install=()
for app in erpnext $(grep -vxE 'frappe|erpnext' sites/apps.txt || true); do
  [ -d "apps/${app}" ] && install+=("--install-app=${app}")
done
bench new-site "${SITE}" --mariadb-user-host-login-scope=% \
  --db-root-password "${DB_PASSWORD}" --admin-password admin "${install[@]}" < /dev/null
cd sites
../env/bin/python - <<'PYTHON'
import os
import frappe

frappe.init(os.environ["SITE"])
frappe.connect()
# Customizations a user would make in the UI
frappe.get_doc({
    "doctype": "DocType", "name": "Upgrade Check", "module": "Core", "custom": 1,
    "fields": [{"fieldname": "title", "fieldtype": "Data", "label": "Title"}],
    "permissions": [{"role": "System Manager", "read": 1, "write": 1, "create": 1}],
}).insert()
frappe.get_doc({
    "doctype": "Custom Field", "dt": "Contact", "fieldname": "custom_upgrade_check",
    "fieldtype": "Data", "label": "Upgrade Check", "insert_after": "last_name",
}).insert()
frappe.get_doc({"doctype": "Upgrade Check", "title": "kept"}).insert()
frappe.get_doc({"doctype": "Contact", "first_name": "Upgrade", "custom_upgrade_check": "kept"}).insert()
frappe.db.commit()
print("Installed:", {app: frappe.get_attr(f"{app}.__version__") for app in frappe.get_installed_apps()})
PYTHON
SCRIPT
echo "::endgroup::"

echo "::group::Migrate with ${new_image}"
step="migrate to new version"
in_bench "${new_image}" <<'SCRIPT'
ls -1 apps > sites/apps.txt
bench --site "${SITE}" migrate < /dev/null
SCRIPT
echo "::endgroup::"

echo "::group::Check migrated site"
step="check migrated site"
in_bench "${new_image}" <<'SCRIPT'
cd sites
../env/bin/python - <<'PYTHON'
import os
import frappe
from werkzeug.test import Client

frappe.init(os.environ["SITE"])
frappe.connect()
for app in frappe.get_installed_apps():
    recorded = frappe.db.get_value("Installed Application", {"app_name": app}, "app_version")
    version = frappe.get_attr(f"{app}.__version__")
    print(f"{app}: {version}")
    assert recorded == version, f"{app}: database is at {recorded}, code is at {version}"
assert frappe.db.get_value("Upgrade Check", {"title": "kept"}), "Custom DocType record was lost"
assert frappe.db.exists("Contact", {"custom_upgrade_check": "kept"}), "Custom field value was lost"
for doctype in ("Upgrade Check", "Contact"):
    frappe.get_doc(doctype, frappe.db.get_value(doctype, {})).save()
frappe.db.rollback()
frappe.destroy()

import frappe.app

client = Client(frappe.app.application)
for path in ("/api/method/ping", "/login"):
    status = client.get(path, headers={"Host": os.environ["SITE"]}).status_code
    print(f"GET {path}: {status}")
    assert status == 200, f"GET {path} returned {status}"
PYTHON
SCRIPT
echo "::endgroup::"

echo "::notice title=Upgrade test passed::${old_image} -> ${new_image}"
