#ifndef MOONII_CSOUND_H
#define MOONII_CSOUND_H

/// Mesure du volume ressenti (UIT-R BS.1770-4) sur un signal mono.
typedef struct moonii_meter moonii_meter;
moonii_meter *moonii_meter_new(double rate);
void moonii_meter_add(moonii_meter *m, const float *x, int n);
/// Volume en LUFS, ou -200 si tout est silencieux.
double moonii_meter_loudness(const moonii_meter *m);
void moonii_meter_free(moonii_meter *m);

/// Gain fixe, suivi d'un limiteur qui empêche tout dépassement de `ceiling`. La sortie a quelques millisecondes de retard.
typedef struct moonii_gain moonii_gain;
moonii_gain *moonii_gain_new(double rate, double gain, double ceiling);
/// `out` doit avoir la place pour `n` échantillons. Renvoie le nombre d'échantillons produits.
int moonii_gain_run(moonii_gain *g, const float *in, int n, float *out);
/// Rend la fin retardée. `out` doit avoir la place pour `moonii_gain_delay` échantillons.
int moonii_gain_flush(moonii_gain *g, float *out);
int moonii_gain_delay(const moonii_gain *g);
void moonii_gain_free(moonii_gain *g);

#endif
