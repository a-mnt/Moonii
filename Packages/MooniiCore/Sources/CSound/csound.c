#include "csound.h"
#include <math.h>
#include <stdlib.h>

// MARK: Volume

typedef struct { double b0, b1, b2, a1, a2, z1, z2; } biquad;

static inline double step(biquad *f, double x) {
    double y = f->b0 * x + f->z1;
    f->z1 = f->b1 * x - f->a1 * y + f->z2;
    f->z2 = f->b2 * x - f->a2 * y;
    return y;
}

struct moonii_meter {
    biquad shelf, high;
    int hop, filled;        // tranches de 100 ms
    double sum;
    double *hops;
    int count, room;
};

moonii_meter *moonii_meter_new(double rate) {
    moonii_meter *m = calloc(1, sizeof *m);
    if (!m) return NULL;
    double k = tan(M_PI * 1681.974450955533 / rate), q = 0.7071752369554196;
    double vh = pow(10, 3.999843853973347 / 20), vb = pow(vh, 0.4996667741545416), a0 = 1 + k / q + k * k;
    m->shelf = (biquad){ (vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0, (vh - vb * k / q + k * k) / a0,
                         2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0, 0, 0 };
    k = tan(M_PI * 38.13547087602444 / rate); q = 0.5003270373238773; a0 = 1 + k / q + k * k;
    m->high = (biquad){ 1, -2, 1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0, 0, 0 };
    m->hop = (int)(rate / 10 + 0.5);
    if (m->hop < 1) m->hop = 1;
    return m;
}

void moonii_meter_add(moonii_meter *m, const float *x, int n) {
    for (int i = 0; i < n; i++) {
        double y = step(&m->high, step(&m->shelf, x[i]));
        m->sum += y * y;
        if (++m->filled < m->hop) continue;
        if (m->count == m->room) {
            int room = m->room ? m->room * 2 : 4096;
            double *more = realloc(m->hops, sizeof(double) * (size_t)room);
            if (!more) return;
            m->hops = more; m->room = room;
        }
        m->hops[m->count++] = m->sum / m->hop;
        m->sum = 0; m->filled = 0;
    }
}

double moonii_meter_loudness(const moonii_meter *m) {
    // Très court : une seule fenêtre avec ce qu'il y a.
    int width = m->count < 4 ? m->count : 4;
    if (width == 0) return -200;
    double gate = pow(10, (-70 + 0.691) / 10), sum = 0;
    for (int pass = 0; pass < 2; pass++) {
        long kept = 0;
        sum = 0;
        for (int i = 0; i + width <= m->count; i++) {
            double e = 0;
            for (int j = 0; j < width; j++) e += m->hops[i + j];
            e /= width;
            if (e > gate) { sum += e; kept++; }
        }
        if (!kept) return -200;
        sum /= kept;
        gate = sum / 10; // seuil relatif : 10 dB sous la moyenne, sans compter les silences
    }
    return -0.691 + 10 * log10(sum);
}

void moonii_meter_free(moonii_meter *m) { if (m) { free(m->hops); free(m); } }

// MARK: Gain et limiteur

struct moonii_gain {
    double gain, ceiling, release, held, total;
    int w;                  // fenêtre d'anticipation
    float *line;            // signal retardé
    double *smooth;         // gains de la moyenne glissante
    double *low; long *at;  // minimum glissant
    int head, size;
    long n;
};

moonii_gain *moonii_gain_new(double rate, double gain, double ceiling) {
    moonii_gain *g = calloc(1, sizeof *g);
    if (!g) return NULL;
    g->gain = gain; g->ceiling = ceiling; g->held = 1;
    g->w = (int)(rate * 0.005);
    if (g->w < 8) g->w = 8;
    g->release = 1 - exp(-1 / (rate * 0.12));
    g->line = calloc((size_t)(2 * g->w), sizeof(float));
    g->smooth = malloc(sizeof(double) * (size_t)g->w);
    g->low = malloc(sizeof(double) * (size_t)(g->w + 1));
    g->at = malloc(sizeof(long) * (size_t)(g->w + 1));
    if (!g->line || !g->smooth || !g->low || !g->at) { moonii_gain_free(g); return NULL; }
    for (int i = 0; i < g->w; i++) g->smooth[i] = 1;
    g->total = g->w;
    return g;
}

int moonii_gain_delay(const moonii_gain *g) { return 2 * g->w - 2; }

int moonii_gain_run(moonii_gain *g, const float *in, int n, float *out) {
    int w = g->w, room = w + 1, made = 0, delay = 2 * w - 2;
    for (int i = 0; i < n; i++, g->n++) {
        double x = in[i] * g->gain, level = fabs(x), need = level > g->ceiling ? g->ceiling / level : 1;
        // Plus petit gain nécessaire sur les w derniers échantillons.
        while (g->size && g->low[(g->head + g->size - 1) % room] >= need) g->size--;
        g->low[(g->head + g->size) % room] = need; g->at[(g->head + g->size) % room] = g->n; g->size++;
        if (g->at[g->head] <= g->n - w) { g->head = (g->head + 1) % room; g->size--; }
        double least = g->low[g->head];
        // Descend tout de suite, remonte en douceur.
        g->held = least < g->held ? least : g->held + (least - g->held) * g->release;
        int slot = (int)(g->n % w);
        g->total += g->held - g->smooth[slot];
        g->smooth[slot] = g->held;
        g->line[g->n % (2 * w)] = (float)x;
        if (g->n < delay) continue;
        double y = g->line[(g->n - delay) % (2 * w)] * (g->total / w);
        out[made++] = (float)(y > g->ceiling ? g->ceiling : y < -g->ceiling ? -g->ceiling : y);
    }
    return made;
}

int moonii_gain_flush(moonii_gain *g, float *out) {
    float zero = 0;
    int made = 0;
    for (int i = 0; i < moonii_gain_delay(g); i++) made += moonii_gain_run(g, &zero, 1, out + made);
    return made;
}

void moonii_gain_free(moonii_gain *g) {
    if (!g) return;
    free(g->line); free(g->smooth); free(g->low); free(g->at); free(g);
}
