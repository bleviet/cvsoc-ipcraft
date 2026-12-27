/*
 * look.h — how a client wants the corrected image to look. Shared by the device model
 * (camera.h) and the code that sets the FPGA (pipeline.h).
 */
#ifndef LOOK_H
#define LOOK_H

struct pipeline_look {
    int      defect_correction;
    int      vignetting_correction;     /* only with a calibration */
    unsigned sharpness;                 /* 0..100, 0: off */
    unsigned tone_mapping;              /* 0..100, 0: off */
    int      color_table;               /* only with a table */
};

enum calibration_state { CALIBRATION_NONE, CALIBRATION_RUNNING, CALIBRATION_DONE, CALIBRATION_FAILED };

#endif /* LOOK_H */
