#ifndef MINFAT_H
#define MINFAT_H

/* Mount a volume at sector zero or in the first MBR partition. */
unsigned char FindDrive(void);

/* Read the root firmware file by its 11-byte FAT name (832OSDU0BIN).
 * The destination receives whole sectors. Return the byte size or zero. */
int LoadFile(const char *name, unsigned char *destination);

#endif
