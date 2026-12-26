/*
 * gvsp.h — GVSP stream channel 0: leader / payload / trailer packets.
 */
#ifndef GVSP_H
#define GVSP_H

#include <pthread.h>
#include <stdint.h>

#include "camera.h"
#include "source.h"

struct payload;                     /* the frame being sent, see gvsp.c */

struct streamer {
    struct camera       *cam;
    struct frame_source *src;
    pthread_t            thread;
    pthread_t            helper;    /* sends half of the payload packets */
    int                  has_helper;
    pthread_mutex_t      job_lock;
    pthread_cond_t       job_changed;
    struct payload      *job;       /* for the helper, NULL: none (job_lock) */
    int                  helper_stop;                            /* (job_lock) */
    int                  fd;
    int                  stop;      /* protected by cam->lock */
    uint16_t             block_id;
    int                  verbose;
};

int  streamer_start(struct streamer *s, struct camera *cam, struct frame_source *src,
                    int verbose);
void streamer_stop(struct streamer *s);

#endif /* GVSP_H */
