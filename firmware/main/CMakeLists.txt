idf_component_register(SRCS "app_main.c" "uart_rx.c" "kernel.S"
                       INCLUDE_DIRS ""
                       EMBED_TXTFILES "../forth/bootstrap.fs"
                       PRIV_REQUIRES driver esp_driver_uart)
