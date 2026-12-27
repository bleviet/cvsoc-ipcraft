# 17: OPC UA

Machines from different manufacturers talk to each other with OPC UA. Unlike the protocols of
[phase 11](../11_ethernet_hps_led/README.md), the server describes itself: a client that knows
nothing about the board can ask what it offers.

## Without the board

<!-- run: setup -->

```bash
cd 17_opcua_hps_led
make test            # the server with simulated LEDs, and a client
make compare         # what a command costs in bytes, compared with phase 11
```

<!-- run: test -->

<!-- run: compare -->

Or run the server yourself, and use it from a second terminal:

```bash
make sim
```

<!-- run: sim -->

```bash
make browse BOARD=localhost
make write  BOARD=localhost VAL=0xA5
make read   BOARD=localhost
make call   BOARD=localhost             # a method that inverts the LEDs
make subscribe BOARD=localhost          # shows every change; write again to see one
```

<!-- run: browse -->

<!-- run: write -->

<!-- run: read -->

<!-- run: call -->

<!-- run: subscribe -->

## With the board

```bash
make                                    # SD card image; see phase 10 for `make flash`
make browse BOARD=192.168.1.100
```

<!-- run: rbf -->

<!-- run: linux -->

<!-- run: card -->

<!-- run: boot -->

<!-- run: browse-board -->

<!-- run: write-board -->

The other commands are the same. A general client such as UaExpert may expect more than this
small server offers: `software/led_opcua_server/ua_micro.c` has only the part of OPC UA that this
phase needs, and no encryption: that comes in phase 19.

## Three ways to get data

| | | Good for |
|---|---|---|
| Read | the client asks | a value now and then |
| Subscribe | the server reports changes | user interfaces, alarms |
| PubSub, UDP port 4841 | the server sends at regular intervals to everyone | many receivers |

`make pubsub-listen` shows the PubSub messages.

`make compare` shows the price: setting the LEDs takes 2 bytes with the protocol of phase 11 and
53 bytes with OPC UA. In return the client needs no header file and no `.proto`.

Next: [19_opcua_secure_update](../19_opcua_secure_update/README.md), OPC UA with encryption and users
