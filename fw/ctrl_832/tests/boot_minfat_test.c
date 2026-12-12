/* GPL-3.0-or-later. Exercise the bootstrap loader with a sector-level SD mock. */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "../../ctrl_boot_832/minfat.h"
#include "../../ctrl_boot_832/spi.h"

static uint8_t disk[32][512], image[1024];
static int failed_sector = -1;

int sd_read_sector(unsigned long lba, unsigned char *buf)
{
    assert(lba < 32);
    if ((int)lba == failed_sector)
        return 0;
    memcpy(buf, disk[lba], 512);
    return 1;
}

static void put32(uint8_t *p, uint32_t value)
{
    for (int i = 0; i < 4; ++i)
        p[i] = value >> (8*i);
}

static void check_load(int last_sector)
{
    memset(image, 0, sizeof(image));
    assert(FindDrive());
    assert(LoadFile("832OSDU0BIN", image) == 513);
    assert(!memcmp(image, disk[26], 512));
    assert(image[512] == disk[last_sector][0]);
}

static void check_fat(int fat32)
{
    uint8_t *boot = disk[0], *entry = disk[25];
    memset(disk, 0, sizeof(disk));
    boot[0] = 0xeb;
    boot[12] = 2;  /* 512-byte sectors */
    boot[13] = 1;
    boot[14] = 24;
    boot[16] = 1;
    boot[32] = 32;
    boot[510] = 0x55;
    boot[511] = 0xaa;
    if (fat32) {
        memcpy(boot+82, "FAT32   ", 8);
        boot[36] = 1;
        boot[44] = 2;  /* root at cluster 2 */
        put32(disk[24]+4*3, 0xf0000006);  /* high nibble is reserved */
        entry[26] = 3;
    } else {
        memcpy(boot+54, "FAT16   ", 8);
        boot[17] = 16;  /* fixed one-sector root */
        boot[22] = 1;
        disk[24][2*2] = 5;
        entry[26] = 2;
    }
    memcpy(entry, "832OSDU0BIN", 11);
    put32(entry+28, 513);
    memset(disk[26], 0x5a, 512);
    disk[29][0] = 0x29;
    check_load(29);
}

static void make_exfat(int contiguous)
{
    uint8_t *boot = disk[0], *primary = disk[25] + 480, *stream = disk[30];
    uint32_t boot_sum = 0;
    uint16_t set_sum = 0;

    memset(disk, 0, sizeof(disk));
    boot[0] = 0xeb;
    memcpy(boot+3, "EXFAT   ", 8);
    boot[72] = 32;  /* sectors */
    boot[80] = 24;  /* FAT */
    boot[84] = 1;
    boot[88] = 25;  /* heap, one sector per cluster */
    boot[92] = 7;
    boot[96] = 2;
    boot[105] = 1;
    boot[108] = 9;
    boot[110] = 1;
    boot[510] = 0x55;
    boot[511] = 0xaa;
    for (int i = 0; i < 11*512; ++i)
        if (i != 106 && i != 107 && i != 112)
            boot_sum = ((boot_sum >> 1) | (boot_sum << 31)) + disk[i/512][i%512];
    for (int i = 0; i < 512; i += 4)
        put32(disk[11]+i, boot_sum);

    /* The file entry ends root cluster 2. Its stream and name start cluster 7. */
    memset(disk[25], 0x05, 480);
    put32(disk[24]+4*2, 7);
    put32(disk[24]+4*7, UINT32_MAX);
    primary[0] = 0x85;
    primary[1] = 2;
    stream[0] = 0xc0;
    stream[1] = contiguous ? 3 : 1;
    stream[3] = 12;
    put32(stream+8, 513);
    put32(stream+20, 3);
    put32(stream+24, 513);
    stream[32] = 0xc1;
    for (int i = 0; i < 12; ++i)
        stream[34+2*i] = "832osdu0.Bin"[i];
    for (int i = 0; i < 96; ++i)
        if (i != 2 && i != 3)
            set_sum = ((set_sum >> 1) | (set_sum << 15)) + (i < 32 ? primary[i] : stream[i-32]);
    primary[2] = set_sum;
    primary[3] = set_sum >> 8;

    /* For NoFatChain the FAT is deliberately empty. Otherwise follow 3 -> 6. */
    if (!contiguous) {
        put32(disk[24]+4*3, 6);
        put32(disk[24]+4*6, UINT32_MAX);
    }
    memset(disk[26], 0xa5, 512);
    disk[27][0] = 0x27;
    disk[29][0] = 0x29;
}

int main(void)
{
    check_fat(0);
    check_fat(1);
    make_exfat(1);
    check_load(27);
    disk[11][0] ^= 1;
    assert(!FindDrive());

    make_exfat(0);
    failed_sector = 29;
    assert(FindDrive() && !LoadFile("832OSDU0BIN", image));
    failed_sector = -1;
    check_load(29);
    disk[25][482] ^= 1;
    assert(FindDrive() && !LoadFile("832OSDU0BIN", image));

    puts("boot_minfat_test passed");
    return 0;
}
