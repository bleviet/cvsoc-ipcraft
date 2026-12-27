/*
 * white.h — auto white balance from zones of the image, and the color temperature.
 *
 * ip/sensor_correction measures the colors of 8 x 6 zones before the white balance. Each
 * zone gets one vote, however many of its pixels count: a large colored area then weighs no
 * more than it covers. Only zones whose color a lamp or daylight can have
 * take part. The result is the median of their votes.
 *
 * To know those colors, the response of the sensor's color filters is approximated by
 * three bell curves, and the light by that of a hot black body (Planck). The color
 * temperature is an estimate for that reason: expect errors of some hundred kelvin.
 *
 * Pure functions, unit-tested on the host (test_look.c).
 */
#ifndef WHITE_H
#define WHITE_H

#include "vignetting.h"                 /* struct zone */

#define WHITE_KELVIN_MIN    2000.0
#define WHITE_KELVIN_MAX    12000.0

/* Red and blue of a white surface relative to green, as the sensor sees them with equal
 * gains, in the light of this color temperature. */
void white_of(double kelvin, double *red, double *blue);
/* The color temperature that fits best. *distance: how far the color is from it, as the
 * logarithm (base 2) of the ratio. */
double white_kelvin(double red, double blue, double *distance);

/* The vote of the zones. gain_red and gain_blue: the sensor's gains relative to green, which
 * are in the sums. Sets the balance that makes white white, and returns the number
 * of zones that took part, 0: too few, nothing set. */
int white_zones(const struct zone zones[ZONES_Y][ZONES_X], double gain_red, double gain_blue,
                double *wb_red, double *wb_blue);

#endif /* WHITE_H */
