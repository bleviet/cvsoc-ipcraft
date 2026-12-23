# The board

The Terasic DE10-Nano, and what the tutorials use of it. On the website this page has a 3D model
that you can turn and operate, and beside each tutorial it shows
[what the board does at the step](explanation_live_view.md).

<!-- board -->

## Upper side

![The board from above, with the names of its parts](images/the_board_top.png)

| Part | Name on the board | Used in |
|---|---|---|
| Cyclone V SoC: FPGA and two ARM cores (HPS) | U1 | all phases |
| Eight LEDs of the FPGA | LED0 … LED7 | all phases |
| Two buttons of the FPGA | KEY0, KEY1 | 06, 06b, 07, 08, 08b, 09 |
| Four slide switches of the FPGA | SW0 … SW3 | none |
| Button of the ARM cores, called HPS_KEY | KEY2 | 12 |
| Warm and cold reset of the ARM cores | KEY3, KEY4 | |
| How the FPGA gets its design (MSEL) | SW10 | 10 and all later phases with Linux |
| Power, 5 V | J14 | all phases |
| USB Blaster II: programs the FPGA | J13 | all phases without Linux |
| Serial console, called UART | J4 | 10 and all later phases with Linux |
| Network | J10 | 11, 16, 17, 18 |
| Picture output | J18 | 18 |
| GPIO 0, for the camera | JP1 | 18 |
| DDR3 memory, 1 GB | U6, U11 | 14, 15, all phases with Linux |

## Small LEDs

| LED | On when |
|---|---|
| 3.3 V (LED9) | the board has power |
| CONF_DONE (LED10) | the FPGA has a design |
| JTAG_TX, JTAG_RX (LED11, LED12) | data moves over the USB Blaster |
| TXD, RXD | data moves over the serial console |

## Lower side

![The board from below, with the microSD card](images/the_board_bottom.png)

The slot for the microSD card (J11) and the flash memory that can keep a design for the FPGA (U28).

## The camera

![The camera board on the connector JP1](images/the_camera.png)

The camera board Terasic TRDB-D5M of [phase 18](../18_gige_camera/README.md) sits upright on GPIO 0 (JP1).
Pin 1 goes to pin 1, so the lens looks away from the board. The image sensor has 2592 × 1944 pixels.

## SW10: how the FPGA gets its design

ON means 0. Programming over USB works with every setting.

![SW10 with the levers 1, 3 and 5 on ON](images/the_board_msel.png)

| Lever | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|
| Signal | MSEL0 | MSEL1 | MSEL2 | MSEL3 | MSEL4 | not used |
| For Linux, MSEL[4:0] = `01010` | ON | OFF | ON | OFF | ON | |
