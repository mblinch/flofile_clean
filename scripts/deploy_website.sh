#!/usr/bin/env bash
# Deploy website/ to flofilecaptions.com (Namecheap shared hosting) over SSH.
#
# Needs a Host alias "flofile-site" in ~/.ssh/config, e.g.:
#   Host flofile-site
#     HostName server392.web-hosting.com
#     Port 21098
#     User <cPanel username>
#     IdentityFile ~/.ssh/namecheap_key
#     IdentitiesOnly yes
#
# Usage:
#   scripts/deploy_website.sh          # dry run: lists what would change
#   scripts/deploy_website.sh --live   # uploads for real
#
# Never deletes files on the server (public_html also holds cPanel/SSL files).
set -euo pipefail

cd "$(dirname "$0")/../website"

DRY=--dry-run
if [[ "${1:-}" == "--live" ]]; then DRY=; fi

rsync -rlvzc --itemize-changes ${DRY} \
  --exclude 'README.md' \
  --exclude 'legal/' \
  --exclude 'tool/' \
  --exclude 'src/' \
  --exclude '.DS_Store' \
  -e ssh \
  ./ flofile-site:public_html/

if [[ -n "$DRY" ]]; then
  echo
  echo "Dry run only. Re-run with --live to upload."
fi
