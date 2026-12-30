// Screon's virtual microphone (AudioServerPlugIn), loaded by coreaudiod into its sandboxed driver process.
//
//   [Screon.app] --writes--> "Screon Feed" (hidden) --ring by sample time--> "Screon" (microphone) --> every app
//
// Both devices share one time line taken from the clock of the machine, so a sample written for time T is read at time T:
// no messages between processes, no locks, no drift.
#include <CoreAudio/AudioServerPlugIn.h>
#include <mach/mach_time.h>
#include <math.h>
#include <stdatomic.h>
#include <string.h>

#define RATE 48000.0
#define PERIOD 16384
#define RING 65536              // a power of two, about 1.37 s

enum { kPlugIn = kAudioObjectPlugInObject, kMic = 2, kMicStream = 3, kFeed = 4, kFeedStream = 5 };

#define MIC_UID "com.ledinhcuong.screon.microphone.mic"
#define FEED_UID "com.ledinhcuong.screon.microphone.feed"

static AudioServerPlugInHostRef gHost;
static _Atomic UInt32 gRefs = 1;
static _Atomic UInt32 gRunning[2];          // [0] = mic, [1] = feed
static UInt64 gAnchor;
static double gTicksPerFrame;
static float gRing[RING];
static _Atomic SInt64 gWriteEnd;

static AudioServerPlugInDriverInterface gInterface;
static AudioServerPlugInDriverInterface *gInterfacePtr = &gInterface;
static AudioServerPlugInDriverRef gDriver = &gInterfacePtr;

static bool isDevice(AudioObjectID o) { return o == kMic || o == kFeed; }
static bool isStream(AudioObjectID o) { return o == kMicStream || o == kFeedStream; }
static int devIndex(AudioObjectID o) { return (o == kMic || o == kMicStream) ? 0 : 1; }

static AudioStreamBasicDescription format(void) {
    return (AudioStreamBasicDescription){
        .mSampleRate = RATE, .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked,
        .mBytesPerPacket = 4, .mFramesPerPacket = 1, .mBytesPerFrame = 4, .mChannelsPerFrame = 1, .mBitsPerChannel = 32};
}

#pragma mark - COM

static HRESULT QueryInterface(void *drv, REFIID iid, LPVOID *out) {
    if (drv != gDriver || !out) return kAudioHardwareBadObjectError;
    CFUUIDRef u = CFUUIDCreateFromUUIDBytes(NULL, iid);
    bool ok = CFEqual(u, IUnknownUUID) || CFEqual(u, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(u);
    if (!ok) { *out = NULL; return E_NOINTERFACE; }
    atomic_fetch_add(&gRefs, 1);
    *out = gDriver;
    return S_OK;
}
static ULONG AddRef(void *drv) { (void)drv; return atomic_fetch_add(&gRefs, 1) + 1; }
static ULONG Release(void *drv) {
    (void)drv;
    UInt32 r = atomic_load(&gRefs);
    return r ? atomic_fetch_sub(&gRefs, 1) - 1 : 0;
}

static OSStatus Initialize(AudioServerPlugInDriverRef d, AudioServerPlugInHostRef host) {
    if (d != gDriver) return kAudioHardwareBadObjectError;
    gHost = host;
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    gTicksPerFrame = 1e9 * tb.denom / tb.numer / RATE;
    gAnchor = mach_absolute_time();
    return noErr;
}
static OSStatus CreateDevice(AudioServerPlugInDriverRef d, CFDictionaryRef x, const AudioServerPlugInClientInfo *c, AudioObjectID *o) {
    (void)d; (void)x; (void)c; (void)o; return kAudioHardwareUnsupportedOperationError;
}
static OSStatus DestroyDevice(AudioServerPlugInDriverRef d, AudioObjectID o) { (void)d; (void)o; return kAudioHardwareUnsupportedOperationError; }
static OSStatus AddClient(AudioServerPlugInDriverRef d, AudioObjectID o, const AudioServerPlugInClientInfo *c) {
    (void)d; (void)c; return isDevice(o) ? noErr : kAudioHardwareBadObjectError;
}
static OSStatus RemoveClient(AudioServerPlugInDriverRef d, AudioObjectID o, const AudioServerPlugInClientInfo *c) { return AddClient(d, o, c); }
static OSStatus ConfigChange(AudioServerPlugInDriverRef d, AudioObjectID o, UInt64 a, void *i) {
    (void)d; (void)a; (void)i; return isDevice(o) ? noErr : kAudioHardwareBadObjectError;
}

#pragma mark - Properties

// One function gives both the size (out == NULL) and the data, so two tables cannot disagree.
static OSStatus property(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q,
                         UInt32 cap, UInt32 *size, void *out) {
#define RET(T, ...) do { *size = sizeof(T); if (out) { if (cap < sizeof(T)) return kAudioHardwareBadPropertySizeError; \
        *(T *)out = (T)__VA_ARGS__; } return noErr; } while (0)
