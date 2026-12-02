# Build dei binari di addestramento con TUTTE le mitigazioni attive:
#   -fstack-protector-all  -> stack canary
#   -D_FORTIFY_SOURCE=2     -> hardening libc (richiede -O1+)
#   -fPIE -pie              -> PIE (abilita ASLR del codice)
#   -z relro -z now         -> Full RELRO
#   -z noexecstack          -> NX (stack non eseguibile)
CC      ?= gcc
CFLAGS  ?= -O1 -g -Wall -Wextra -fstack-protector-all -D_FORTIFY_SOURCE=2 -fPIE
LDFLAGS ?= -pie -Wl,-z,relro,-z,now -Wl,-z,noexecstack
BINS    := notesd cfgparse

all: $(BINS)

notesd: src/notesd.c
	$(CC) $(CFLAGS) -o $@ $< $(LDFLAGS)

cfgparse: src/cfgparse.c
	$(CC) $(CFLAGS) -o $@ $< $(LDFLAGS)

clean:
	rm -f $(BINS)

# Test di regressione INTERNO (non per i partecipanti): esegue le PoC in
# solutions/ e verifica che ciascun binario sia effettivamente sfruttabile
# (info-leak -> defeat PIE/ASLR -> dirottamento del flusso -> lettura flag)
# CON tutte le mitigazioni attive. Richiede /flags/notesd.flag e
# /flags/cfgparse.flag (creati automaticamente qui sotto se assenti).
test: $(BINS)
	@test -f /flags/notesd.flag   || (echo 'FLAG{notesd-fnptr-ret2win-PWNED}'  | sudo tee /flags/notesd.flag   >/dev/null 2>&1) || true
	@test -f /flags/cfgparse.flag || (echo 'FLAG{cfgparse-fmtstr-pie-PWNED}'    | sudo tee /flags/cfgparse.flag >/dev/null 2>&1) || true
	python3 solutions/exploit_notesd.py   ./notesd
	python3 solutions/exploit_cfgparse.py ./cfgparse
	@echo "[binaries] regressione OK: entrambi i binari sono sfruttabili con mitigazioni attive"

.PHONY: all clean test
