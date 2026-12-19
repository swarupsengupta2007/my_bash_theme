// bt hist: turns "fc -lr" output into numbered, deduplicated, NUL-separated
// entries for fzf.
#define _GNU_SOURCE
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "bt.h"

struct entry {
    const char *num;
    size_t num_len;
    const char *text;
    size_t text_len;
};

struct slot {
    uint64_t hash;
    const char *text;
    size_t len;
};

static char *read_all(int fd, size_t *out_len)
{
    size_t cap = 1 << 20;
    size_t len = 0;
    char *buf = malloc(cap);
    if (!buf)
        return NULL;
    for (;;) {
        if (len == cap) {
            if (cap > SIZE_MAX / 2) {
                free(buf);
                return NULL;
            }
            cap *= 2;
            char *grown = realloc(buf, cap);
            if (!grown) {
                free(buf);
                return NULL;
            }
            buf = grown;
        }
        ssize_t n = read(fd, buf + len, cap - len);
        if (n == 0)
            break;
        if (n < 0) {
            free(buf);
            return NULL;
        }
        len += (size_t)n;
    }
    *out_len = len;
    return buf;
}

static size_t header_len(const char *p, const char *end)
{
    const char *q = p;
    while (q < end && *q >= '0' && *q <= '9')
        q++;
    if (q == p || q + 2 > end || q[0] != '\t' || (q[1] != ' ' && q[1] != '*'))
        return 0;
    return (size_t)(q - p);
}

static uint64_t fnv1a(const char *s, size_t n)
{
    uint64_t h = 1469598103934665603ULL;
    for (size_t i = 0; i < n; i++) {
        h ^= (unsigned char)s[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static int seen_before(struct slot *table, size_t mask, const char *text, size_t len)
{
    uint64_t h = fnv1a(text, len);
    for (size_t i = (size_t)h & mask;; i = (i + 1) & mask) {
        struct slot *s = &table[i];
        if (!s->text) {
            s->hash = h;
            s->text = text;
            s->len = len;
            return 0;
        }
        if (s->hash == h && s->len == len && memcmp(s->text, text, len) == 0)
            return 1;
    }
}

int hist_main(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    size_t len = 0;
    char *buf = read_all(STDIN_FILENO, &len);
    if (!buf)
        return 1;
    const char *end = buf + len;

    size_t cap = 1024;
    size_t count = 0;
    struct entry *entries = malloc(cap * sizeof *entries);
    if (!entries)
        return 1;

    const char *p = buf;
    while (p < end) {
        size_t hl = header_len(p, end);
        const char *eol = memchr(p, '\n', (size_t)(end - p));
        const char *next = eol ? eol + 1 : end;
        if (hl > 0) {
            if (count == cap) {
                cap *= 2;
                struct entry *grown = realloc(entries, cap * sizeof *entries);
                if (!grown)
                    return 1;
                entries = grown;
            }
            entries[count].num = p;
            entries[count].num_len = hl;
            entries[count].text = p + hl + 2;
            entries[count].text_len = (size_t)((eol ? eol : end) - entries[count].text);
            count++;
        } else if (count > 0) {
            struct entry *last = &entries[count - 1];
            last->text_len = (size_t)((eol ? eol : end) - last->text);
        }
        p = next;
    }

    size_t slots = 16;
    while (slots < count * 2)
        slots *= 2;
    struct slot *table = calloc(slots, sizeof *table);
    if (!table)
        return 1;

    static char out[1 << 16];
    setvbuf(stdout, out, _IOFBF, sizeof out);
    for (size_t i = 0; i < count; i++) {
        const struct entry *e = &entries[i];
        if (seen_before(table, slots - 1, e->text, e->text_len))
            continue;
        fwrite(e->num, 1, e->num_len, stdout);
        fputc('\t', stdout);
        const char *s = e->text;
        const char *stop = e->text + e->text_len;
        while (s < stop) {
            const char *nl = memchr(s, '\n', (size_t)(stop - s));
            if (!nl) {
                fwrite(s, 1, (size_t)(stop - s), stdout);
                break;
            }
            fwrite(s, 1, (size_t)(nl + 1 - s), stdout);
            fputc('\t', stdout);
            s = nl + 1;
        }
        fputc('\0', stdout);
    }
    if (fflush(stdout) != 0)
        return 1;
    free(table);
    free(entries);
    free(buf);
    return 0;
}
