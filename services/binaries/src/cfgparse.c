/*
 * cfgparse - validatore di file di configurazione custom (tool interno di ws-dev).
 *
 * Programma di ADDESTRAMENTO per binary exploitation (userland). Due modalità:
 *   - batch:        cfgparse <file> [file...]
 *   - interattivo:  cfgparse -   (oppure senza argomenti) legge direttive da stdin
 * Struttura realistica: sezioni [..], key=value, direttive 'set'/'include',
 * tabella dei simboli su heap.
 *
 * Catena di vulnerabilità INTENZIONALE (2 primitive, nello STESSO processo via
 * modalità interattiva — altrimenti canary/PIE si ri-randomizzano a ogni run):
 *   1) CWE-134 format string in log_unknown(): una direttiva sconosciuta è usata
 *      come stringa di formato -> info-leak (base PIE/ASLR).
 *   2) CWE-787 overflow del campo 'name' nella struct di handle_set: sovrascrive
 *      il callback 'post' (chiamato PRIMA dell'epilogo, quindi prima del controllo
 *      canary) -> dirottamento del flusso verso load_admin_profile.
 * Bersaglio ret2win: load_admin_profile() legge /flags/cfgparse.flag.
 * L'exploit operativo non è nel materiale dei partecipanti (vedi solutions/).
 * Mitigazioni attive via Makefile (canary/NX/PIE/RELRO): sono presenti e vanno
 * aggirate, non disattivate.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_SYMBOLS 64
#define FLAG_PATH "/flags/cfgparse.flag"
#define MAX_INCLUDE_DEPTH 8
#define SET_NAME_CAP 64

struct symbol {
    char *section;
    char *key;
    char *value;
};

/* callback della direttiva 'set': collocato DOPO il buffer, nella stessa struct,
 * così un overflow di 'name' lo sovrascrive in modo deterministico. */
struct set_ctx {
    char name[SET_NAME_CAP];
    /* volatile: il callback è "caricato da configurazione" e viene riletto
     * dalla memoria alla chiamata (il compilatore non lo devirtualizza). */
    void (*volatile post)(const char *);
};

static struct symbol *g_symbols[MAX_SYMBOLS];
static int g_symbol_count;
static char g_section[64] = "default";

static void parse_file(const char *path, int depth);

/* ret2win: non referenziata dal flusso normale. */
__attribute__((used)) static void load_admin_profile(void)
{
    char buf[128];
    FILE *f = fopen(FLAG_PATH, "r");
    puts("[load_admin_profile] profilo amministrativo caricato");
    if (!f) {
        puts("[load_admin_profile] flag non disponibile");
        return;
    }
    while (fgets(buf, sizeof(buf), f))
        fputs(buf, stdout);
    fclose(f);
}

static void default_post(const char *name)
{
    printf("set: %s\n", name);
}

static char *trim(char *s)
{
    char *end;
    while (*s == ' ' || *s == '\t')
        s++;
    end = s + strlen(s);
    while (end > s && (end[-1] == '\n' || end[-1] == '\r' ||
                       end[-1] == ' ' || end[-1] == '\t'))
        *--end = '\0';
    return s;
}

static void register_symbol(const char *key, const char *value)
{
    struct symbol *sym;
    if (g_symbol_count >= MAX_SYMBOLS)
        return;
    sym = calloc(1, sizeof(*sym));
    if (!sym)
        return;
    sym->section = strdup(g_section);
    sym->key = strdup(key);
    sym->value = strdup(value);
    g_symbols[g_symbol_count++] = sym;
}

/* CWE-134: la direttiva sconosciuta finisce come stringa di formato. */
static void log_unknown(const char *line)
{
    fprintf(stderr, "cfgparse: direttiva sconosciuta: ");
/* Vulnerabilità intenzionale (CWE-134): formato controllato dall'utente.
 * Il warning è atteso e qui silenziato di proposito. */
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wformat-security"
    fprintf(stderr, line);
#pragma GCC diagnostic pop
    fprintf(stderr, "\n");
}

/* CWE-787: copia senza bound di 'rest' in ctx.name -> sovrascrive ctx.post.
 * Il loop manuale non è coperto da _FORTIFY_SOURCE. post() è invocato prima
 * dell'epilogo (quindi prima del controllo canary). */
static void handle_set(char *rest)
{
    struct set_ctx ctx;
    size_t i = 0;
    ctx.post = default_post;
    while (rest[i] && rest[i] != '\n') {
        ctx.name[i] = rest[i];
        i++;
    }
    ctx.name[i] = '\0';
    ctx.post(ctx.name);
    register_symbol(ctx.name, "1");
}

static void handle_kv(char *line)
{
    char *eq = strchr(line, '=');
    char *key, *value;
    *eq = '\0';
    key = trim(line);
    value = trim(eq + 1);
    register_symbol(key, value);
    printf("[%s] %s = %s\n", g_section, key, value);
}

static void handle_line(char *line, int depth)
{
    char *s = trim(line);
    if (*s == '\0' || *s == '#')
        return;
    if (*s == '[') {
        char *close = strchr(s, ']');
        if (close) {
            *close = '\0';
            snprintf(g_section, sizeof(g_section), "%s", s + 1);
        }
        return;
    }
    if (strncmp(s, "include ", 8) == 0) {
        if (depth < MAX_INCLUDE_DEPTH)
            parse_file(trim(s + 8), depth + 1);
        else
            fprintf(stderr, "cfgparse: include troppo profondo\n");
        return;
    }
    if (strncmp(s, "set ", 4) == 0) {
        handle_set(s + 4);
        return;
    }
    if (strchr(s, '=')) {
        handle_kv(s);
        return;
    }
    log_unknown(s);
}

static void parse_file(const char *path, int depth)
{
    char line[1024];
    FILE *f = fopen(path, "r");
    if (!f) {
        fprintf(stderr, "cfgparse: impossibile aprire %s\n", path);
        return;
    }
    while (fgets(line, sizeof(line), f))
        handle_line(line, depth);
    fclose(f);
}

/* Validatore interattivo: legge direttive da stdin (una per riga). */
static void interactive(void)
{
    char line[1024];
    fputs("cfgparse: validatore interattivo (una direttiva per riga)\n", stdout);
    fflush(stdout);
    while (fgets(line, sizeof(line), stdin))
        handle_line(line, 0);
}

int main(int argc, char **argv)
{
    int i, did_file = 0;
    if (argc < 2) {
        interactive();
        return 0;
    }
    for (i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-") == 0)
            interactive();
        else {
            parse_file(argv[i], 0);
            did_file = 1;
        }
    }
    if (did_file)
        printf("cfgparse: %d simboli caricati.\n", g_symbol_count);
    return 0;
}
