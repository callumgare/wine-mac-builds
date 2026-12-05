/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * audio-tone.exe [seconds] [default|other|pause]: plays a quiet 440 Hz
 * tone (-26 dBFS) through IAudioClient in shared mode, for that long
 * (default 60 s), to see which output a program's sound goes to.
 *
 *   default: the default render endpoint
 *   other:   the first render endpoint that isn't the default
 *   pause:   the default endpoint, stopped for 10 s of every 20 (10-20 s,
 *            30-40 s...), printing each stop and start
 *
 * Prints the endpoint's ID, its mix format and, at the end, the stream's
 * position (IAudioClock) to stdout.
 *
 * Build: x86_64-w64-mingw32-clang -O2 -o audio-tone.exe audio-tone.c
 *   -lole32 -luuid
 */
#define COBJMACROS
#include <windows.h>
#include <initguid.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv)
{
    int secs = argc > 1 ? atoi(argv[1]) : 60;
    const char *mode = argc > 2 ? argv[2] : "default";
    IMMDeviceEnumerator *en; IMMDevice *dev = NULL; IAudioClient *ac; IAudioRenderClient *rc;
    WAVEFORMATEX *wfx; UINT32 bufsize, pad, i; double phase = 0; DWORD start; HRESULT hr;
    WCHAR *id; BOOL paused = FALSE;

    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    hr = CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL, &IID_IMMDeviceEnumerator, (void **)&en);
    if (FAILED(hr)) { printf("enum %lx\n", hr); return 1; }
    if (!strcmp(mode, "other")) {
        IMMDeviceCollection *col; IMMDevice *def; WCHAR *defid; UINT n;
        IMMDeviceEnumerator_GetDefaultAudioEndpoint(en, eRender, eConsole, &def);
        IMMDevice_GetId(def, &defid);
        IMMDeviceEnumerator_EnumAudioEndpoints(en, eRender, DEVICE_STATE_ACTIVE, &col);
        IMMDeviceCollection_GetCount(col, &n);
        for (i = 0; i < n && !dev; i++) {
            IMMDevice *d; WCHAR *did;
            IMMDeviceCollection_Item(col, i, &d);
            IMMDevice_GetId(d, &did);
            if (wcscmp(did, defid)) dev = d; else IMMDevice_Release(d);
        }
        if (!dev) { printf("no other endpoint\n"); return 1; }
    } else IMMDeviceEnumerator_GetDefaultAudioEndpoint(en, eRender, eConsole, &dev);
    IMMDevice_GetId(dev, &id);
    printf("endpoint %ls\n", id); fflush(stdout);
    IMMDevice_Activate(dev, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)&ac);
    IAudioClient_GetMixFormat(ac, &wfx);
    printf("mix format %lu Hz, %u ch\n", wfx->nSamplesPerSec, wfx->nChannels); fflush(stdout);
    hr = IAudioClient_Initialize(ac, AUDCLNT_SHAREMODE_SHARED, 0, 2000000, 0, wfx, NULL);
    if (FAILED(hr)) { printf("init %lx\n", hr); return 1; }
    IAudioClient_GetBufferSize(ac, &bufsize);
    IAudioClient_GetService(ac, &IID_IAudioRenderClient, (void **)&rc);
    IAudioClient_Start(ac);
    start = GetTickCount();
    while (GetTickCount() - start < secs * 1000u) {
        DWORD t = GetTickCount() - start;
        if (!strcmp(mode, "pause")) {
            BOOL want = (t / 10000) % 2 == 1;
            if (want != paused) { paused = want; if (paused) IAudioClient_Stop(ac); else IAudioClient_Start(ac);
                printf("%s at %lu ms\n", paused ? "stopped" : "started", t); fflush(stdout); }
        }
        IAudioClient_GetCurrentPadding(ac, &pad);
        if (bufsize - pad > 0) {
            UINT32 n = bufsize - pad; float *buf; UINT32 c;
            if (SUCCEEDED(IAudioRenderClient_GetBuffer(rc, n, (BYTE **)&buf))) {
                for (i = 0; i < n; i++) {
                    float v = 0.05f * sin(phase); phase += 2 * 3.14159265 * 440 / wfx->nSamplesPerSec;
                    for (c = 0; c < wfx->nChannels; c++) buf[i * wfx->nChannels + c] = v;
                }
                IAudioRenderClient_ReleaseBuffer(rc, n, 0);
            }
        }
        Sleep(20);
    }
    { UINT64 pos, freq; IAudioClock *clk;
      IAudioClient_GetService(ac, &IID_IAudioClock, (void **)&clk);
      IAudioClock_GetFrequency(clk, &freq); IAudioClock_GetPosition(clk, &pos, NULL);
      printf("done, position %.2f s\n", (double)pos / freq); }
    IAudioClient_Stop(ac);
    return 0;
}
