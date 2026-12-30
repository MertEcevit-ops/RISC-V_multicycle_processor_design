/* SPDX-License-Identifier: MIT */
/* Fixed directions: pins 0..3 are outputs, 8..15 inputs. No interrupts yet. */
#define DT_DRV_COMPAT zsoc_gpio

#include <zephyr/device.h>
#include <zephyr/drivers/gpio.h>
#include <zephyr/drivers/gpio/gpio_utils.h>
#include <zephyr/irq.h>

#define OUT        0x0
#define IN         0x4
#define OUTPUTS    0x000Fu
#define INPUT_BASE 8
#define INPUTS     0x7F00u

struct gpio_zsoc_config {
	struct gpio_driver_config common; /* must be first */
	mem_addr_t base;
};

struct gpio_zsoc_data {
	struct gpio_driver_data common; /* must be first */
};

static mem_addr_t base(const struct device *dev)
{
	return ((const struct gpio_zsoc_config *)dev->config)->base;
}

static void change(const struct device *dev, uint32_t clear, uint32_t set, uint32_t toggle)
{
	unsigned int key = irq_lock();

	sys_write32((((sys_read32(base(dev) + OUT) & ~clear) | set) ^ toggle) & OUTPUTS, base(dev) + OUT);
	irq_unlock(key);
}

static int gpio_zsoc_configure(const struct device *dev, gpio_pin_t pin, gpio_flags_t flags)
{
	if ((flags & (GPIO_SINGLE_ENDED | GPIO_PULL_UP | GPIO_PULL_DOWN)) != 0) {
		return -ENOTSUP;
	}
	if ((flags & GPIO_OUTPUT) != 0) {
		if ((BIT(pin) & OUTPUTS) == 0) {
			return -ENOTSUP;
		}
		if ((flags & GPIO_OUTPUT_INIT_HIGH) != 0) {
			change(dev, 0, BIT(pin), 0);
		} else if ((flags & GPIO_OUTPUT_INIT_LOW) != 0) {
			change(dev, BIT(pin), 0, 0);
		}
		return 0;
	}
	return (flags & GPIO_INPUT) != 0 && (BIT(pin) & INPUTS) == 0 ? -ENOTSUP : 0;
}

static int gpio_zsoc_get(const struct device *dev, gpio_port_value_t *value)
{
	*value = (sys_read32(base(dev) + OUT) & OUTPUTS) | ((sys_read32(base(dev) + IN) << INPUT_BASE) & INPUTS);
	return 0;
}

static int gpio_zsoc_set_masked(const struct device *dev, gpio_port_pins_t mask, gpio_port_value_t value)
{
	change(dev, mask, mask & value, 0);
	return 0;
}

static int gpio_zsoc_set(const struct device *dev, gpio_port_pins_t pins)
{
	change(dev, 0, pins, 0);
	return 0;
}

static int gpio_zsoc_clear(const struct device *dev, gpio_port_pins_t pins)
{
	change(dev, pins, 0, 0);
	return 0;
}

static int gpio_zsoc_toggle(const struct device *dev, gpio_port_pins_t pins)
{
	change(dev, 0, 0, pins);
	return 0;
}

static DEVICE_API(gpio, gpio_zsoc_api) = {
	.pin_configure = gpio_zsoc_configure,
	.port_get_raw = gpio_zsoc_get,
	.port_set_masked_raw = gpio_zsoc_set_masked,
	.port_set_bits_raw = gpio_zsoc_set,
	.port_clear_bits_raw = gpio_zsoc_clear,
	.port_toggle_bits = gpio_zsoc_toggle,
};

#define GPIO_ZSOC(n)                                                                               \
	static const struct gpio_zsoc_config config_##n = {                                        \
		.common = {.port_pin_mask = OUTPUTS | INPUTS},                                     \
		.base = DT_INST_REG_ADDR(n),                                                       \
	};                                                                                         \
	static struct gpio_zsoc_data data_##n;                                                     \
	DEVICE_DT_INST_DEFINE(n, NULL, NULL, &data_##n, &config_##n, PRE_KERNEL_1,                 \
			      CONFIG_GPIO_INIT_PRIORITY, &gpio_zsoc_api);

DT_INST_FOREACH_STATUS_OKAY(GPIO_ZSOC)
