#ifndef CVSOC_NIOSV_LED_HPP
#define CVSOC_NIOSV_LED_HPP

#include <cstdint>

#include "led_controller.h"

// C++ view of one led_controller at address Base, on top of its C driver.
template <std::uintptr_t Base, unsigned Width = LED_CONTROLLER_DATA_LED_WIDTH>
class Led {
public:
    static_assert(Width > 0u && Width <= 32u, "LED width must be 1 to 32 bits");

    std::uint32_t status() const
    {
        return led_read(Base);
    }

    void control(std::uint32_t value)
    {
        led_write(Base, value);
    }

    bool on(unsigned index)
    {
        return update_bit(index, true);
    }

    bool off(unsigned index)
    {
        return update_bit(index, false);
    }

    bool toggle(unsigned index)
    {
        if (index >= Width)
            return false;

        control(status() ^ (1u << index));
        return true;
    }

private:
    bool update_bit(unsigned index, bool set)
    {
        if (index >= Width)
            return false;

        const std::uint32_t bit = 1u << index;
        control(set ? status() | bit : status() & ~bit);
        return true;
    }
};

#endif
