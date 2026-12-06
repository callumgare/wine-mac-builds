/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686
 * Timeout: 60
 * Versions: 10.[1-9] 10.[1-9]? 1[1-9].* [2-9]?.*
 * Libs: -ldsound -ldxguid
 * Wrapper: mono-output
 * Guards: dsound-3d-mono-format
 * Fails without on: wine-macfixes-11.22-quick20261201T160931, macOS 26.7.2, M1 Max, 2026-12-02
 *
 * Nancy Drew games (and every other DirectSound game tried) crashed about
 * 2 s in when the default output was a Bluetooth headset in call mode
 * (1 channel, 16 kHz). On a mono device, DSOUND_Calc3DBuffer returned
 * before calculating the buffer's format, so a 3D buffer was created with
 * no frequency, channel map or input delay, and its input tail was
 * allocated empty. Mixing it then fails an assertion (no channel map); once
 * something recalculates the format (the game's SetMode(DS3DMODE_DISABLE)),
 * the mixer writes its input tail far past that empty allocation and the
 * heap breaks (the mixer then faults on a NULL buffer in its list).
 *
 * helpers/mono-output makes the output look mono 16 kHz. This plays a
 * looping mono 44.1 kHz 3D buffer, as created and then after
 * SetMode(DS3DMODE_DISABLE), and measures its play position's speed each
 * time. Passes when it's still running and the buffer played at 44.1 kHz
 * both times; without the fix its position doesn't move or the mixer
 * fails the assertion (3 of 3 runs on macfixes 11.22, one way or the
 * other). Skipped without an output device.
 *
 * Versions leaves out 10.0: macfixes added the fix from 10.1 and doesn't
 * backport it to 10.0.
 */

#include <windows.h>
#include <mmreg.h>
#include <dsound.h>
#include <stdio.h>

#define NAME "dsound-3d-mono"
#define BUFFER_BYTES 176400  /* 2 s */

/* The play position's speed over half a second, in bytes per second. */
static DWORD play_rate(IDirectSoundBuffer *buf)
{
    DWORD start, end, writepos, t0, t1;
    IDirectSoundBuffer_GetCurrentPosition(buf, &start, &writepos);
    t0 = GetTickCount();
    Sleep(500);
    IDirectSoundBuffer_GetCurrentPosition(buf, &end, &writepos);
    t1 = GetTickCount();
    if (end < start) end += BUFFER_BYTES;
    return MulDiv(end - start, 1000, t1 - t0);
}

/* 88200 bytes per second at 44.1 kHz. */
static BOOL rate_ok(DWORD rate)
{
    return rate > 88200 * 6 / 10 && rate < 88200 * 14 / 10;
}

int main(void)
{
    WAVEFORMATEX fmt = {WAVE_FORMAT_PCM, 1, 44100, 88200, 2, 16, 0}, prim_fmt;
    DSBUFFERDESC desc = {sizeof(desc)};
    IDirectSound3DBuffer *buf3d;
    IDirectSoundBuffer *prim, *buf;
    IDirectSound *ds;
    void *p1, *p2;
    DWORD n1, n2, i, rate;
    HRESULT hr;
    HWND hwnd = CreateWindowA("static", NAME, WS_POPUP, 0, 0, 1, 1, NULL, NULL, NULL, NULL);

    if (FAILED(hr = DirectSoundCreate(NULL, &ds, NULL)))
    {
        printf(NAME ": skipped (no output device: DirectSoundCreate %#lx)\n", hr);
        return 77;
    }
    IDirectSound_SetCooperativeLevel(ds, hwnd, DSSCL_PRIORITY);

    desc.dwFlags = DSBCAPS_PRIMARYBUFFER | DSBCAPS_CTRL3D;
    if (FAILED(hr = IDirectSound_CreateSoundBuffer(ds, &desc, &prim, NULL)))
    {
        printf(NAME ": primary buffer %#lx\n", hr);
        return 1;
    }
    prim_fmt = (WAVEFORMATEX){WAVE_FORMAT_PCM, 2, 44100, 176400, 4, 16, 0};
    IDirectSoundBuffer_SetFormat(prim, &prim_fmt);

    desc.dwFlags = DSBCAPS_STATIC | DSBCAPS_LOCSOFTWARE | DSBCAPS_CTRL3D | DSBCAPS_CTRLFREQUENCY |
                   DSBCAPS_CTRLVOLUME | DSBCAPS_GETCURRENTPOSITION2 | DSBCAPS_MUTE3DATMAXDISTANCE;
    desc.dwBufferBytes = BUFFER_BYTES;
    desc.lpwfxFormat = &fmt;
    if (FAILED(hr = IDirectSound_CreateSoundBuffer(ds, &desc, &buf, NULL)))
    {
        printf(NAME ": 3D buffer %#lx\n", hr);
        return 1;
    }
    IDirectSoundBuffer_Lock(buf, 0, 0, &p1, &n1, &p2, &n2, DSBLOCK_ENTIREBUFFER);
    for (i = 0; i < n1 / 2; i++) ((short *)p1)[i] = (i % 100 < 50) ? 2000 : -2000;
    IDirectSoundBuffer_Unlock(buf, p1, n1, p2, n2);
    IDirectSoundBuffer_SetVolume(buf, -2857);

    IDirectSoundBuffer_Play(buf, 0, 0, DSBPLAY_LOOPING);
    Sleep(200);
    rate = play_rate(buf);
    printf(NAME ": as created, playing at %lu bytes/s (88200 expected)\n", rate);
    if (!rate_ok(rate)) return 1;
    fflush(stdout);

    if (FAILED(hr = IDirectSoundBuffer_QueryInterface(buf, &IID_IDirectSound3DBuffer, (void **)&buf3d)))
    {
        printf(NAME ": IDirectSound3DBuffer %#lx\n", hr);
        return 1;
    }
    IDirectSound3DBuffer_SetMode(buf3d, DS3DMODE_DISABLE, DS3D_IMMEDIATE);
    Sleep(200);
    rate = play_rate(buf);
    printf(NAME ": after SetMode(DS3DMODE_DISABLE), playing at %lu bytes/s\n", rate);
    if (!rate_ok(rate)) return 1;

    IDirectSoundBuffer_Stop(buf);
    IDirectSound3DBuffer_Release(buf3d);
    IDirectSoundBuffer_Release(buf);
    IDirectSoundBuffer_Release(prim);
    IDirectSound_Release(ds);
    printf(NAME ": passed\n");
    return 0;
}
