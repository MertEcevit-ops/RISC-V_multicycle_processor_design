if(CONFIG_UART_ZSOC)
  zephyr_library()
  zephyr_library_sources(drivers/serial/uart_zsoc.c)
endif()
