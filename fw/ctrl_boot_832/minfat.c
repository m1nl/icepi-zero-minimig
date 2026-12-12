/*
Copyright 2005, 2006, 2007 Dennis van Weeren
Copyright 2008, 2009 Jakub Bednarski

This file is part of Minimig

Minimig is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 3 of the License, or
(at your option) any later version.

Minimig is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <http://www.gnu.org/licenses/>.

Originally a sector-based FAT16 handler for disk images.

11-12-2005 - first version, ported from FAT1618.C

JB:
2008-10-11  - added SeekFile() and cluster_mask
            - limited file create and write support added
2009-05-01  - modified LoadDirectory() and GetDirEntry() to support sub-directories (with limitation of 511 files/subdirs per directory)
            - added GetFATLink() function
            - code cleanup
2009-05-03  - modified sorting algorithm in LoadDirectory() to display sub-directories above files
2009-08-23  - modified ScanDirectory() to support page scrolling and parent dir selection
2009-11-22  - modified FileSeek()
            - added FileReadEx()
2009-12-15  - all entries are now sorted by name with extension
            - directory short names are displayed with extensions

2012-07-24  - Major changes to fit the MiniSOC project - AMR
*/

/* Read-only boot path for one root file on FAT16, FAT32 or exFAT. */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "minfat.h"
#include "spi.h"
#include "uart.h"

#define SECTOR_SIZE 512
#define ENTRY_SIZE 32
#define MAX_ROOT_SECTORS 65536u  /* Limit scans on cyclic directory chains. */
#define ATTR_VOLUME 0x08
#define ATTR_DIRECTORY 0x10
#define FAT32_MASK 0x0fffffffu
#define EXFAT_FILE 0x85
#define EXFAT_STREAM 0xc0
#define EXFAT_NAME 0xc1
#define EXFAT_ALLOCATION_POSSIBLE 0x01
#define EXFAT_NO_FAT_CHAIN 0x02
#define EXFAT_NAME_LENGTH 12  /* 832OSDU0.BIN */
#define EXFAT_END 0xffffffffu

/* The next stage reserves host memory from 0x70000 for audio. */
#define MAX_IMAGE_SIZE (0x70000u - prg_start)

enum filesystem { UNKNOWN, FAT16, FAT32, EXFAT };
static enum filesystem format;
static uint32_t fat_start, data_start, sectors_per_cluster, last_cluster;
static uint32_t root_cluster, root_start, root_sectors;
static uint8_t sector[SECTOR_SIZE];
static uint32_t cached_fat_sector;

struct boot_file {
	uint32_t cluster;
	uint32_t size;
	int contiguous;
};

/* On-disk fields are little-endian and may be unaligned. */
static uint32_t le16(const uint8_t *p)
{
	return p[0] | (p[1] << 8);
}

static uint32_t le32(const uint8_t *p)
{
	return le16(p) | (le16(p+2) << 16);
}

static int boot_error(const char *message)
{
	puts(message);
	return 0;
}

static int read_sector(uint32_t lba, uint8_t *buffer)
{
	if(sd_read_sector(lba, buffer))
		return 1;
	printf("SD read failed at sector %u\n", lba);
	return 0;
}

static int valid_cluster(uint32_t cluster)
{
	return cluster >= 2 && cluster <= last_cluster;
}

static uint32_t first_sector(uint32_t cluster)
{
	return data_start + (cluster-2)*sectors_per_cluster;
}

static uint32_t fat_sector(uint32_t cluster)
{
	/* A sector holds 256 FAT16 links or 128 FAT32/exFAT links. */
	return format == FAT16 ? cluster >> 8 : cluster >> 7;
}

static enum filesystem detect_format(void)
{
	if(!memcmp(sector+3, "EXFAT   ", 8))
		return EXFAT;
	if(!memcmp(sector+82, "FAT32   ", 8))
		return FAT32;
	if(!memcmp(sector+54, "FAT16   ", 8))
		return FAT16;
	return UNKNOWN;
}

