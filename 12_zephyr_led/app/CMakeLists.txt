cmake_minimum_required(VERSION 3.20.0)
find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(zephyr_led)

target_sources(app PRIVATE src/main.c)

# The driver of the LED core and the register map that IPCraft generates for it
target_include_directories(app PRIVATE ../../ip/led_controller/sw)
