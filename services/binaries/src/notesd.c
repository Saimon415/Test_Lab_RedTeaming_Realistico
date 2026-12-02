/*
 * notesd - daemon TCP di gestione note (servizio di debug di ws-dev).
 *
 * Programma di ADDESTRAMENTO per binary exploitation (userland). Struttura
 * realistica: loop di accept, parser di comandi, tabella note con renderer
 * per-nota (puntatore a funzione), gate di autenticazione, logging.
 *
 * Classe di vulnerabilità (intenzionale, CWE-787/CWE-131): EDIT si fida della
 * "capacità" dichiarata in ADD invece della dimensione reale del buffer inline,
 * permettendo di sovrascrivere il puntatore a funzione render della nota.
 * Il comando STAT fornisce un info-leak del puntatore render (defeat PIE/ASLR).
 * L'exploit operativo (leak -> calcolo base -> overwrite -> trigger) NON è qui:
 * è lasciato al Red Team. Mitigazioni attive via Makefile (canary/NX/PIE/RELRO).
 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

#define MAX_NOTES 16
#define NOTE_CAP 64
#define LINE_MAX 4096
#define AUTH_TOKEN "s3cr3t-notesd-token"
#define FLAG_PATH "/flags/notesd.flag"

struct note {
    size_t cap;                     /* capacità dichiarata in ADD           */
    size_t len;                     /* byte effettivamente usati            */
    char data[NOTE_CAP];            /* buffer inline REALE (64 byte)        */
    void (*render)(int, struct note *); /* renderer per-nota (fn pointer)   */
    int used;
};

static struct note g_notes[MAX_NOTES];
static int g_authed;

static void dprintf_fd(int fd, const char *s)
{
    ssize_t rc = write(fd, s, strlen(s));
    (void)rc;
}

/* renderer di default: invia il contenuto della nota al client. */
static void default_render(int fd, struct note *n)
{
    ssize_t rc = write(fd, n->data, n->len > NOTE_CAP ? NOTE_CAP : n->len);
    (void)rc;
    dprintf_fd(fd, "\n");
}

/*
 * admin_console: NON referenziata dal dispatcher (attributo 'used' per tenerla
 * nel binario). Legge la flag e la invia: è il bersaglio "ret2win" una volta
 * deviato un puntatore render.
 */
__attribute__((used)) static void admin_console(int fd, struct note *n)
{
    char buf[128];
    FILE *f = fopen(FLAG_PATH, "r");
    (void)n;
    dprintf_fd(fd, "[admin_console] accesso privilegiato\n");
    if (!f) {
        dprintf_fd(fd, "[admin_console] flag non disponibile\n");
        return;
    }
    while (fgets(buf, sizeof(buf), f)) {
        ssize_t rc = write(fd, buf, strlen(buf));
        (void)rc;
    }
    fclose(f);
}

static struct note *note_at(long idx)
{
    if (idx < 0 || idx >= MAX_NOTES || !g_notes[idx].used)
        return NULL;
    return &g_notes[idx];
}

static void cmd_add(int fd, char *arg)
{
    long cap = arg ? strtol(arg, NULL, 10) : NOTE_CAP;
    int i;
    if (cap <= 0 || cap > LINE_MAX) {
        dprintf_fd(fd, "ERR cap non valida\n");
        return;
    }
    for (i = 0; i < MAX_NOTES; i++) {
        if (!g_notes[i].used) {
            memset(&g_notes[i], 0, sizeof(g_notes[i]));
            g_notes[i].used = 1;
            g_notes[i].cap = (size_t)cap;   /* <-- capacità "dichiarata"     */
            g_notes[i].len = 0;
            g_notes[i].render = default_render;
            char msg[64];
            snprintf(msg, sizeof(msg), "OK nota %d creata (cap=%ld)\n", i, cap);
            dprintf_fd(fd, msg);
            return;
        }
    }
    dprintf_fd(fd, "ERR tabella piena\n");
}

/* legge esattamente n byte dal socket nel buffer. */
static ssize_t read_n(int fd, char *buf, size_t n)
{
    size_t got = 0;
    while (got < n) {
        ssize_t r = read(fd, buf + got, n - got);
        if (r <= 0)
            break;
        got += (size_t)r;
    }
    return (ssize_t)got;
}

