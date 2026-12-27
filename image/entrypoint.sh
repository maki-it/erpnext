#!/bin/bash
# Runs before every command: links the assets of this image into the sites volume
set -e

bench=/home/frappe/frappe-bench
rm -rf "${bench}/sites/assets"
ln -sfn "${bench}/assets" "${bench}/sites/assets"

exec "$@"
