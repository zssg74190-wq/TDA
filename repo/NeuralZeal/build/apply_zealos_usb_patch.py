#!/usr/bin/env python3
"""Apply the NeuralZil USB RAM-image integration to a ZealOS checkout.

Every replacement is anchored to the upstream source and must occur exactly
once. The build stops if the expected ZealOS source shape has changed.
"""
from pathlib import Path
import sys

if len(sys.argv) != 2:
    raise SystemExit("usage: apply_zealos_usb_patch.py ZEALOS_ROOT")

root = Path(sys.argv[1]).resolve()

def replace_once(relpath: str, old: str, new: str, label: str) -> None:
    path = root / relpath
    if not path.is_file():
        raise SystemExit(f"missing ZealOS source file: {path}")
    raw = path.read_bytes()
    try:
        text = raw.decode("utf-8")
        encoding = "utf-8"
    except UnicodeDecodeError:
        # Older ZealOS .ZC sources may contain legacy single-byte characters.
        text = raw.decode("latin-1")
        encoding = "latin-1"
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"{label}: expected exactly one source match in {relpath}, found {count}")
    path.write_bytes(text.replace(old, new, 1).encode(encoding))

# 1. Reserve the RAM-resident ISO in the BIOS E820 map before page allocator
#    initialization. Stage2 writes NZRD at physical 0x700 and places the ISO
#    at the top of an E820 usable region.
replace_once(
    "src/Kernel/KStart16.ZC",
    "\t\tMOV \tCX,  MEM_E820_ENTRIES_NUM - 1 //Leave one to terminate",
    "\t\tMOV \tCX,  MEM_E820_ENTRIES_NUM - 2 //Leave one for NZRD reservation and one to terminate",
    "E820 entry capacity",
)
e820_anchor = (
    "@@50: \tADD\t\tSP,  2 //if called failed we want to nullify the PUSHed CX value.\n\n"
    "//Find max of E820 to set mapped space."
)
e820_insert = r"""@@50: \tADD\t\tSP,  2 //if called failed to nullify the PUSHed CX value.

//If NZUSB supplied an ISO image in high RAM, reserve it in the E820 map.
//The image is placed at the top of a usable E820 range, so truncating that
//range and appending one reserved entry leaves all other RAM available.
		PUSH	DS
		XOR		AX, AX
		MOV		DS, AX
		CMP		U32 [0x700], 0x44525A4E // 'NZRD'
		JE		@@74
		POP		DS
		JMP		@@75
@@74:	MOV		EBP, U32 [0x708] // RAM ISO physical base
		MOV		ESI, U32 [0x710] // RAM ISO byte size
		POP		DS
		MOV		DI, MEM_E820
@@76:	MOV		CL, CMemE820.type[DI]
		TEST	CL, CL
		JZ		@@72
		CMP		CL, 1
		JNE		@@77
		MOV		EBX, CMemE820.base[DI]
		MOV		ECX, CMemE820.base+4[DI]
		TEST	ECX, ECX
		JNZ		@@77
		CMP		EBX, EBP
		JA		@@77
		MOV		EAX, CMemE820.len[DI]
		MOV		EDX, CMemE820.len+4[DI]
		ADD		EAX, EBX
		ADC		EDX, ECX
		TEST	EDX, EDX
		JNZ		@@78
		CMP		EAX, EBP
		JBE		@@77
@@78:	MOV		EAX, EBP
		SUB		EAX, EBX
		MOV		CMemE820.len[DI], EAX
		MOV		U32 CMemE820.len+4[DI], 0
		MOV		DI, MEM_E820
@@79:	MOV		CL, CMemE820.type[DI]
		TEST	CL, CL
		JZ		@@80
		ADD		DI, sizeof(CMemE820)
		JMP		@@79
@@80:	MOV		EAX, EBP
		MOV		CMemE820.base[DI], EAX
		MOV		U32 CMemE820.base+4[DI], 0
		MOV		EAX, ESI
		MOV		CMemE820.len[DI], EAX
		MOV		U32 CMemE820.len+4[DI], 0
		MOV		U8 CMemE820.type[DI], 2 // reserved
		JMP		@@75
@@77:	ADD		DI, sizeof(CMemE820)
		JMP		@@76
@@72:	//Descriptor did not match an E820 usable range: disable NZUSB mount.
		PUSH	DS
		XOR		AX, AX
		MOV		DS, AX
		MOV		U32 [0x700], 0
		POP		DS
@@75:

//Find max of E820 to set mapped space."""
replace_once(
    "src/Kernel/KStart16.ZC",
    e820_anchor,
    e820_insert,
    "NZRD E820 reservation",
)

