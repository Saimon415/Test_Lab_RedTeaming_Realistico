#!/usr/bin/env bash
# Entrypoint di setup del cyber range (wrapper di scripts/bootstrap.sh).
# Uso:  ./setup.sh
# Da host pulito: controlla prerequisiti, prepara chiavi/tfvars, provisiona e verifica.
set -euo pipefail
exec "$(cd "$(dirname "$0")" && pwd)/scripts/bootstrap.sh" "$@"
