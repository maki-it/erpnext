#!/usr/bin/env bash

# Creates a site with OLD_IMAGE, migrates it with NEW_IMAGE, starts the complete stack behind an
# HTTPS proxy and checks that it works. Use the same image twice to test a new installation.
# Usage: test-upgrade.sh OLD_IMAGE NEW_IMAGE

# -E: also report failures inside functions
set -Eeuo pipefail

old_image="$1"
new_image="$2"
export IMAGE="${old_image}"

compose() {
  docker compose -p "upgrade-test-$$" -f "$(dirname "${BASH_SOURCE[0]}")/compose.test.yml" "$@"
}
trap 'compose down --volumes >/dev/null 2>&1 || true' EXIT

step="setup"
on_error() {
  echo "::endgroup::"
  echo "::group::Container logs"
  compose ps --all || true
  compose logs --tail 40 || true
  echo "::endgroup::"
  echo "::error title=Upgrade test failed::Step \"${step}\" failed (${old_image} -> ${new_image})"
}
trap on_error ERR

# Runs a bash script from stdin in the bench of the current image
in_bench() {
  compose run --rm --no-deps -T backend bash -euo pipefail -s
}

echo "::group::Start database and Redis"
compose up --detach --wait --quiet-pull db redis
echo "::endgroup::"

echo "::group::Create site with ${old_image}"
step="create site with old version"
in_bench <<'SCRIPT'
ls -1 apps > sites/apps.txt
bench set-config -g db_host db
bench set-config -g redis_cache redis://redis:6379/0
bench set-config -g redis_queue redis://redis:6379/1
bench set-config -g redis_socketio redis://redis:6379/1
bench set-config -gp socketio_port 9000
bench set-config -g webserver_host backend
bench set-config -gp webserver_port 8000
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
export IMAGE="${new_image}"
in_bench <<'SCRIPT'
ls -1 apps > sites/apps.txt
bench --site "${SITE}" migrate < /dev/null
SCRIPT
echo "::endgroup::"

echo "::group::Check migrated site"
step="check migrated site"
in_bench <<'SCRIPT'
cd sites
../env/bin/python - <<'PYTHON'
import os
import frappe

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
PYTHON
SCRIPT
echo "::endgroup::"

echo "::group::Check complete stack behind HTTPS"
step="check complete stack"
compose up --detach --quiet-pull
compose exec -T -w /home/frappe/frappe-bench/sites backend ../env/bin/python - < "$(dirname "${BASH_SOURCE[0]}")/check-stack.py"
step="check that all services keep running"
[ -z "$(compose ps --all --quiet --status exited --status restarting)" ]
echo "::endgroup::"

echo "::notice title=Upgrade test passed::${old_image} -> ${new_image}"