static int mount_fat(uint32_t base)
{
	uint32_t fat_count = sector[16];
	uint32_t fat_size = format == FAT16 ? le16(sector+22) : le32(sector+36);
	uint32_t total = le16(sector+19);
	uint32_t reserved = le16(sector+14);

	if(!total)
		total = le32(sector+32);
	sectors_per_cluster = sector[13];
	if(le16(sector+11) != SECTOR_SIZE || !sectors_per_cluster ||
	   (sectors_per_cluster & (sectors_per_cluster-1)) ||
	   !total || total-1 > ~base || !reserved || reserved >= total ||
	   !fat_count || !fat_size || fat_size > (total-reserved)/fat_count)
		return boot_error("Invalid FAT boot sector\n");

	fat_start = base + reserved;
	data_start = fat_start + fat_count*fat_size;
	if(format == FAT16)
	{
		/* FAT16 has a fixed root directory between the FATs and cluster 2. */
		root_cluster = 0;
		root_start = data_start;
		root_sectors = (le16(sector+17)+15) / 16;
		if(!root_sectors || root_sectors >= total-(root_start-base))
			return boot_error("Invalid FAT16 root\n");
		data_start += root_sectors;
	}
	else
		root_cluster = le32(sector+44) & FAT32_MASK;

	last_cluster = (total-(data_start-base))/sectors_per_cluster + 1;
	if(last_cluster >= (format == FAT16 ? 0xfff7u : 0x0ffffff7u) ||
	   fat_sector(last_cluster) >= fat_size)
		return boot_error("Invalid FAT size\n");
	return 1;
}

/* The checksum covers sectors 0..10 except VolumeFlags and PercentInUse.
 * Sector 11 contains the same checksum in every word. */
static int check_boot_region(uint32_t base)
{
	uint32_t sum = 0;
	unsigned int i, block;

	for(block=0; block<11; ++block)
	{
		if(block && !read_sector(base+block, sector))
			return 0;
		for(i=0; i<SECTOR_SIZE; ++i)
		{
			if(!block && (i == 106 || i == 107 || i == 112))
				continue;
			sum = ((sum >> 1) | (sum << 31)) + sector[i];
		}
	}
	if(!read_sector(base+11, sector))
		return 0;
	for(i=0; i<SECTOR_SIZE; i+=4)
		if(le32(sector+i) != sum)
			return boot_error("Bad exFAT boot checksum\n");
	return 1;
}

static int mount_exfat(uint32_t base)
{
	uint32_t total = le32(sector+72);
	uint32_t fat_offset = le32(sector+80);
	uint32_t fat_size = le32(sector+84);
	uint32_t heap_offset = le32(sector+88);
	uint32_t clusters = le32(sector+92);
	unsigned int cluster_shift = sector[109];

	/* exFAT 1.x, 512-byte sectors, one FAT and 32-bit SD sector addresses. */
	if(sector[105] != 1 || sector[108] != 9 || cluster_shift > 16 ||
	   sector[110] != 1 || le32(sector+76) || !total || total-1 > ~base)
		return boot_error("Unsupported exFAT volume\n");

	/* Both boot regions precede the FAT. Check bounds before adding base. */
	if(fat_offset < 24 || fat_offset >= heap_offset || heap_offset >= total ||
	   fat_size > heap_offset-fat_offset || !clusters || clusters > 0xfffffff5u ||
	   fat_sector(clusters+1) >= fat_size || clusters > ((total-heap_offset) >> cluster_shift))
		return boot_error("Invalid exFAT layout\n");

	fat_start = base + fat_offset;
	data_start = base + heap_offset;
	sectors_per_cluster = 1u << cluster_shift;
	last_cluster = clusters + 1;
	root_cluster = le32(sector+96);
	return check_boot_region(base);
}