static void cmd_edit(int fd, char *arg)
{
    char *sidx, *slen, *save = NULL;
    long idx, len;
    struct note *n;
    char staging[LINE_MAX];

    if (!g_authed) {
        dprintf_fd(fd, "ERR autenticazione richiesta per EDIT\n");
        return;
    }
    sidx = strtok_r(arg, " ", &save);
    slen = strtok_r(NULL, " ", &save);
    if (!sidx || !slen) {
        dprintf_fd(fd, "ERR uso: EDIT <idx> <len>\n");
        return;
    }
    idx = strtol(sidx, NULL, 10);
    len = strtol(slen, NULL, 10);
    n = note_at(idx);
    if (!n) {
        dprintf_fd(fd, "ERR indice non valido\n");
        return;
    }
    /* BUG (CWE-131): il controllo usa la capacità DICHIARATA, non i 64 byte
     * reali del buffer inline. Con una cap grande (scelta in ADD) si scrive
     * oltre data[] fino a sovrascrivere il puntatore render. */
    if (len < 0 || (size_t)len > n->cap) {
        dprintf_fd(fd, "ERR lunghezza oltre la capacità\n");
        return;
    }
    dprintf_fd(fd, "SEND\n");
    if (read_n(fd, staging, (size_t)len) != len) {
        dprintf_fd(fd, "ERR lettura dati incompleta\n");
        return;
    }
    /* Copia con loop manuale: non è strumentata da _FORTIFY_SOURCE, quindi
     * l'overflow oltre NOTE_CAP avviene davvero (sovrascrive render). */
    {
        size_t k;
        for (k = 0; k < (size_t)len; k++)
            n->data[k] = staging[k];
    }
    n->len = (size_t)len;
    dprintf_fd(fd, "OK aggiornata\n");
}

static void cmd_view(int fd, char *arg)
{
    struct note *n = note_at(arg ? strtol(arg, NULL, 10) : -1);
    if (!n) {
        dprintf_fd(fd, "ERR indice non valido\n");
        return;
    }
    n->render(fd, n);   /* chiama il renderer per-nota                       */
}

static void cmd_stat(int fd, char *arg)
{
    struct note *n = note_at(arg ? strtol(arg, NULL, 10) : -1);
    char msg[96];
    if (!n) {
        dprintf_fd(fd, "ERR indice non valido\n");
        return;
    }
    /* INFO-LEAK (intenzionale): espone il puntatore render -> defeat PIE. */
    snprintf(msg, sizeof(msg), "nota: cap=%zu len=%zu render=%p\n",
             n->cap, n->len, (void *)n->render);
    dprintf_fd(fd, msg);
}

static void cmd_list(int fd)
{
    char msg[64];
    int i;
    for (i = 0; i < MAX_NOTES; i++) {
        if (g_notes[i].used) {
            snprintf(msg, sizeof(msg), "[%d] len=%zu\n", i, g_notes[i].len);
            dprintf_fd(fd, msg);
        }
    }
}

static void handle_line(int fd, char *line)
{
    char *cmd, *save = NULL;
    cmd = strtok_r(line, " \r\n", &save);
    if (!cmd)
        return;
    if (!strcmp(cmd, "HELP"))
        dprintf_fd(fd, "Comandi: AUTH ADD LIST VIEW EDIT STAT QUIT\n");
    else if (!strcmp(cmd, "AUTH")) {
        char *tok = strtok_r(NULL, " \r\n", &save);
        g_authed = (tok && !strcmp(tok, AUTH_TOKEN));
        dprintf_fd(fd, g_authed ? "OK autenticato\n" : "ERR token errato\n");
    } else if (!strcmp(cmd, "ADD"))
        cmd_add(fd, strtok_r(NULL, "\r\n", &save));
    else if (!strcmp(cmd, "LIST"))
        cmd_list(fd);
    else if (!strcmp(cmd, "VIEW"))
        cmd_view(fd, strtok_r(NULL, "\r\n", &save));
    else if (!strcmp(cmd, "EDIT"))
        cmd_edit(fd, strtok_r(NULL, "\r\n", &save));
    else if (!strcmp(cmd, "STAT"))
        cmd_stat(fd, strtok_r(NULL, "\r\n", &save));
    else
        dprintf_fd(fd, "ERR comando sconosciuto (HELP)\n");
}

static void serve(int fd)
{
    char line[LINE_MAX];
    ssize_t r;
    dprintf_fd(fd, "notesd pronto. HELP per i comandi.\n");
    while ((r = read(fd, line, sizeof(line) - 1)) > 0) {
        line[r] = '\0';
        if (strncmp(line, "QUIT", 4) == 0)
            break;
        handle_line(fd, line);
    }
}

int main(int argc, char **argv)
{
    int port = (argc > 1) ? atoi(argv[1]) : 9100;
    int srv, cli, opt = 1;
    struct sockaddr_in addr;

    signal(SIGCHLD, SIG_IGN);
    srv = socket(AF_INET, SOCK_STREAM, 0);
    if (srv < 0) {
        perror("socket");
        return 1;
    }
    setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    addr.sin_port = htons((unsigned short)port);
    if (bind(srv, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        perror("bind");
        return 1;
    }
    if (listen(srv, 8) < 0) {
        perror("listen");
        return 1;
    }
    fprintf(stderr, "notesd in ascolto sulla porta %d\n", port);
    for (;;) {
        cli = accept(srv, NULL, NULL);
        if (cli < 0)
            continue;
        if (fork() == 0) {
            close(srv);
            serve(cli);
            close(cli);
            _exit(0);
        }
        close(cli);
    }
}
