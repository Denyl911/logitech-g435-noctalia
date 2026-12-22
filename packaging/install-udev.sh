#!/usr/bin/env bash
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
  echo "run me with sudo: sudo $0" >&2
  exit 1
fi

here=$(cd -- "$(dirname -- "$0")" && pwd)
install -m 0644 "$here/70-logitech-g435.rules" /etc/udev/rules.d/
udevadm control --reload
udevadm trigger --subsystem-match=hidraw

echo "Installed 70-logitech-g435.rules; replug the G435 or wait for udev to apply it."