unsigned char FindDrive(void)
{
	uint32_t base = 0;

	puts("Reading MBR\n");
	if(!read_sector(0, sector))
		return 0;
	format = detect_format();
	if(format == UNKNOWN)
	{
		/* The first partition's start LBA is at byte 446 + 8. */
		base = le32(sector+454);
		if(le16(sector+510) == 0x55aa)  /* Legacy byte-swapped MBR */
			base = ((uint32_t)sector[454] << 24) | (sector[455] << 16) |
			       (sector[456] << 8) | sector[457];
		else if(le16(sector+510) != 0xaa55)
			return boot_error("No partition signature found\n");
		if(!base)
			return boot_error("No first partition\n");
		printf("Reading boot sector %u\n", base);
		if(!read_sector(base, sector))
			return 0;
		format = detect_format();
	}
	if(format == UNKNOWN)
		return boot_error("Unsupported partition type!\n");
	if(le16(sector+510) != 0xaa55 || (sector[0] != 0xeb && sector[0] != 0xe9))
		return boot_error("Invalid boot signature\n");

	if(format == EXFAT)
	{
		if(!mount_exfat(base))
			return 0;
	}
	else if(!mount_fat(base))
		return 0;

	if(format != FAT16)
	{
		if(!valid_cluster(root_cluster))
			return boot_error("Invalid root cluster\n");
		root_start = first_sector(root_cluster);
		root_sectors = sectors_per_cluster;
	}
	return 1;
}

static uint32_t next_cluster(uint32_t cluster)
{
	uint32_t index = fat_sector(cluster);
	uint32_t link;

	/* File data goes directly to SDRAM, leaving the last FAT sector cached. */
	if(index != cached_fat_sector)
	{
		if(!read_sector(fat_start+index, sector))
			return 0;
		cached_fat_sector = index;
	}
	if(format == FAT16)
		return le16(sector + 2*(cluster & 255));
	link = le32(sector + 4*(cluster & 127));
	return format == FAT32 ? link & FAT32_MASK : link;
}

/* An exFAT entry set can cross sectors and even non-adjacent clusters.
 * Each returned pointer is valid only until the next sector read. */
struct directory {
	uint32_t cluster;
	uint32_t lba;
	uint32_t sectors_left;
	uint32_t offset;
	uint32_t scan_limit;
};

static const uint8_t *next_entry(struct directory *dir)
{
	const uint8_t *entry;

	if(dir->offset == SECTOR_SIZE)
	{
		if(!dir->sectors_left)
		{
			if(format == FAT16)
				return NULL;
			dir->cluster = next_cluster(dir->cluster);
			if(!valid_cluster(dir->cluster))
				return NULL;
			dir->lba = first_sector(dir->cluster);
			dir->sectors_left = sectors_per_cluster;
		}
		/* Reading a directory sector overwrites the cached FAT sector. */
		cached_fat_sector = ~0u;
		if(!dir->scan_limit-- || !read_sector(dir->lba++, sector))
			return NULL;
		--dir->sectors_left;
		dir->offset = 0;
	}
	entry = sector + dir->offset;
	dir->offset += ENTRY_SIZE;
	return entry[0] ? entry : NULL;
}

static int exfat_name_matches(const uint8_t *utf16, const char *name)
{
	int i;

	/* Insert the dot omitted from the fixed FAT name, 832OSDU0BIN. */
	for(i=0; i<EXFAT_NAME_LENGTH; ++i)
	{
		int expected = i == 8 ? '.' : *name++;
		int actual = le16(utf16 + 2*i);
		if(actual >= 'a' && actual <= 'z')
			actual -= 'a'-'A';
		if(actual != expected)
			return 0;
	}
	return 1;
}

static uint32_t entry_checksum(uint32_t sum, const uint8_t *entry)
{
	int i;
	for(i=0; i<ENTRY_SIZE; ++i)
	{
		/* Skip the checksum field in the primary entry itself. */
		if(entry[0] == EXFAT_FILE && (i == 2 || i == 3))
			continue;
		sum = (((sum >> 1) | (sum << 15)) + entry[i]) & 0xffff;
	}
	return sum;
}

