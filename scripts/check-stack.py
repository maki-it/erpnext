"""Checks a running stack through its HTTPS proxy. Runs in the backend container, see test-upgrade.sh."""

import os
import re
import time

import frappe
import requests
import urllib3

urllib3.disable_warnings()  # The proxy uses a self-signed certificate

SITE = os.environ["SITE"]
URL = f"https://{SITE}"
http = requests.Session()
http.verify = False


def check(name, passed, detail=""):
    print(f"{'ok' if passed else 'FAILED'}: {name} {detail}", flush=True)
    if not passed:
        raise SystemExit(f"{name} failed: {detail}")


def wait_for(name, condition, seconds=120):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        try:
            if condition():
                return check(name, True)
        except requests.RequestException:
            pass
        time.sleep(2)
    check(name, False, f"not ready after {seconds} seconds")


def polling(origin):
    params = {"EIO": "4", "transport": "polling"}
    return requests.get(
        f"{URL}/socket.io/", params=params, headers={"Origin": origin}, verify=False, timeout=30
    ).status_code


wait_for("site responds", lambda: http.get(f"{URL}/api/method/ping", timeout=10).status_code == 200)

page = http.get(f"{URL}/login", timeout=60)
check("login page", page.status_code == 200, page.status_code)
stylesheet = re.search(r'/assets/[^"\']+\.css', page.text)
check("login page has a stylesheet", stylesheet is not None)
check("assets", http.get(URL + stylesheet[0], timeout=30).status_code == 200, stylesheet[0])

login = http.post(f"{URL}/api/method/login", data={"usr": "Administrator", "pwd": "admin"}, timeout=60)
check("login", login.status_code == 200, login.status_code)
check("session cookie is HTTPS only", any(c.name == "sid" and c.secure for c in http.cookies))
user = http.get(f"{URL}/api/method/frappe.auth.get_logged_user", timeout=30).json().get("message")
check("session", user == "Administrator", user)

wait_for("live updates", lambda: polling(URL) == 200, seconds=30)
check("live updates reject other origins", polling("https://example.org") != 200)

resource = http.get(f"{URL}/.well-known/oauth-protected-resource", timeout=30).json().get("resource")
check("OAuth and MCP addresses use HTTPS", resource == URL, resource)

frappe.init(SITE)
frappe.connect()
file = frappe.get_doc(
    {"doctype": "File", "file_name": "upgrade-check.txt", "is_private": 1, "content": "kept"}
).insert()
frappe.db.commit()
check("private file for users", http.get(URL + file.file_url, timeout=30).text == "kept")
guest = requests.get(URL + file.file_url, verify=False, timeout=30).status_code
check("private file is hidden from guests", guest in (401, 403), guest)

for queue in ("short", "default", "long"):
    job = frappe.enqueue("frappe.ping", queue=queue)
    wait_for(f"background job in queue {queue}", lambda: job.get_status(refresh=True) == "finished", seconds=60)
