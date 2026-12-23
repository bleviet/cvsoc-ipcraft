# 11: LEDs over the network

Servers on the board set the LEDs for clients on your PC: first with two bytes per packet,
then with protobuf, then from a web page.

## Without the board

<!-- run: setup -->

```bash
cd 11_ethernet_hps_led
make test
```

This tests both protocols, the web gateway, and the C servers, which run on your PC with a
file in place of the FPGA.

<!-- run: test -->

## With the board

```bash
make                            # SD card image; see phase 10 for `make flash`
make find-board                 # shows the address of the board
make set-led BOARD=192.168.1.100 VAL=0xA5
make animate BOARD=192.168.1.100
make dashboard BOARD=192.168.1.100      # then open http://localhost:8080
```

<!-- run: rbf -->

<!-- run: linux -->

<!-- run: card -->

<!-- run: boot -->

<!-- run: find -->

<!-- run: set -->

<!-- run: get -->

<!-- run: animate -->

<!-- run: dashboard -->

The board gets its address by DHCP. The login is `root` with the password `root`, on the serial
port and with SSH.

In WSL2 the search does not reach the board, because WSL2 has a network of its own. Look up the
address on the serial port with `ip addr`. If the board is connected directly to the PC, `make deploy`
finds it with `BOARD=auto`.

## Two protocols

| | `led_server`, UDP port 5005 | `led_server_pb`, UDP port 5006 |
|---|---|---|
| Set the LEDs to `0xA5` | `01 A5` | `10 A5 01` |
| Defined in | `software/led_server/led_protocol.h` | `proto/led_command.proto` |
| A new field | breaks old clients | old clients ignore it |
| Commands | `make set-led`, `get-led`, `animate` | `make set-led-pb`, `get-led-pb`, `animate-pb` |

With protobuf, C code for the board and Python code for the PC are generated from the `.proto`
file. That is the idea of IPCraft for a network protocol: describe it once, generate both sides.
After a change run `make proto`.

<!-- run: set-pb -->

<!-- run: get-pb -->

<!-- run: proto -->

Both servers have the same frame: `common/software/linux/udp_server.c` receives a packet, calls
a function of the protocol and sends the answer.

## Change a server on a running board

```bash
ssh-copy-id root@192.168.1.100          # once
make deploy BOARD=192.168.1.100         # or deploy-pb
```

<!-- run: ssh -->

<!-- run: deploy -->

<!-- run: deploy-pb -->

This builds the server, copies it and restarts it, without a new SD card.

Next: [12_zephyr_led](../12_zephyr_led/README.md) or [16_field_update](../16_field_update/README.md)
