#!/usr/bin/env bash
set -euo pipefail
owner=3f2f50ce-7f57-43ca-94d6-b922209a1470
virt-fw-vars -i "$1" -o vars.fd --secure-boot --no-microsoft \
    --set-pk "$owner" "$2" --add-kek "$owner" "$2" --add-db "$owner" "$2"
