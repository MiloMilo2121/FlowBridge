#!/usr/bin/env bash
#
# Per installare FlowBridge con il proprio account Apple: Apple non assegna gli stessi
# identificativi (app e gruppo condiviso) a due account, quindi si mette il proprio prefisso
# al posto di com.marcomilanello e si rigenera il progetto.
#
# Uso: ./scripts/personalizza.sh com.tuonome
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

nuovo="${1:?Uso: ./scripts/personalizza.sh com.tuonome}"
# Solo lettere, numeri e trattini fra i punti: e' anche cio' che rende sicura la sostituzione qui sotto.
[[ "$nuovo" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]] || { echo "Prefisso non valido: $nuovo (esempio: com.tuonome)" >&2; exit 1; }

grep -rl "com\.marcomilanello" project.yml Configuration Entitlements Sources | xargs sed -i '' "s/com\.marcomilanello/$nuovo/g"
xcodegen generate
echo "Fatto: ora apri FlowBridge.xcodeproj e scegli il tuo Team in Signing & Capabilities."
