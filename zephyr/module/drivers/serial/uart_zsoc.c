/* SPDX-License-Identifier: MIT */
#define DT_DRV_COMPAT zsoc_uart

#include <zephyr/device.h>
#include <zephyr/drivers/uart.h>
#include <zephyr/irq.h>

#define DATA       0x0
#define STATUS     0x4
#define IRQ_ENABLE 0xC

#define RX_READY   BIT(0) /* the same bits in STATUS and IRQ_ENABLE */
#define TX_ROOM    BIT(1)
#define TX_BUSY    BIT(2)
#define RX_LOST    BIT(3)

struct uart_zsoc_config {
	mem_addr_t base;
#ifdef CONFIG_UART_INTERRUPT_DRIVEN
	void (*irq_config)(void);
#endif
};

struct uart_zsoc_data {
#ifdef CONFIG_UART_INTERRUPT_DRIVEN
	uart_irq_callback_user_data_t callback;
	void *user_data;
#endif
};

static uint32_t get(const struct device *dev, uint32_t reg)
{
	return sys_read32(((const struct uart_zsoc_config *)dev->config)->base + reg);
}

static void put(const struct device *dev, uint32_t reg, uint32_t value)
{
	sys_write32(value, ((const struct uart_zsoc_config *)dev->config)->base + reg);
}

static int uart_zsoc_poll_in(const struct device *dev, unsigned char *c)
{
	if ((get(dev, STATUS) & RX_READY) == 0) {
		return -1;
	}
	*c = get(dev, DATA);
	return 0;
}

static void uart_zsoc_poll_out(const struct device *dev, unsigned char c)
{
	/* a thread can be interrupted between the test and the write */
	unsigned int key = irq_lock();

	while ((get(dev, STATUS) & TX_ROOM) == 0) {
		irq_unlock(key);
		key = irq_lock();
	}
	put(dev, DATA, c);
	irq_unlock(key);
}

static int uart_zsoc_err_check(const struct device *dev)
{
	if ((get(dev, STATUS) & RX_LOST) == 0) {
		return 0;
	}
	put(dev, STATUS, RX_LOST);
	return UART_ERROR_OVERRUN;
}

#ifdef CONFIG_UART_INTERRUPT_DRIVEN
static int uart_zsoc_fifo_fill(const struct device *dev, const uint8_t *buf, int len)
{
	int n = 0;

	while (n < len && (get(dev, STATUS) & TX_ROOM) != 0) {
		put(dev, DATA, buf[n++]);
	}
	return n;
}

static int uart_zsoc_fifo_read(const struct device *dev, uint8_t *buf, const int len)
{
	int n = 0;

	while (n < len && uart_zsoc_poll_in(dev, &buf[n]) == 0) {
		n++;
	}
	return n;
}

static void irq_enable_bits(const struct device *dev, uint32_t set, uint32_t clear)
{
	unsigned int key = irq_lock();

	put(dev, IRQ_ENABLE, (get(dev, IRQ_ENABLE) & ~clear) | set);
	irq_unlock(key);
}

static void uart_zsoc_irq_tx_enable(const struct device *dev)  { irq_enable_bits(dev, TX_ROOM, 0); }
static void uart_zsoc_irq_tx_disable(const struct device *dev) { irq_enable_bits(dev, 0, TX_ROOM); }
static void uart_zsoc_irq_rx_enable(const struct device *dev)  { irq_enable_bits(dev, RX_READY, 0); }
static void uart_zsoc_irq_rx_disable(const struct device *dev) { irq_enable_bits(dev, 0, RX_READY); }

static int uart_zsoc_irq_tx_ready(const struct device *dev)
{
	return (get(dev, IRQ_ENABLE) & get(dev, STATUS) & TX_ROOM) != 0;
}

static int uart_zsoc_irq_rx_ready(const struct device *dev)
{
	return (get(dev, IRQ_ENABLE) & get(dev, STATUS) & RX_READY) != 0;
}

static int uart_zsoc_irq_tx_complete(const struct device *dev)
{
	return (get(dev, STATUS) & TX_BUSY) == 0;
}

static int uart_zsoc_irq_is_pending(const struct device *dev)
{
	return (get(dev, IRQ_ENABLE) & get(dev, STATUS) & (TX_ROOM | RX_READY)) != 0;
}

static int uart_zsoc_irq_update(const struct device *dev)
{
	ARG_UNUSED(dev);
	return 1;
}

static void uart_zsoc_irq_callback_set(const struct device *dev, uart_irq_callback_user_data_t cb, void *user_data)
{
	struct uart_zsoc_data *data = dev->data;

	data->callback = cb;
	data->user_data = user_data;
}

static void uart_zsoc_isr(const struct device *dev)
{
	struct uart_zsoc_data *data = dev->data;

	if (data->callback != NULL) {
		data->callback(dev, data->user_data);
	}
}
#endif

static int uart_zsoc_init(const struct device *dev)
{
	put(dev, IRQ_ENABLE, 0);
#ifdef CONFIG_UART_INTERRUPT_DRIVEN
	((const struct uart_zsoc_config *)dev->config)->irq_config();
#endif
	return 0;
}

static DEVICE_API(uart, uart_zsoc_api) = {
	.poll_in = uart_zsoc_poll_in,
	.poll_out = uart_zsoc_poll_out,
	.err_check = uart_zsoc_err_check,
#ifdef CONFIG_UART_INTERRUPT_DRIVEN
	.fifo_fill = uart_zsoc_fifo_fill,
	.fifo_read = uart_zsoc_fifo_read,
	.irq_tx_enable = uart_zsoc_irq_tx_enable,
	.irq_tx_disable = uart_zsoc_irq_tx_disable,
	.irq_tx_ready = uart_zsoc_irq_tx_ready,
	.irq_tx_complete = uart_zsoc_irq_tx_complete,
	.irq_rx_enable = uart_zsoc_irq_rx_enable,
	.irq_rx_disable = uart_zsoc_irq_rx_disable,
	.irq_rx_ready = uart_zsoc_irq_rx_ready,
	.irq_is_pending = uart_zsoc_irq_is_pending,
	.irq_update = uart_zsoc_irq_update,
	.irq_callback_set = uart_zsoc_irq_callback_set,
#endif
};

#define UART_ZSOC(n)                                                                               \
	IF_ENABLED(CONFIG_UART_INTERRUPT_DRIVEN, (                                                 \
		static void irq_config_##n(void)                                                   \
		{                                                                                  \
			IRQ_CONNECT(DT_INST_IRQN(n), 0, uart_zsoc_isr, DEVICE_DT_INST_GET(n), 0);  \
			irq_enable(DT_INST_IRQN(n));                                               \
		}))                                                                                \
	static const struct uart_zsoc_config config_##n = {                                        \
		.base = DT_INST_REG_ADDR(n),                                                       \
		IF_ENABLED(CONFIG_UART_INTERRUPT_DRIVEN, (.irq_config = irq_config_##n,))          \
	};                                                                                         \
	static struct uart_zsoc_data data_##n;                                                     \
	DEVICE_DT_INST_DEFINE(n, uart_zsoc_init, NULL, &data_##n, &config_##n, PRE_KERNEL_1,       \
			      CONFIG_SERIAL_INIT_PRIORITY, &uart_zsoc_api);

DT_INST_FOREACH_STATUS_OKAY(UART_ZSOC)
