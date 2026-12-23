/*
 * Zephyr on one of the ARM cores of the HPS: light patterns on the LEDs of the
 * FPGA, and the button HPS_KEY selects the next one.
 *
 *   button interrupt --semaphore--> button thread --message--> LED thread
 *
 * The interrupt only reports that something happened. The button thread waits
 * until the contacts are quiet, and the LED thread owns the LEDs.
 */
#include <zephyr/kernel.h>
#include <zephyr/device.h>
#include <zephyr/drivers/gpio.h>
#include <zephyr/logging/log.h>

#include "led_controller.h"

LOG_MODULE_REGISTER(zephyr_led, LOG_LEVEL_INF);

#define LEDS         DT_REG_ADDR(DT_NODELABEL(leds))
#define STEP_TIME    K_MSEC(120)
#define DEBOUNCE     K_MSEC(30)

/* ── Patterns: what the LEDs show at step N ─────────────────────────────── */
static uint8_t chase(uint32_t step)
{
	return 1u << (step % 8);
}

static uint8_t breathe(uint32_t step)
{
	step %= 16;
	return step < 8 ? (2u << step) - 1 : (1u << (15 - step)) - 1;
}

static uint8_t blink(uint32_t step)
{
	return step % 2 ? 0x00 : 0xFF;
}

static uint8_t stripes(uint32_t step)
{
	return step % 2 ? 0x55 : 0xAA;
}

static const struct {
	const char *name;
	uint8_t (*leds)(uint32_t step);
} patterns[] = {
	{"chase", chase}, {"breathe", breathe}, {"blink", blink}, {"stripes", stripes},
};

/* ── Button: interrupt and thread ───────────────────────────────────────── */
static const struct gpio_dt_spec button = GPIO_DT_SPEC_GET(DT_ALIAS(sw0), gpios);
static struct gpio_callback button_callback;

K_SEM_DEFINE(button_pressed, 0, 1);
K_MSGQ_DEFINE(next_pattern, sizeof(uint32_t), 4, 4);

static void button_isr(const struct device *port, struct gpio_callback *cb, gpio_port_pins_t pins)
{
	k_sem_give(&button_pressed);
}

static void button_thread(void *p1, void *p2, void *p3)
{
	uint32_t pattern = 0;

	while (true) {
		k_sem_take(&button_pressed, K_FOREVER);
		k_sleep(DEBOUNCE);
		k_sem_reset(&button_pressed);
		if (gpio_pin_get_dt(&button) != 1) {
			continue; /* bounced, or let go already */
		}
		pattern = (pattern + 1) % ARRAY_SIZE(patterns);
		k_msgq_put(&next_pattern, &pattern, K_NO_WAIT);
	}
}

/* ── LEDs ───────────────────────────────────────────────────────────────── */
static void led_thread(void *p1, void *p2, void *p3)
{
	uint32_t pattern = 0;

	for (uint32_t step = 0;; step++) {
		led_write(LEDS, patterns[pattern].leds(step));
		/* A message ends the wait, so the new pattern starts at once. */
		if (k_msgq_get(&next_pattern, &pattern, STEP_TIME) == 0) {
			LOG_INF("pattern: %s", patterns[pattern].name);
			step = UINT32_MAX; /* the loop makes it 0 */
		}
	}
}

/* Stack in bytes, priority: the lower number runs first. Both wait for main(). */
K_THREAD_DEFINE(button_tid, 1024, button_thread, NULL, NULL, NULL, 4, 0, K_TICKS_FOREVER);
K_THREAD_DEFINE(led_tid, 2048, led_thread, NULL, NULL, NULL, 5, 0, K_TICKS_FOREVER);

int main(void)
{
	uint32_t version = led_version(LEDS);
	int error;

	LOG_INF("led_controller %u.%u.%u at 0x%08x", (version >> 16) & 0xFF, (version >> 8) & 0xFF,
		version & 0xFF, (uint32_t)LEDS);

	if (!gpio_is_ready_dt(&button)) {
		LOG_ERR("the GPIO of the button is not ready");
		return -ENODEV;
	}
	error = gpio_pin_configure_dt(&button, GPIO_INPUT);
	if (error == 0) {
		gpio_init_callback(&button_callback, button_isr, BIT(button.pin));
		error = gpio_add_callback(button.port, &button_callback);
	}
	if (error == 0) {
		error = gpio_pin_interrupt_configure_dt(&button, GPIO_INT_EDGE_TO_ACTIVE);
	}
	if (error != 0) {
		LOG_ERR("cannot use the button: %d", error);
		return error;
	}

	k_thread_start(button_tid);
	k_thread_start(led_tid);
	LOG_INF("press HPS_KEY for the next pattern");
	return 0;
}
