#!/bin/sh
# Entrypoint del bastion: firewall default-drop sulla 22, SPA (fwknopd) la apre
# dinamicamente su knock valido. Nessun errore ingoiato.
set -eu

SPA_PORT="${SPA_PORT:-62201}"

# Chiavi host SSH (idempotente: ssh-keygen -A non sovrascrive quelle esistenti).
ssh-keygen -A

# Firewall: INPUT drop di default; 22 chiusa finché fwknopd non la apre.
iptables -F
iptables -P INPUT DROP
iptables -A INPUT -i lo -j ACCEPT
iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
# La porta SPA deve raggiungere fwknopd (knock "muto": nessuna risposta).
iptables -A INPUT -p udp --dport "${SPA_PORT}" -j ACCEPT
# La 22 NON è aperta qui: la aprirà fwknopd per la sorgente autorizzata.

# sshd in background, fwknopd in foreground (PID 1 del container).
/usr/sbin/sshd
echo "[bastion] sshd avviato; 22 chiusa fino a SPA valido su udp/${SPA_PORT}"
exec fwknopd --foreground --verbose
