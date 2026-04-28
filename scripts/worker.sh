#!/bin/bash
set -euo pipefail

if [ ! -f /vagrant/join.sh ]; then
  echo "ERROR: /vagrant/join.sh no existe. ¿Se ejecutó master.sh primero?"
  exit 1
fi

echo ">>> [worker] Uniendose al cluster"
bash /vagrant/join.sh

echo ">>> [worker] DONE"
