# 19: OPC UA with encryption, users and signed updates

In [phase 17](../17_opcua_hps_led/README.md) everybody on the network could switch the LEDs. Now the board
lets in only computers that it trusts and users that it knows, everything is encrypted, and a new version of
the server comes over the same connection.

## Three locks

Each one stops somebody else:

| Lock | Question | Stops |
|---|---|---|
| Certificate | Is this computer allowed to talk to the board? | everybody else on the network |
| Login with a role | What may this person do? | a colleague who installs an update by mistake |
| Signature of the update | Did we make this version? | a stolen password, and a server that somebody has broken into |

The third lock is the one of [phase 16](../16_field_update/README.md), with the same code. The first two are part of OPC UA.
The library [open62541](https://www.open62541.org) does the encryption with Mbed TLS; `ua_micro.c` of phase 17 is not enough
for that.

## Without the board

<!-- run: setup -->

```bash
cd 19_opcua_secure_update
make test            # the server, a client, updates and attacks
make sim             # server and update service on this PC, until Ctrl+C
```

<!-- run: test -->

<!-- run: sim -->

The rest goes into a second terminal. Only the FPGA is simulated.

```bash
make endpoints BOARD=localhost
```

<!-- run: endpoints -->

A client may ask this without a login: which connections are there? All three encrypt (`SignAndEncrypt`), and all want
a user name. A connection without encryption is good for this one question and nothing else.

### Users

| Role | reads | switches LEDs | updates |
|---|---|---|---|
| `observer` | yes | | |
| `operator` | yes | yes | |
| `engineer` | yes | | yes |

```bash
make browse BOARD=localhost ROLE=observer    # everything is there, but only for reading
make write  BOARD=localhost VAL=0xA5         # as operator
make write  BOARD=localhost ROLE=engineer    # refused
```

<!-- run: browse -->

<!-- run: write -->

The engineer may not switch the LEDs: nobody has more rights than the work needs. For this tutorial each role has one
user. In a real plant every person has a user of their own, so that the log says who did something:

```text
2026-12-27 01:36:33 UTC  operator (O=cvsoc, CN=workstation): LEDs 0xA5
```

### Update

```bash
make status    BOARD=localhost               # 1.0.0
make update-v2 BOARD=localhost               # 2.0.0
```

<!-- run: status -->

<!-- run: update -->

The update contains the server itself. That is important: the version of open62541 in our Buildroot has
[weaknesses](https://openwall.com/lists/oss-security/2026/07/30/25) that became known later. A server that cannot replace
itself would keep such a weakness for ever.

So the connection breaks during the update. The client comes back until it finds the result.

```bash
make update-foreign BOARD=localhost          # signed with another key: rejected
make update-old     BOARD=localhost          # an older version: rejected
make update-bad-rbf BOARD=localhost          # the FPGA does not accept the design: rollback
make update-crash   BOARD=localhost          # the new server ends at once: rollback
```

<!-- run: update-foreign -->

<!-- run: update-crash -->

### Attacks

Now try to get in. Each command succeeds if the board refuses it, and shows the answer:

```bash
make attack-unencrypted     BOARD=localhost  # a connection without encryption
make attack-stranger        BOARD=localhost  # the right password, but an unknown computer
make attack-anonymous       BOARD=localhost  # a trusted computer, but no login
make attack-operator-update BOARD=localhost  # an operator sends an update
make attack-guess           BOARD=localhost  # five wrong passwords, then the right one
```

A computer that is trusted can get lost. Then its certificate is put on the list of revoked ones:

```bash
make client PC=laptop                        # one more computer that the boards trust
make revoke PC=laptop BOARD=localhost        # not any more; tries it
```

<!-- run: attack-unencrypted -->

<!-- run: attack-stranger -->

<!-- run: attack-operator-update -->

<!-- run: attack-guess -->

<!-- run: laptop -->

<!-- run: revoke -->

After five wrong passwords the user is locked for 30 seconds. The answers say little on purpose. The reason is in the
log of the board: `build/sim/opcua_server.log`, or `/var/log/opcua_server.log`. A connection that is open while its
computer is revoked ends after a minute at most: then the board wants to see the certificate again.

## Who trusts whom

Both sides must be sure who the other one is. They do it in different ways:

```text
 your PC: .keys/opcua/                                 board: /etc/opcua/

 ca.key.pem ──signs──► workstation.crt.der ──shows──►  trusted/ca.crt.pem    "signed by this CA?"
                                                       revoked/ca.crl.pem    "not on the list of lost ones?"
 servers/<board>.crt.der  "exactly this one?" ◄─shows── own/server.crt.der
 passwords.json ───────────────login───────────────►   users                 name, role, hash
```

- **The board trusts a CA** (certificate authority), not single computers. So you can add a computer later without
  touching the boards: `make client PC=<name>`.
- **The PC knows the certificate of each board.** Somebody who pretends to be the board does not have its key, and does not
  even get to see the password.
- **The key of the board is made on the board** and never leaves it.
- **The board does not store passwords,** only hashes that are slow to compute (PBKDF2), so that guessing takes long.

`make pki` creates all this at the first use, with random passwords. Git ignores `.keys/`. `ca.key.pem` is the most valuable
file: who has it can make computers that every board trusts.

## With the board

```bash
make                                    # SD card image; see phase 10 for `make flash`
ssh-copy-id root@192.168.1.100          # password: root
make provision BOARD=192.168.1.100
```

<!-- run: rbf -->

<!-- run: linux -->

<!-- run: card -->

<!-- run: boot -->

<!-- run: provision -->

Before `make provision` the board opens no OPC UA port, because it does not know whom to trust. The command

1. sets the clock: a certificate counts only between two dates, and the DE10-Nano starts in 1970,
2. switches off the SSH login with a password. Everybody knows `root`; from now on only your SSH key counts,
3. sends the certificate of the CA and the users over SSH,
4. lets the board make its key, and fetches the certificate.

Then all commands from above work with the address of the board:

```bash
make browse    BOARD=192.168.1.100
make update-v2 BOARD=192.168.1.100      # the LEDs show 0xA5
```

<!-- run: browse-board -->

<!-- run: update-board -->

Without power the clock stops. The board stores the time every hour and goes on from there (`software/update/clock.py`), so
the certificates stay valid.

## How the software is divided

```text
 opcua_server (C, user opcua)                      opcua_update.py (Python, root)
 ┌──────────────────────────────────────┐          ┌─────────────────────────────────────┐
 │ led_nodes.c  update_nodes.c          │          │ OpcUaProduct: stop, load the FPGA,  │
 │   what clients see                   │  local   │   start, check                      │
 │ access.c     who may do what         │  socket  ├─────────────────────────────────────┤
 │ identity.c   keys and certificates   ├─────────►│ common/software/firmware_update/    │
 ├──────────────────────────────────────┤          │   signature, two slots, rollback    │
 │ users.c  upload.c  json_text.c       │          └─────────────────────────────────────┘
 │   know nothing about OPC UA          │
 └──────────────────────────────────────┘
```

- **The program on the network has the fewest rights.** It opens the bridge to the FPGA as root and then becomes the user
  `opcua`, who can change neither the certificates nor the slots. Somebody who breaks into it still cannot install
  anything: the other program checks the signature. An update ends everything that runs as `opcua`, so nobody can hold on to the port.
  But the server must be able to read its key. After a break-in the key counts as stolen; make a new one with
  `ssh root@<board> rm -r /etc/opcua/own` and `make provision`.
- **The rights are in one place.** Each node says what it needs (`MAY_OPERATE`), and `access.c` checks it before a function of
  the node is called. A node that says nothing is closed.
- **When in doubt, closed.** Without a list of revoked computers the library would accept them all, so the server does not
  start. A new version that also offers a connection without encryption counts as broken, and the old one comes
  back. A server that has crashed is started again.
- **`Install` wants the SHA-256 of the package.** Otherwise a second engineer could replace the file between sending and
  installing.

`software/libraries/` downloads open62541 and Mbed TLS in fixed versions, compares their checksums, and leaves out
the parts that nobody uses.

## Other clients

A general client works, too, if it has a certificate of our CA. Make one with `make client PC=<name>`, and take the application URI
`urn:cvsoc:opcua-client:<name>`. The tests here use the client library `asyncua`. We have not tried UaExpert.

## What is missing for a product

- Who takes out the SD card can read the key of the board and change what it trusts:
  [phase 13](../13_secure_boot/README.md).
- Anybody with a trusted computer can lock a user again and again with wrong passwords.
- The log is in the RAM and grows until the next start.
- A real clock or a time server. After a long time without power the clock is late, and an expired certificate may still
  count.
- The nodes for the update have the names and the way of working of the standard (`Open`, `Write`, `Close` as in part 20), but not
  its complete types for updates (part 100).

Next: [18_gige_camera](../18_gige_camera/README.md)
