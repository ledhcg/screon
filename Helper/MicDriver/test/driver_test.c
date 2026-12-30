// Plays the part of coreaudiod: loads the bundle, walks the properties, runs IO and compares every sample.
#include <CoreAudio/AudioServerPlugIn.h>
#include <assert.h>
#include <stdio.h>
#include <unistd.h>
#undef assert
#define assert(x) do { if (!(x)) { printf("FAILED line %d: %s\n", __LINE__, #x); return 1; } } while (0)

int main(int argc, char **argv) {
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)argv[1], strlen(argv[1]), true);
    CFPlugInRef p = CFPlugInCreate(NULL, url);
    assert(p);
    CFArrayRef f = CFPlugInFindFactoriesForPlugInTypeInPlugIn(kAudioServerPlugInTypeUUID, p);
    assert(f && CFArrayGetCount(f) == 1);
    IUnknownVTbl **unk = CFPlugInInstanceCreate(NULL, CFArrayGetValueAtIndex(f, 0), kAudioServerPlugInTypeUUID);
    assert(unk);
    AudioServerPlugInDriverRef d = NULL;
    assert((*unk)->QueryInterface(unk, CFUUIDGetUUIDBytes(kAudioServerPlugInDriverInterfaceUUID), (LPVOID *)&d) == S_OK && d);
    assert((*d)->Initialize(d, NULL) == noErr);

    AudioObjectPropertyAddress a = {kAudioPlugInPropertyDeviceList, kAudioObjectPropertyScopeGlobal, 0};
    AudioObjectID dev[4]; UInt32 sz;
    assert((*d)->GetPropertyData(d, 1, 0, &a, 0, NULL, sizeof dev, &sz, dev) == noErr && sz == 8);
    // The announced size matches the returned one, for every property and scope
    int props = 0;
    AudioObjectPropertyScope sc[] = {kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyScopeInput, kAudioObjectPropertyScopeOutput};
    UInt32 sel[] = {'bcls','clas','stdv','lnam','lmak','ownd','dev#','uidd','uid ','muid','tran','akin','clkd','livn','goin','dflt','sflt','ltnc','stm#','ctrl','saft','nsrt','nsr#','hidn','ring','sact','sdir','term','schn','sfmt','sfma','pft ','pfta'};
    for (AudioObjectID o = 1; o <= 5; o++) for (int s = 0; s < 3; s++) for (unsigned k = 0; k < sizeof sel / 4; k++) {
        AudioObjectPropertyAddress q = {sel[k], sc[s], 0};
        if (!(*d)->HasProperty(d, o, 0, &q)) continue;
        UInt32 n1 = 0, n2 = 0; _Alignas(16) char buf[256]; CFStringRef uid = CFSTR("com.ledinhcuong.screon.microphone.feed");
        assert((*d)->GetPropertyDataSize(d, o, 0, &q, sizeof uid, &uid, &n1) == noErr);
        assert((*d)->GetPropertyData(d, o, 0, &q, sizeof uid, &uid, sizeof buf, &n2, buf) == noErr);
        assert(n1 == n2);
        props++;
    }
    UInt32 hidden; a.mSelector = kAudioDevicePropertyIsHidden;
    (*d)->GetPropertyData(d, dev[0], 0, &a, 0, NULL, 4, &sz, &hidden); assert(!hidden);
    (*d)->GetPropertyData(d, dev[1], 0, &a, 0, NULL, 4, &sz, &hidden); assert(hidden);

    // Both devices share the time line, and the clock runs at 48 kHz
    Float64 s1, s2; UInt64 h1, h2, seed;
    usleep(400000);
    (*d)->GetZeroTimeStamp(d, dev[0], 0, &s1, &h1, &seed); (*d)->GetZeroTimeStamp(d, dev[1], 0, &s2, &h2, &seed);
    assert(s1 == s2 && h1 == h2 && s1 == 16384);

    // Write 128 at a time, read 512, exactly equal; what was never written is silence
    AudioServerPlugInIOCycleInfo i = {0}; float w[128], r[512];
    const SInt64 base = 100000;
    for (int t = 0; t < 200000; t += 128) {
        for (int k = 0; k < 128; k++) w[k] = (float)(t + k + 1);
        i.mOutputTime.mSampleTime = base + t;
        (*d)->DoIOOperation(d, dev[1], 5, 0, kAudioServerPlugInIOOperationWriteMix, 128, &i, w, NULL);
        if (t % 512 == 384) {
            i.mInputTime.mSampleTime = base + t - 384;
            (*d)->DoIOOperation(d, dev[0], 3, 0, kAudioServerPlugInIOOperationReadInput, 512, &i, r, NULL);
            for (int k = 0; k < 512; k++) assert(r[k] == (float)(t - 384 + k + 1));
        }
    }
    i.mInputTime.mSampleTime = base + 400000;
    (*d)->DoIOOperation(d, dev[0], 3, 0, kAudioServerPlugInIOOperationReadInput, 512, &i, r, NULL);
    for (int k = 0; k < 512; k++) assert(r[k] == 0);
    printf("driver OK: %d properties, every sample matches\n", props);
    return 0;
}
