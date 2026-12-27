#ifndef KESTREL_CLIENTS_H
#define KESTREL_CLIENTS_H

/* One server per process. Leases live on worker stacks independently of the
 * current file snapshot, including across key rotation and removal. */
typedef struct {
    char id[65];
    uint8_t pub[32];
    unsigned long long expires;
    unsigned limit;
} client_rule_t;

typedef struct lease {
    char id[65];
    sable_session_t *session;
    struct lease *next;
} lease_t;

static pthread_mutex_t clients_mu = PTHREAD_MUTEX_INITIALIZER;
static client_rule_t *rules;
static size_t rule_count;
static lease_t *leases;
static const char *clients_file;
static volatile sig_atomic_t reload_requested;

static void request_reload(int sig) {
    (void)sig;
    reload_requested = 1;
}

static int load_clients(void) {
    FILE *fp = fopen(clients_file, "r");
    if (!fp) return -1;
    client_rule_t *next = NULL;
    size_t count = 0;
    char line[512];
    while (fgets(line, sizeof line, fp)) {
        if (!strchr(line, '\n') && !feof(fp)) goto invalid;
        line[strcspn(line, "#")] = 0;
        char *save = NULL, *id = strtok_r(line, " \t\r\n", &save);
        if (!id) continue;
        char *key = strtok_r(NULL, " \t\r\n", &save);
        char *exp = strtok_r(NULL, " \t\r\n", &save);
        char *max = strtok_r(NULL, " \t\r\n", &save);
        client_rule_t r = {0};
        if (strlen(id) > 64 || !key || !exp || !max || strtok_r(NULL, " \t\r\n", &save) ||
            strlen(key) != 64 || sable_hex_decode(r.pub, 32, key) ||
            strspn(exp,"0123456789") != strlen(exp) ||
            strspn(max,"0123456789") != strlen(max)) goto invalid;
        errno = 0;
        r.expires = strtoull(exp, NULL, 10);
        unsigned long limit = strtoul(max, NULL, 10);
        if (errno || !limit || limit > KESTREL_MAX_CONNS) goto invalid;
        r.limit = (unsigned)limit;
        strcpy(r.id, id);
        for (size_t i = 0; i < count; i++)
            if (!strcmp(id, next[i].id) || !memcmp(next[i].pub, r.pub, 32)) goto invalid;
        client_rule_t *tmp = realloc(next, (count + 1) * sizeof *next);
        if (!tmp) goto invalid;
        next = tmp;
        next[count++] = r;
    }
    if (ferror(fp)) goto invalid;
    fclose(fp);
    pthread_mutex_lock(&clients_mu);
    free(rules);
    rules = next;
    rule_count = count;
    pthread_mutex_unlock(&clients_mu);
    return 0;
invalid:
    free(next);
    fclose(fp);
    return -1;
}

static sable_session_t *client_lookup(const uint8_t pub[32], void *ctx) {
    lease_t *slot = ctx;
    if (!clients_file)
        return sable_ct_memcmp(slot->session->peer_static_pub, pub, 32) ? NULL : slot->session;
    pthread_mutex_lock(&clients_mu);
    for (size_t i = 0; i < rule_count; i++) {
        client_rule_t *r = &rules[i];
        if (sable_ct_memcmp(pub, r->pub, 32)) continue;
        if (r->expires && (unsigned long long)time(NULL) >= r->expires) break;
        unsigned used = 0;
        for (lease_t *l = leases; l; l = l->next)
            if (!strcmp(l->id, r->id)) used++;
        if (used >= r->limit) break;
        strcpy(slot->id, r->id);
        memcpy(slot->session->peer_static_pub, pub, 32);
        slot->next = leases;
        leases = slot;
        break;
    }
    pthread_mutex_unlock(&clients_mu);
    return slot->id[0] ? slot->session : NULL;
}

static void release_client(lease_t *slot) {
    if (!slot->id[0]) return;
    pthread_mutex_lock(&clients_mu);
    lease_t **it = &leases;
    while (*it && *it != slot) it = &(*it)->next;
    if (*it) *it = slot->next;
    slot->id[0] = 0;
    pthread_mutex_unlock(&clients_mu);
}
#endif
