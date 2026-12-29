/* Exercise the 832 sample clock and stereo ring without peripheral accesses. */
#include <assert.h>
#include <stdio.h>
#include "../hardware.h"

#undef HW_TIMER
#undef AUDIO_BUFFER
static unsigned int timer, buffer[AUDIO_BUFFER_SIZE / 2], starts, stops;
#define HW_TIMER (timer << 8)
#define AUDIO_BUFFER ((char *)buffer)
#include "../drivesounds.c"

void audio_start(void) { ++starts; }
void audio_stop(void) { ++stops; }

int main(void)
{
    static short sound[] = {0x1234, -2, 0x7fff};
    struct drivesound *sample = &drivesounds.sounds[DRIVESOUND_INSERT];
    sample->base = sound;
    sample->length = 3;
    drivesounds.loaded = 1;
    drivesounds_queueevent(DRIVESOUND_INSERT);
    assert(!drivesounds_fill() && !starts);
    drivesounds_enable(DRIVESOUNDS_FLOPPY);
    timer = 0xfffffe;
    drivesounds_queueevent(DRIVESOUND_INSERT);
    timer = 0xffffff;
    assert(drivesounds_fill() && drivesounds.cursor == 2);
    assert(buffer[0] == 0x34123412U && buffer[1] == 0);
    timer = 1;
    assert(drivesounds_fill() && drivesounds.cursor == 6);
    assert(buffer[1] == 0xfefffeffU && buffer[2] == 0xff7fff7fU);
    assert(starts == 0);
    timer = 8190;
    assert(drivesounds_fill() && starts == 1);
    ++timer;
    assert(drivesounds_fill() && starts == 1);
    timer = 16381;
    drivesounds_fill();
    drivesounds_queueevent(DRIVESOUND_INSERT);
    timer += 3;
    assert(drivesounds_fill() && drivesounds.cursor == 4);
    assert(buffer[AUDIO_BUFFER_SIZE / 2 - 1] == 0x34123412U);
    assert(buffer[0] == 0xfefffeffU && buffer[1] == 0xff7fff7fU);
    drivesounds_disable(DRIVESOUNDS_FLOPPY);
    assert(stops == 1 && !drivesounds_fill());
    puts("PASS: optional 832 drive sounds, timer wrap, stereo packing, buffer wrap and stop");
    return 0;
}