static int find_exfat(struct directory *dir, const char *name, struct boot_file *file)
{
	const uint8_t *entry;

	while((entry = next_entry(dir)) != NULL)
	{
		unsigned int secondary;
		uint32_t expected, sum;

		if(entry[0] != EXFAT_FILE || (entry[4] & ATTR_DIRECTORY))
			continue;
		secondary = entry[1];
		if(secondary < 2 || secondary > 18)
			continue;
		expected = le16(entry+2);
		sum = entry_checksum(0, entry);

		/* Stream extension followed by one UTF-16 file name entry.
		 * Only boot fully initialized files with a 32-bit length. */
		entry = next_entry(dir);
		if(!entry)
			return 0;
		if(entry[0] != EXFAT_STREAM || !(entry[1] & EXFAT_ALLOCATION_POSSIBLE) ||
		   entry[3] != EXFAT_NAME_LENGTH)
			continue;
		file->size = le32(entry+24);
		if(le32(entry+12) || le32(entry+28) || le32(entry+8) != file->size)
			continue;
		file->cluster = le32(entry+20);
		file->contiguous = entry[1] & EXFAT_NO_FAT_CHAIN;
		sum = entry_checksum(sum, entry);

		entry = next_entry(dir);
		if(!entry)
			return 0;
		if(entry[0] != EXFAT_NAME || !exfat_name_matches(entry+2, name))
			continue;
		sum = entry_checksum(sum, entry);

		/* Optional vendor entries also participate in the set checksum. */
		while(secondary > 2)
		{
			entry = next_entry(dir);
			if(!entry || (entry[0] & 0xe0) != 0xe0)
				return boot_error("Invalid exFAT entry set\n");
			sum = entry_checksum(sum, entry);
			--secondary;
		}
		if(sum != expected)
			return boot_error("Bad exFAT file checksum\n");
		return 1;
	}
	return 0;
}

static int find_file(const char *name, struct boot_file *file)
{
	struct directory dir = {root_cluster, root_start, root_sectors, SECTOR_SIZE, MAX_ROOT_SECTORS};
	const uint8_t *entry;

	if(format == EXFAT)
		return find_exfat(&dir, name, file);

	while((entry = next_entry(&dir)) != NULL)
	{
		if((entry[11] & (ATTR_VOLUME | ATTR_DIRECTORY)) || memcmp(entry, name, 11))
			continue;
		file->size = le32(entry+28);
		file->cluster = le16(entry+26);
		if(format == FAT32)
			file->cluster |= (le16(entry+20) & 0x0fff) << 16;
		file->contiguous = 0;
		return 1;
	}
	return 0;
}

int LoadFile(const char *name, unsigned char *destination)
{
	struct boot_file file;
	uint32_t cluster, remaining, lba, i;

	if(!find_file(name, &file))
	{
		printf("Can't open %s\n", name);
		return 0;
	}
	if(!file.size || file.size > MAX_IMAGE_SIZE)
		return boot_error("Invalid firmware size\n");

	printf("file \"%s\" found\n", name);
	cluster = file.cluster;
	remaining = (file.size + SECTOR_SIZE-1) / SECTOR_SIZE;
	for(;;)
	{
		if(!valid_cluster(cluster))
			return boot_error("Invalid firmware cluster\n");
		lba = first_sector(cluster);
		for(i=0; i<sectors_per_cluster; ++i)
		{
			if(!read_sector(lba+i, destination))
				return 0;
			if(!--remaining)
			{
				if(format == EXFAT && !file.contiguous && next_cluster(cluster) != EXFAT_END)
					return boot_error("Invalid exFAT chain end\n");
				return file.size;
			}
			destination += SECTOR_SIZE;
		}
		/* NoFatChain files are contiguous and their FAT entries are undefined. */
		cluster = file.contiguous ? cluster+1 : next_cluster(cluster);
	}
}
