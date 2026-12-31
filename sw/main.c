/* Demo: heartbeat on LED 0, switches 1..3 on LEDs 1..3, both RGB LEDs fade, buttons and received
 * characters are reported on the UART. The self test at the start needs no wiring, except that the
 * SPI answer depends on what is connected to Pmod JC. */
#include "soc.h"

#define TICK_CLOCKS (CLOCK_HZ / 1000)

static volatile uint32_t ticks;
static volatile uint32_t pressed;
static volatile char     received;

static void put(char c)
{
	while (!(UART_STATUS & 2)) { }
	UART_DATA = (uint8_t)c;
}

static void print(const char *s)
{
	while (*s) { put(*s++); }
}

static void print_hex(uint32_t v, int digits)
{
	while (digits--) { put("0123456789abcdef"[(v >> (4 * digits)) & 15]); }
}

static void next_tick(void)
{
	uint64_t t = (((uint64_t)MTIMECMP_HI << 32) | MTIMECMP_LO) + TICK_CLOCKS;

	MTIMECMP_HI = 0xFFFFFFFF; /* no interrupt between the two halves */
	MTIMECMP_LO = (uint32_t)t;
	MTIMECMP_HI = (uint32_t)(t >> 32);
}

__attribute__((interrupt("machine"), aligned(4))) void trap(void)
{
	uint32_t cause = csr_read(mcause);

	if (cause == 0x80000007) {
		next_tick();
		ticks++;
		/* triangle, 2 s up and 2 s down; the two LEDs run against each other */
		uint32_t t = ticks % 4096, level = t < 2048 ? t : 4095 - t;
		for (int i = 0; i < 3; i++) {
			PWM_DUTY(i)     = level / 4;
			PWM_DUTY(i + 3) = (2047 - level) / 4;
		}
	} else if (cause == 0x8000000B) {
		if (UART_STATUS & 1) { received = (char)UART_DATA; }
		uint32_t edge = GPIO_EDGE;
		GPIO_EDGE = edge;
		pressed |= edge >> 4;
	} else { /* an exception: say where and stop */
		print("\r\ntrap "); print_hex(cause, 8);
		print(" at "); print_hex(csr_read(mepc), 8);
		for (;;) { }
	}
}

static uint32_t crc32(uint32_t rounds)
{
	uint32_t crc = 0xFFFFFFFF;

	for (uint32_t i = 0; i < rounds; i++) {
		crc ^= i & 0xFF;
		for (int k = 0; k < 8; k++) { crc = (crc >> 1) ^ (0xEDB88320 & -(crc & 1)); }
	}
	return ~crc;
}

/* multiply, divide, atomic and double precision instructions, with results known beforehand */
static int calculations(void)
{
	static volatile uint32_t cell = 5;
	volatile uint32_t a = 1000003, b = 997;
	volatile double two = 2.0;
	volatile float third = 1.0f / 3.0f;
	double root;
	union { double d; uint64_t u; } r;
	union { float f; uint32_t u; } s;
	int ok = a * b == 997002991 && a / b == 1003 && a % b == 12;

	ok &= __atomic_fetch_add(&cell, 7, __ATOMIC_SEQ_CST) == 5 && cell == 12;
	__asm__("fsqrt.d %0, %1" : "=f"(root) : "f"(two));
	r.d = root;
	s.f = third * 3.0f - 1.0f / 1024;
	return ok && r.u == 0x3FF6A09E667F3BCD && s.u == 0x3F7FC000;
}

int main(void)
{
	PWM_PERIOD = 2048;
	SPI_CONFIG = 50; /* 1 MHz, mode 0 */

	print("\r\nRISC-V SoC, RV32IMAFDCB\r\n");

	MTIMECMP_HI = 0;
	MTIMECMP_LO = MTIME_LO + TICK_CLOCKS;
	GPIO_IRQ = 0x70;
	UART_IRQ = 1;
	csr_write(mie, (1 << 7) | (1 << 11));
	csr_set(mstatus, 1 << 3);

	/* the CRC of 00..ff is known; the timer interrupts it several times */
	uint32_t before = ticks, crc = crc32(256);
	while (ticks < before + 3) { if (crc32(256) != crc) { crc = 0; } }
	print(crc == 0x29058C73 ? "crc ok\r\n" : "crc WRONG\r\n");

	print(calculations() ? "math ok\r\n" : "math WRONG\r\n");

	SPI_SELECT = 1;
	SPI_DATA = 0xA5;
	while (SPI_STATUS & 1) { }
	SPI_SELECT = 0;
	print("spi "); print_hex(SPI_DATA, 2); print("\r\n");

	for (;;) {
		GPIO_OUT = ((ticks >> 9) & 1) | (GPIO_IN & 0xE);
		if (received) {
			put('<'); put(received); put('>');
			received = 0;
		}
		for (int i = 0; i < 3; i++) {
			if (pressed & (1u << i)) {
				__asm__ volatile("csrci mstatus, 8");
				pressed &= ~(1u << i);
				csr_set(mstatus, 1 << 3);
				print("button "); put((char)('0' + i)); print("\r\n");
			}
		}
	}
}