#define RETSTR(s) do { *size = sizeof(CFStringRef); if (out) { if (cap < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError; \
        *(CFStringRef *)out = CFStringCreateWithCString(NULL, s, kCFStringEncodingUTF8); } return noErr; } while (0)
#define RETLIST(...) do { const AudioObjectID l[] = {__VA_ARGS__}; UInt32 n = sizeof l; \
        if (out) { if (n > cap) n = cap / sizeof(AudioObjectID) * sizeof(AudioObjectID); memcpy(out, l, n); } *size = n; return noErr; } while (0)

    const AudioObjectPropertySelector s = a->mSelector;
    if (o == kPlugIn) switch (s) {
        case kAudioObjectPropertyBaseClass: RET(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: RET(AudioClassID, kAudioPlugInClassID);
        case kAudioObjectPropertyOwner: RET(AudioObjectID, kAudioObjectUnknown);
        case kAudioObjectPropertyManufacturer: RETSTR("Screon");
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList: RETLIST(kMic, kFeed);
        case kAudioPlugInPropertyTranslateUIDToDevice: {
            AudioObjectID r = kAudioObjectUnknown;
            if (out) {
                if (qSize < sizeof(CFStringRef) || !q) return kAudioHardwareBadPropertySizeError;
                CFStringRef u = *(const CFStringRef *)q;
                if (u && CFEqual(u, CFSTR(MIC_UID))) r = kMic;
                else if (u && CFEqual(u, CFSTR(FEED_UID))) r = kFeed;
            }
            RET(AudioObjectID, r);
        }
        case kAudioPlugInPropertyResourceBundle: RETSTR("");
        default: return kAudioHardwareUnknownPropertyError;
    }

    if (isDevice(o)) {
        const bool mic = o == kMic;
        const AudioObjectPropertyScope own = mic ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput;
        const bool inScope = a->mScope == own || a->mScope == kAudioObjectPropertyScopeGlobal;
        switch (s) {
            case kAudioObjectPropertyBaseClass: RET(AudioClassID, kAudioObjectClassID);
            case kAudioObjectPropertyClass: RET(AudioClassID, kAudioDeviceClassID);
            case kAudioObjectPropertyOwner: RET(AudioObjectID, kPlugIn);
            case kAudioObjectPropertyName: RETSTR(mic ? "Screon" : "Screon Feed");
            case kAudioObjectPropertyManufacturer: RETSTR("Screon");
            case kAudioDevicePropertyDeviceUID: RETSTR(mic ? MIC_UID : FEED_UID);
            case kAudioDevicePropertyModelUID: RETSTR(mic ? "com.ledinhcuong.screon.microphone.mic.model" : "com.ledinhcuong.screon.microphone.feed.model");
            case kAudioDevicePropertyTransportType: RET(UInt32, kAudioDeviceTransportTypeVirtual);
            case kAudioDevicePropertyRelatedDevices: RETLIST(o);
            case kAudioDevicePropertyClockDomain: RET(UInt32, 'Scrn');
            case kAudioDevicePropertyDeviceIsAlive: RET(UInt32, 1);
            case kAudioDevicePropertyDeviceIsRunning: RET(UInt32, atomic_load(&gRunning[devIndex(o)]) > 0);
            case kAudioDevicePropertyDeviceCanBeDefaultDevice: RET(UInt32, mic && inScope);
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice: RET(UInt32, 0);
            case kAudioDevicePropertyIsHidden: RET(UInt32, !mic);
            case kAudioDevicePropertyLatency: RET(UInt32, 0);
            case kAudioDevicePropertySafetyOffset: RET(UInt32, 0);
            case kAudioDevicePropertyZeroTimeStampPeriod: RET(UInt32, PERIOD);
            case kAudioDevicePropertyNominalSampleRate: RET(Float64, RATE);
            case kAudioDevicePropertyAvailableNominalSampleRates: RET(AudioValueRange, {RATE, RATE});
            case kAudioObjectPropertyControlList: *size = 0; return noErr;
            case kAudioObjectPropertyOwnedObjects:
            case kAudioDevicePropertyStreams:
                if (!inScope) { *size = 0; return noErr; }
                RETLIST(mic ? kMicStream : kFeedStream);
            default: return kAudioHardwareUnknownPropertyError;
        }
    }

    if (isStream(o)) switch (s) {
        case kAudioObjectPropertyBaseClass: RET(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: RET(AudioClassID, kAudioStreamClassID);
        case kAudioObjectPropertyOwner: RET(AudioObjectID, o == kMicStream ? kMic : kFeed);
        case kAudioObjectPropertyOwnedObjects: *size = 0; return noErr;
        case kAudioStreamPropertyIsActive: RET(UInt32, 1);
        case kAudioStreamPropertyDirection: RET(UInt32, o == kMicStream);
        case kAudioStreamPropertyTerminalType:
            RET(UInt32, o == kMicStream ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeLine);
        case kAudioStreamPropertyStartingChannel: RET(UInt32, 1);
        case kAudioStreamPropertyLatency: RET(UInt32, 0);
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat: RET(AudioStreamBasicDescription, format());
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:
            RET(AudioStreamRangedDescription, {format(), {RATE, RATE}});
        default: return kAudioHardwareUnknownPropertyError;
    }
    return kAudioHardwareBadObjectError;
}

static Boolean HasProperty(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a) {
    (void)d; (void)p;
    UInt32 n;
    return a && property(o, a, 0, NULL, 0, &n, NULL) == noErr;
}
static bool settable(const AudioObjectPropertyAddress *a) {
    return a->mSelector == kAudioDevicePropertyNominalSampleRate || a->mSelector == kAudioStreamPropertyVirtualFormat ||
           a->mSelector == kAudioStreamPropertyPhysicalFormat;
}
static OSStatus IsSettable(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a, Boolean *out) {
    if (!a || !out) return kAudioHardwareIllegalOperationError;
    if (!HasProperty(d, o, p, a)) return kAudioHardwareUnknownPropertyError;
    *out = settable(a);
    return noErr;
}
static OSStatus GetSize(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a,
                        UInt32 qs, const void *q, UInt32 *size) {
    (void)d; (void)p;
    if (!a || !size) return kAudioHardwareIllegalOperationError;
    return property(o, a, qs, q, 0, size, NULL);
}
static OSStatus GetData(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a,
                        UInt32 qs, const void *q, UInt32 cap, UInt32 *size, void *out) {
    (void)d; (void)p;
    if (!a || !size || !out) return kAudioHardwareIllegalOperationError;
    return property(o, a, qs, q, cap, size, out);
}
// The format is fixed: only the value it already has can be set.
static OSStatus SetData(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a,
                        UInt32 qs, const void *q, UInt32 size, const void *in) {
    (void)qs; (void)q;
    if (!a || !in) return kAudioHardwareIllegalOperationError;
    if (!HasProperty(d, o, p, a)) return kAudioHardwareUnknownPropertyError;
    if (!settable(a)) return kAudioHardwareUnsupportedOperationError;
    if (a->mSelector == kAudioDevicePropertyNominalSampleRate) {
        if (size != sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
        return *(const Float64 *)in == RATE ? noErr : kAudioDeviceUnsupportedFormatError;
    }
    if (size != sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
    const AudioStreamBasicDescription *f = in;
    return f->mSampleRate == RATE && f->mFormatID == kAudioFormatLinearPCM && f->mChannelsPerFrame == 1 && f->mBitsPerChannel == 32
               ? noErr : kAudioDeviceUnsupportedFormatError;
}

#pragma mark - IO

static OSStatus StartIO(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 c) {
    (void)d; (void)c;
    if (!isDevice(o)) return kAudioHardwareBadObjectError;
    atomic_fetch_add(&gRunning[devIndex(o)], 1);
    return noErr;
}
static OSStatus StopIO(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 c) {
    (void)d; (void)c;
    if (!isDevice(o)) return kAudioHardwareBadObjectError;
    if (atomic_load(&gRunning[devIndex(o)])) atomic_fetch_sub(&gRunning[devIndex(o)], 1);
    return noErr;
}
static OSStatus GetZeroTimeStamp(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 c, Float64 *st, UInt64 *ht, UInt64 *seed) {
    (void)d; (void)c;
    if (!isDevice(o)) return kAudioHardwareBadObjectError;
    double k = floor((double)(mach_absolute_time() - gAnchor) / (gTicksPerFrame * PERIOD));
    *st = k * PERIOD;
    *ht = gAnchor + (UInt64)(k * PERIOD * gTicksPerFrame);
    *seed = 1;
    return noErr;
}
static OSStatus WillDo(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 c, UInt32 op, Boolean *will, Boolean *inPlace) {
    (void)d; (void)c;
    if (!isDevice(o)) return kAudioHardwareBadObjectError;
    if (will) *will = (o == kMic && op == kAudioServerPlugInIOOperationReadInput) ||
                      (o == kFeed && op == kAudioServerPlugInIOOperationWriteMix);
    if (inPlace) *inPlace = true;
    return noErr;
}
static OSStatus BeginEnd(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 c, UInt32 op, UInt32 n, const AudioServerPlugInIOCycleInfo *i) {
    (void)d; (void)c; (void)op; (void)n; (void)i;
    return isDevice(o) ? noErr : kAudioHardwareBadObjectError;
}
static OSStatus DoIO(AudioServerPlugInDriverRef d, AudioObjectID o, AudioObjectID stream, UInt32 c, UInt32 op, UInt32 n,
                     const AudioServerPlugInIOCycleInfo *info, void *main, void *secondary) {
    (void)d; (void)stream; (void)c; (void)secondary;
    float *b = main;
    if (!b) return noErr;
    if (o == kFeed && op == kAudioServerPlugInIOOperationWriteMix) {
        SInt64 t = (SInt64)info->mOutputTime.mSampleTime;
        SInt64 end = atomic_load_explicit(&gWriteEnd, memory_order_relaxed);
        // Just restarted, or cycles were missed: clear the gap, so old sound is not played again
        if (t > end) {
            SInt64 from = t - end > RING ? t - RING : end;
            for (SInt64 k = from; k < t; k++) gRing[k & (RING - 1)] = 0;
        }
        for (UInt32 i = 0; i < n; i++) gRing[(t + i) & (RING - 1)] = b[i];
        if (t + n > end) atomic_store_explicit(&gWriteEnd, t + n, memory_order_release);
    } else if (o == kMic && op == kAudioServerPlugInIOOperationReadInput) {
        SInt64 t = (SInt64)info->mInputTime.mSampleTime;
        SInt64 end = atomic_load_explicit(&gWriteEnd, memory_order_acquire);
        for (UInt32 i = 0; i < n; i++) {
            SInt64 k = t + i;
            b[i] = (k >= 0 && k < end && k >= end - RING / 2) ? gRing[k & (RING - 1)] : 0;
        }
    }
    return noErr;
}

static AudioServerPlugInDriverInterface gInterface = {
    NULL, QueryInterface, AddRef, Release, Initialize, CreateDevice, DestroyDevice, AddClient, RemoveClient,
    ConfigChange, ConfigChange, HasProperty, IsSettable, GetSize, GetData, SetData, StartIO, StopIO,
    GetZeroTimeStamp, WillDo, BeginEnd, DoIO, BeginEnd};

__attribute__((visibility("default"))) void *ScreonMicDriver_Create(CFAllocatorRef alloc, CFUUIDRef type) {
    (void)alloc;
    return CFEqual(type, kAudioServerPlugInTypeUUID) ? gDriver : NULL;
}