# 2. Interpret BDT_RAM devices with 2048-byte sectors as RAM-backed ISO media;
#    retain the normal RedSea RAM disk path for existing A:/B: drives.
ram_old = """\t\t\tcase BDT_RAM:
\t\t\t\tif (!bd->RAM_disk)
\t\t\t\t{
\t\t\t\t\tbd->RAM_disk = SysMAlloc((bd->max_blk + 1) << BLK_SIZE_BITS);
\t\t\t\t\tbd->max_blk = MSize(bd->RAM_disk) >> BLK_SIZE_BITS - 1;
\t\t\t\t}
\t\t\t\tdrive->fs_type = FSt_REDSEA;
\t\t\t\tdrive->size = bd->max_blk + 1 - bd->drv_offset;
\t\t\t\tif (RedSeaValidate(bd->first_drive_let))
\t\t\t\t\tRedSeaInit(drive);
\t\t\t\telse
\t\t\t\t\tRedSeaFormat(bd->first_drive_let);
\t\t\t\tres = TRUE;
\t\t\t\tbreak;"""
ram_new = """\t\t\tcase BDT_RAM:
\t\t\t\tif (!bd->RAM_disk)
\t\t\t\t{
\t\t\t\t\tbd->RAM_disk = SysMAlloc((bd->max_blk + 1) << BLK_SIZE_BITS);
\t\t\t\t\tbd->max_blk = MSize(bd->RAM_disk) >> BLK_SIZE_BITS - 1;
\t\t\t\t}
\t\t\t\tif (bd->blk_size == DVD_BLK_SIZE)
\t\t\t\t{//NZUSB: RAM-backed El Torito ISO, mounted through the native ISO/RedSea probe.
\t\t\t\t\tdrive->fs_type = FSt_ISO9660;
\t\t\t\t\tdrive->size = bd->max_blk + 1;
\t\t\t\t\tres = ISOInit(drive, 0);
\t\t\t\t}
\t\t\t\telse
\t\t\t\t{
\t\t\t\t\tdrive->fs_type = FSt_REDSEA;
\t\t\t\t\tdrive->size = bd->max_blk + 1 - bd->drv_offset;
\t\t\t\t\tif (RedSeaValidate(bd->first_drive_let))
\t\t\t\t\t\tRedSeaInit(drive);
\t\t\t\t\telse
\t\t\t\t\t\tRedSeaFormat(bd->first_drive_let);
\t\t\t\t\tres = TRUE;
\t\t\t\t}
\t\t\t\tbreak;"""
replace_once(
    "src/Kernel/BlkDev/DiskBlkDev.ZC",
    ram_old,
    ram_new,
    "BDT_RAM ISO support",
)

# 3. Register the RAM image as a read-only 2048-byte block device before the
#    kernel selects its boot volume, then make A:/Home the USB Live home path.
kmain_function = """U0 KMain()
{//Continued from $LK,"KStart64.ZC",A="FF:::/Kernel/KStart64.ZC,I32 &KMain"$"""
mount_function = """U0 NZUsbRamImageMount()
{
\tU32\t\t*desc = 0x700;
\tCBlkDev\t*bd;
\tI64\t\tbytes;

\tif (desc[0] != 0x44525A4E) // 'NZRD'
\t\treturn;
\tif (desc[3] || desc[5]) // This build currently supports RAM images below 4 GiB.
\t\treturn;
\tbytes = desc[4];
\tif (bytes < 65536)
\t\treturn;

\tbd = BlkDevNextFreeSlot('A', BDT_RAM);
\tbd->RAM_disk = (U8 *)desc[2];
\tbd->max_blk = ((bytes + DVD_BLK_SIZE - 1) / DVD_BLK_SIZE) - 1;
\tbd->blk_size = DVD_BLK_SIZE;
\tif (BlkDevAdd(bd, I64_MIN, TRUE, TRUE))
\t\tblkdev.boot_drive_let = 'A';
}

""" + kmain_function
replace_once(
    "src/Kernel/KMain.ZC",
    kmain_function,
    mount_function,
    "NZUsbRamImageMount function",
)
replace_once(
    "src/Kernel/KMain.ZC",
    '\t"BlkDevsInitAll;\\n";\n\tBlkDevsInitAll;\n\t"\\nDiskChange(\':\');\\n";',
    '\t"BlkDevsInitAll;\\n";\n\tBlkDevsInitAll;\n\tNZUsbRamImageMount;\n\t"\\nDiskChange(\':\');\\n";',
    "NZRD disk registration",
)
replace_once(
    "src/Kernel/KMain.ZC",
    '\t"\\nDiskChange(\':\');\\n";\n\tDiskChange(\':\');\n\n\t#exe',
    '\t"\\nDiskChange(\':\');\\n";\n\tDiskChange(\':\');\n\n'
    '\t// USB Live boots from the RAM-backed ISO volume.\n'
    '\tif (blkdev.boot_drive_let == \'A\')\n'
    '\t{\n'
    '\t\tFree(kernel_config->home_dir);\n'
    '\t\tkernel_config->home_dir = SysStrNew("A:/Home");\n'
    '\t}\n\n\t#exe',
    "USB Live home directory",
)
print("NeuralZil USB kernel integration applied to ZealOS.")
