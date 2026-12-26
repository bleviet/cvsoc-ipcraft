"""Updates of an FPGA design and its program: signed packages, two slots, rollback.

    signature.py   is this data signed with our key?
    bundle.py      the package: a signed manifest and the files that it lists
    slots.py       which version runs, and the way to another one and back
    pack.py        makes packages, on the PC

The folder knows nothing about what is updated or how an update arrives. A phase describes
that with a slots.Product and with a front end (16_field_update: HTTP, 18_gige_camera: a
local socket). Everything except pack.py runs on the board, where Python has only a part
of its library: no ssl, zlib or xml.
"""
