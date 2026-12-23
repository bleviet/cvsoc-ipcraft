/* hps.c - see hps.h */

#include "hps.h"

#define REG32(address) (*(volatile uint32_t *)(address))

/* System watchdogs (Synopsys DW_apb_wdt). */
#define WDT0_BASE           0xFFD02000u
#define WDT1_BASE           0xFFD03000u
#define WDT_TORR            0x04u         /* timeout range */
#define WDT_CRR             0x0Cu         /* counter restart */
#define WDT_KICK            0x76u

/* Private watchdog of the Cortex-A9. */
#define MPCORE_WDT_CONTROL  0xFFFEC628u
#define MPCORE_WDT_DISABLE  0xFFFEC634u

/* Reset manager: resets of the bridges between HPS and FPGA. */
#define RSTMGR_BRGMODRST    0xFFD0501Cu
#define BRGMODRST_ALL       0x7u          /* HPS2FPGA, LWHPS2FPGA, FPGA2HPS */

/* L3 interconnect: what is visible in the address map (write only). */
#define L3_REMAP            0xFF800000u
#define L3_REMAP_OCRAM      (1u << 0)     /* on-chip RAM also at address 0 */
#define L3_REMAP_LWHPS2FPGA (1u << 4)     /* lightweight bridge at 0xFF200000 */

void hps_watchdog_kick(void)
{
  REG32(WDT0_BASE + WDT_CRR) = WDT_KICK;
  REG32(WDT1_BASE + WDT_CRR) = WDT_KICK;
}

void hps_delay(uint32_t count)
{
  hps_watchdog_kick();
  for (volatile uint32_t i = count; i > 0; i--)
    ;
}

static void watchdog_init(void)
{
  /* Once enabled, the system watchdogs cannot be stopped: use the longest
   * timeout and kick them. */
  REG32(WDT0_BASE + WDT_TORR) = 0xFF;
  REG32(WDT1_BASE + WDT_TORR) = 0xFF;
  hps_watchdog_kick();

  /* This sequence turns the private watchdog into a timer, which can stop. */
  REG32(MPCORE_WDT_DISABLE) = 0x12345678;
  REG32(MPCORE_WDT_DISABLE) = 0x87654321;
  REG32(MPCORE_WDT_CONTROL) = 0;
}

static void bridge_init(void)
{
  /* Without this, an access to the bridge ends in a data abort. */
  REG32(L3_REMAP) = L3_REMAP_LWHPS2FPGA | L3_REMAP_OCRAM;

  /* Pulse the reset of the bridges, and with it the reset of the FPGA cores. */
  REG32(RSTMGR_BRGMODRST) |= BRGMODRST_ALL;
  hps_delay(200000);
  REG32(RSTMGR_BRGMODRST) &= ~BRGMODRST_ALL;
  hps_delay(200000);
}

void hps_init(void)
{
  watchdog_init();
  bridge_init();
}

/* libgcc calls this after a division by zero. Stop here, so that a debugger
 * shows where it was; without one the watchdog restarts the HPS. */
int raise(int signal)
{
  (void)signal;
  while (1)
    ;
}
