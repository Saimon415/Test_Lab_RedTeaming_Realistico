# Principi di ingegneria (non negoziabili)

Questi quattro principi guidano ogni riga di questo repository. Ogni fase della
build deve rispettarli e ogni review li usa come criterio di accettazione.

## 1. Setup idempotenti e auto-verificanti

- Rieseguire `range up` su un range già attivo **non deve rompere nulla** e non
  deve produrre modifiche spurie (Ansible: `changed=0` a convergenza).
- Ogni ruolo Ansible ha un `tasks/verify.yml` che **dimostra** lo stato atteso
  (servizio attivo, porta raggiungibile, flag presente, regola caricata).
- Niente comandi "a mano": tutto passa da Terraform/Ansible versionati.

**Come lo imponiamo:** moduli dichiarativi (non `shell`/`command` quando esiste
un modulo); `creates:`/`changed_when:` espliciti sui comandi; `verify.yml` per
ruolo incluso in `playbooks/99-verify.yml`.

## 2. Progettare per il restart, non per il primo avvio

- Il range viene spento, riavviato, snapshot-ato e resettato di continuo. Lo
  stato deve **riconvergere**, non assumere un filesystem vergine.
- I servizi dipendono da *readiness*, non da `sleep`: si attende la condizione
  (porta/health) con un timeout finito.
- Le VM hanno `qemu-guest-agent` per snapshot consistenti (fsfreeze) e ripartono
  da cloud-init idempotente.

**Come lo imponiamo:** `scripts/lib.sh::retry` (attese limitate, mai infinite);
`wait_for`/`uri` nei verify; baseline snapshot come sorgente di verità per `reset`.

## 3. Non ingoiare errori

- `set -euo pipefail` in **tutti** gli script di shell (`scripts/lib.sh`).
- **Vietato** `ignore_errors: true` per nascondere un fallimento; se un errore è
  atteso si gestisce con `failed_when:`/`rescue:` **documentato**, mai silenzioso.
- `ansible.cfg`: `any_errors_fatal = True`, `force_handlers = True`.
- `die()` stampa il motivo e termina con exit code ≠ 0: niente fallimenti muti.

## 4. Dimostrare prima di dichiarare "fatto"

- Nessun componente è "pronto" finché il suo check automatico non passa.
- `range up` termina **sempre** con `range verify`; se il verify fallisce,
  l'intero comando fallisce.
- I check sono funzionali, non cosmetici: per la web app si verifica che una
  catena sia *raggiungibile* (flag ottenibile), non solo che il container sia up.

**Gate della build:** `make lint` (statico) + `range verify` (funzionale) devono
essere verdi prima di marcare una fase come completata in `README.md`.
