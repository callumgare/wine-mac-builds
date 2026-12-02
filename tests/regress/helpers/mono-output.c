/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Loaded into every Wine process of a run by helpers/mono-output
 * (DYLD_INSERT_LIBRARIES). Makes every output device look like one
 * channel at WMB_MONO_RATE Hz (default 16000) to whoever asks CoreAudio,
 * as a Bluetooth headset in call mode does: winecoreaudio then offers a
 * mono mix format, and the real device converts what it's given.
 */

#include <CoreAudio/CoreAudio.h>
#include <stdlib.h>
#include <string.h>

#define DYLD_INTERPOSE(_new, _old) \
    __attribute__((used)) static struct { const void *n; const void *o; } _interpose_##_old \
    __attribute__((section("__DATA,__interpose"))) = { (const void *)_new, (const void *)_old };

static int faked(const AudioObjectPropertyAddress *a)
{
    return a->mScope == kAudioObjectPropertyScopeOutput &&
           (a->mSelector == kAudioDevicePropertyNominalSampleRate ||
            a->mSelector == kAudioDevicePropertyStreamConfiguration ||
            a->mSelector == kAudioDevicePropertyPreferredChannelLayout);
}

static OSStatus my_size(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *size)
{
    if (!faked(a)) return AudioObjectGetPropertyDataSize(o, a, qs, q, size);
    if (a->mSelector == kAudioDevicePropertyPreferredChannelLayout) return kAudioHardwareUnknownPropertyError;
    if (a->mSelector == kAudioDevicePropertyStreamConfiguration) { *size = sizeof(AudioBufferList); return noErr; }
    *size = sizeof(Float64); return noErr;
}

static OSStatus my_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *size, void *data)
{
    if (!faked(a)) return AudioObjectGetPropertyData(o, a, qs, q, size, data);
    if (a->mSelector == kAudioDevicePropertyPreferredChannelLayout) return kAudioHardwareUnknownPropertyError;
    if (a->mSelector == kAudioDevicePropertyStreamConfiguration)
    {
        AudioBufferList *l = data;
        if (*size < sizeof(*l)) return kAudioHardwareBadPropertySizeError;
        memset(l, 0, sizeof(*l)); l->mNumberBuffers = 1; l->mBuffers[0].mNumberChannels = 1;
        *size = sizeof(*l); return noErr;
    }
    *(Float64 *)data = getenv("WMB_MONO_RATE") ? atof(getenv("WMB_MONO_RATE")) : 16000.0;
    *size = sizeof(Float64); return noErr;
}

DYLD_INTERPOSE(my_size, AudioObjectGetPropertyDataSize)
DYLD_INTERPOSE(my_get, AudioObjectGetPropertyData)
