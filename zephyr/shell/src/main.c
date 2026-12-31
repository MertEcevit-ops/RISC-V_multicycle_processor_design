/* A shell on the own processor: "led", "inputs" and "pi" besides the commands of Zephyr. */
#include <stdlib.h>
#include <string.h>
#include <zephyr/drivers/gpio.h>
#include <zephyr/shell/shell.h>

#define LED(i) GPIO_DT_SPEC_GET(DT_NODELABEL(led##i), gpios)

static const struct gpio_dt_spec leds[] = {LED(0), LED(1), LED(2), LED(3)};

static int cmd_led(const struct shell *sh, size_t argc, char **argv)
{
	bool all = strcmp(argv[1], "all") == 0;
	char *end;
	long n = strtol(argv[1], &end, 10);
	int value = strcmp(argv[2], "on") == 0       ? 1
		    : strcmp(argv[2], "off") == 0    ? 0
		    : strcmp(argv[2], "toggle") == 0 ? 2
						     : -1;

	if (value < 0 || (!all && (*end != '\0' || end == argv[1] || n < 0 || n >= ARRAY_SIZE(leds)))) {
		shell_error(sh, "led <0..3|all> <on|off|toggle>");
		return -EINVAL;
	}
	for (int i = 0; i < ARRAY_SIZE(leds); i++) {
		if (all || i == n) {
			if (value == 2) {
				gpio_pin_toggle_dt(&leds[i]);
			} else {
				gpio_pin_set_dt(&leds[i], value);
			}
			shell_print(sh, "LED %d %s", i, gpio_pin_get_dt(&leds[i]) ? "on" : "off");
		}
	}
	return 0;
}

static int cmd_inputs(const struct shell *sh, size_t argc, char **argv)
{
	gpio_port_value_t v;

	ARG_UNUSED(argc);
	ARG_UNUSED(argv);
	gpio_port_get_raw(leds[0].port, &v);
	for (int i = 0; i < 4; i++) {
		shell_print(sh, "SW%d  %s", i, (v & BIT(8 + i)) ? "on" : "off");
	}
	for (int i = 0; i < 3; i++) {
		shell_print(sh, "BTN%d %s", i, (v & BIT(12 + i)) ? "pressed" : "-");
	}
	return 0;
}

/* Gauss-Legendre in double precision: the number of correct digits doubles in every round */
static int cmd_pi(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);
	uint32_t start = k_cycle_get_32();
	double a = 1.0, b, t = 0.25, p = 1.0;

	__asm__("fsqrt.d %0, %1" : "=f"(b) : "f"(0.5));
	for (int i = 0; i < 4; i++) {
		double next = (a + b) / 2, product = a * b;

		__asm__("fsqrt.d %0, %1" : "=f"(b) : "f"(product));
		t -= p * (a - next) * (a - next);
		a = next;
		p *= 2;
	}
	double pi = (a + b) * (a + b) / (4 * t);

	shell_print(sh, "%.15f, %u clocks", pi, k_cycle_get_32() - start);
	return 0;
}

SHELL_CMD_REGISTER(pi, NULL, "calculates pi in double precision", cmd_pi);
SHELL_CMD_ARG_REGISTER(led, NULL, "led <0..3|all> <on|off|toggle>", cmd_led, 3, 0);
SHELL_CMD_REGISTER(inputs, NULL, "state of the switches and buttons", cmd_inputs);

int main(void)
{
	for (int i = 0; i < ARRAY_SIZE(leds); i++) {
		gpio_pin_configure_dt(&leds[i], GPIO_OUTPUT_INACTIVE);
	}
	return 0;
}
