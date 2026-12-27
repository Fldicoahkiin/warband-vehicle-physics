// loopback.exe <秒> <输出.wav>：录下默认播放设备的混音（WASAPI 回环），16 位单声道。
// 编译：cl /nologo /utf-8 /O2 loopback.c ole32.lib
#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <audioclient.h>
#include <mmdeviceapi.h>
#include <stdio.h>
#include <stdlib.h>

const CLSID CLSID_MMDeviceEnumerator = {0xBCDE0395, 0xE52F, 0x467C, {0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E}};
const IID IID_IMMDeviceEnumerator = {0xA95664D2, 0x9614, 0x4F35, {0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6}};
const IID IID_IAudioClient = {0x1CB9AD4C, 0xDBFA, 0x4C32, {0xB1, 0x78, 0xC2, 0xF5, 0x68, 0xA7, 0x03, 0xB2}};
const IID IID_IAudioCaptureClient = {0xC8ADBD64, 0xE71E, 0x48A0, {0xA4, 0xDE, 0x18, 0x5C, 0x39, 0x5C, 0xD3, 0x17}};

#define CHECK(call)                                       \
    do {                                                  \
        const HRESULT hr = (call);                        \
        if (FAILED(hr)) {                                 \
            printf("%s 0x%08lx\n", #call, (unsigned long)hr); \
            return 1;                                     \
        }                                                 \
    } while (0)

static int write_wav(const char* path, const short* samples, DWORD count, DWORD rate) {
    FILE* file = fopen(path, "wb");
    if (!file) return 1;
    const DWORD bytes = count * 2, riff = 36 + bytes, format_size = 16, byte_rate = rate * 2;
    const short pcm = 1, channels = 1, block = 2, bits = 16;
    fwrite("RIFF", 1, 4, file); fwrite(&riff, 4, 1, file); fwrite("WAVEfmt ", 1, 8, file); fwrite(&format_size, 4, 1, file);
    fwrite(&pcm, 2, 1, file); fwrite(&channels, 2, 1, file); fwrite(&rate, 4, 1, file); fwrite(&byte_rate, 4, 1, file);
    fwrite(&block, 2, 1, file); fwrite(&bits, 2, 1, file); fwrite("data", 1, 4, file); fwrite(&bytes, 4, 1, file);
    fwrite(samples, 2, count, file);
    return fclose(file);
}

int main(int argc, char** argv) {
    if (argc < 3) {
        printf("loopback.exe <seconds> <out.wav>\n");
        return 2;
    }
    const int seconds = atoi(argv[1]);
    IMMDeviceEnumerator* devices;
    IMMDevice* device;
    IAudioClient* client;
    IAudioCaptureClient* capture;
    WAVEFORMATEX* format;
    CHECK(CoInitializeEx(0, 0));
    CHECK(CoCreateInstance(&CLSID_MMDeviceEnumerator, 0, CLSCTX_ALL, &IID_IMMDeviceEnumerator, (void**)&devices));
    CHECK(IMMDeviceEnumerator_GetDefaultAudioEndpoint(devices, eRender, eConsole, &device));
    CHECK(IMMDevice_Activate(device, &IID_IAudioClient, CLSCTX_ALL, 0, (void**)&client));
    CHECK(IAudioClient_GetMixFormat(client, &format));
    CHECK(IAudioClient_Initialize(client, AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK, 10000000, 0, format, 0));
    CHECK(IAudioClient_GetService(client, &IID_IAudioCaptureClient, (void**)&capture));
    const DWORD rate = format->nSamplesPerSec, channels = format->nChannels;
    if (format->wBitsPerSample != 32) return 3;  // 共享模式的混音格式是 32 位浮点

    const size_t limit = (size_t)rate * seconds;
    short* samples = calloc(limit + rate, 2);
    if (!samples) return 1;
    size_t end = 0;
    LARGE_INTEGER frequency, start, now;
    QueryPerformanceFrequency(&frequency);
    CHECK(IAudioClient_Start(client));
    QueryPerformanceCounter(&start);
    for (;;) {
        QueryPerformanceCounter(&now);
        if ((double)(now.QuadPart - start.QuadPart) / frequency.QuadPart >= seconds) break;
        Sleep(5);
        UINT32 pending;
        while (SUCCEEDED(IAudioCaptureClient_GetNextPacketSize(capture, &pending)) && pending) {
            BYTE* data;
            DWORD flags;
            UINT32 frames;
            if (FAILED(IAudioCaptureClient_GetBuffer(capture, &data, &frames, &flags, 0, 0))) break;
            // 静音时没有数据包，按实际时间补齐，保证与画面等长
            QueryPerformanceCounter(&now);
            const size_t at = (size_t)((double)(now.QuadPart - start.QuadPart) / frequency.QuadPart * rate);
            if (end + frames < at && at - end - frames > rate / 20) end = at - frames;
            for (UINT32 i = 0; i < frames && end < limit; i++, end++) {
                float mix = 0;
                if (!(flags & AUDCLNT_BUFFERFLAGS_SILENT))
                    for (DWORD c = 0; c < channels; c++) mix += ((float*)data)[i * channels + c];
                mix = mix / channels * 32767;
                samples[end] = (short)(mix > 32767 ? 32767 : mix < -32768 ? -32768 : mix);
            }
            IAudioCaptureClient_ReleaseBuffer(capture, frames);
        }
    }
    return write_wav(argv[2], samples, (DWORD)limit, rate);
}
