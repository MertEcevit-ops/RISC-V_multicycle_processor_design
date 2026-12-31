#include <zephyr/kernel.h>

int main(void)
{
	printk("Hello World from Zephyr! (%s, own RV32IMAFDCB core)\n", CONFIG_BOARD);

	/* one line per second: the kernel, the timer interrupt and thread switching work */
	for (int s = 1;; s++) {
		k_sleep(K_SECONDS(1));
		printk("running for %d s, uptime %u ms\n", s, k_uptime_get_32());
	}
}
