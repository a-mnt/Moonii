#ifndef MOONII_CZLIB_H
#define MOONII_CZLIB_H
#include <stddef.h>
#include <stdint.h>
/* Décompresse un bloc deflate brut (entrée de zip). Renvoie la taille écrite, ou -1. */
long moonii_inflate_raw(const uint8_t *input, size_t input_length, uint8_t *output, size_t output_length);
#endif
