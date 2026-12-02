# Binari di addestramento (binary exploitation, userland)

Due programmi nativi con struttura interna realistica e **tutte le mitigazioni
attive** (stack canary, NX, PIE/ASLR, Full RELRO — vedi `Makefile`). Sono i
*target*: l'exploit è lasciato al Red Team. Eseguono interamente in userland.

## notesd (servizio TCP, porta 9100)

Daemon di gestione note con: loop di `accept`/`fork`, parser di comandi
(`AUTH/ADD/LIST/VIEW/EDIT/STAT`), tabella note con **renderer per-nota**
(puntatore a funzione) e gate di autenticazione.

- **Classe**: CWE-131/CWE-787. `EDIT` valida la lunghezza contro la *capacità
  dichiarata* in `ADD` invece dei 64 byte reali del buffer inline, permettendo
  di sovrascrivere il puntatore `render`.
- **Info-leak**: `STAT` espone l'indirizzo del renderer → defeat PIE/ASLR.
- **Bersaglio**: `admin_console()` (non referenziata) legge `/flags/notesd.flag`.
- **Percorso previsto**: leak con `STAT` → calcolo base PIE → `EDIT` per
  deviare `render` su `admin_console` → `VIEW` per innescarlo. NX impone
  riuso di codice (ret2win/ROP), non shellcode.
- **Detection**: Falco/auditd su crash ripetuti del servizio, `fork` anomali,
  lettura di `/flags/*` da `notesd`.

## cfgparse (tool locale)

Parser di configurazione con sezioni `[..]`, `key=value`, direttive `set` e
`include` ricorsivo, e tabella dei simboli su heap.

- **Catena a 2 bug**:
  1. CWE-134 format string in `log_unknown()` (direttiva sconosciuta usata come
     formato, es. `%p %p …`) → leak di un puntatore di codice → base PIE.
  2. CWE-121 stack buffer overflow in `handle_set()` (copia di `ctx.name` senza
     bound) → sovrascrittura del **callback `ctx.post`** adiacente sullo stack.
     Il callback viene invocato *prima* dell'epilogo della funzione, quindi lo
     **stack canary non entra in gioco**: basta il leak del punto 1, non serve
     il canary. Il puntatore è `volatile` per impedire la devirtualizzazione
     del compilatore.
- **Bersaglio**: `load_admin_profile()` (non referenziata) legge
  `/flags/cfgparse.flag`.
- **Percorso previsto**: `%p`-leak → calcolo base PIE (match sul puntatore di
  codice, low-12 bit invarianti sotto ASLR) → `set <64 byte> + &load_admin` →
  dirottamento di `ctx.post`. NX impone riuso di codice, non shellcode.
- **Detection**: auditd su crash/`SIGSEGV`, esecuzione di `cfgparse` con input
  anomali, lettura di `/flags/*`.

## Build e verifica mitigazioni

```bash
make                 # produce ./notesd e ./cfgparse
# verifica rapida (atteso: Full RELRO, NX on, PIE, canary presenti)
for b in notesd cfgparse; do readelf -d $b | grep -q BIND_NOW && echo "$b RELRO full"; done
```

## solutions/ — PoC INTERNE (non distribuire ai partecipanti)

`solutions/exploit_notesd.py` e `solutions/exploit_cfgparse.py` sono exploit
funzionanti che **dimostrano la solvibilità** di ciascun binario con tutte le
mitigazioni attive: info-leak → defeat PIE/ASLR → dirottamento del flusso →
lettura della flag. Servono come **test di regressione interni** e vanno tenute
privato: non fanno parte del materiale consegnato al Red Team.

```bash
make test            # esegue entrambe le PoC; verde = binari sfruttabili
```

Entrambe passano in modo deterministico (8/8 su esecuzioni ripetute). Le PoC
gestiscono gli indirizzi con byte non validi (`0x00`/`0x0a`) dovuti all'ASLR
riprovando automaticamente.
