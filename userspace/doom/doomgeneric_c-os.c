//
// Created by cade on 6/17/26.
//
#include "doomgeneric.h"
#include "doomkeys.h"
#include "errno.h"
#include "input.h"
#include "stdio.h"
#include "string.h"
#include "sysproc.h"
#include "sysio.h"
#include "wm_client.h"

#define WM_CONNECT_MAX_RETRIES 5
#define WM_CONNECT_RETRY_DELAY_MS 1000

static wm_client_t wm_client;
static uint32_t *window_buffer = NULL;
static uint32_t window_id;
static int input_fd = -1;

static void input_error(const char *operation, int error)
{
    fprintf(stderr, "Doom input %s failed: %d\n", operation, error);
    exit(error != 0 ? error : 1);
}

void DG_Init()
{
    for (uint32_t attempt = 0; attempt < WM_CONNECT_MAX_RETRIES; attempt++)
    {
        wm_client = createClient("/dev/wm");
        if (wm_client.handle != NULL)
            break;
        if (attempt + 1 < WM_CONNECT_MAX_RETRIES)
            sleep(WM_CONNECT_RETRY_DELAY_MS);
    }
    if (wm_client.handle == NULL)
        input_error("window manager connection", 1);

    wm_create_window_t create = {
        .position = {
            .x = (1280 - DOOMGENERIC_RESX) / 2,
            .y = (720 - DOOMGENERIC_RESY) / 2 + 12,
        },
        .pid = (uint32_t)getpid(),
        .size = {
            .width = DOOMGENERIC_RESX,
            .height = DOOMGENERIC_RESY,
        },
    };
    if (sendCreateWindowMessage(wm_client, create) != 0)
        input_error("create window request", 1);

    wm_event_t event;
    do {
        if (nextClientEvent(wm_client, &event) != 0)
            input_error("wait for window", 1);
    } while (event.kind != WM_EVENT_WINDOW_CREATED);

    if (event.buffer_addr == 0 || event.buffer_len < (size_t)DOOMGENERIC_RESX * DOOMGENERIC_RESY)
        input_error("window buffer", 1);
    window_buffer = (uint32_t *)event.buffer_addr;
    window_id = event.window_id;

    input_fd = open("/dev/input", O_RDONLY | O_NONBLOCK);
    if (input_fd < 0)
        input_error("open", errno);
}

void DG_DrawFrame()
{
    const size_t pixel_count = (size_t)DOOMGENERIC_RESX * DOOMGENERIC_RESY;
    memcpy(window_buffer, DG_ScreenBuffer, pixel_count * sizeof(uint32_t));

    wm_damage_t damage = {
        .window_id = window_id,
        .point = { .x = 0, .y = 0 },
        .size = { .width = DOOMGENERIC_RESX, .height = DOOMGENERIC_RESY },
    };
    if (sendDamageMessage(wm_client, damage) != 0)
        input_error("damage request", 1);
}

void DG_SleepMs(uint32_t ms)
{
    sleep(ms);
}

uint32_t DG_GetTicksMs()
{
    return sys_get_proc_uptime();
}

int DG_GetKey(int* pressed, unsigned char* key)
{
    key_event_t event;

    for (;;)
    {
        ssize_t bytes_read = read(input_fd, &event, sizeof(event));
        if (bytes_read == 0)
            return 0;
        if (bytes_read < 0)
            input_error("read", errno);
        if (bytes_read != sizeof(event))
            input_error("short read", 0);

        unsigned char doom_key = 0;
        if (event.extended)
        {
            switch (event.scan_code)
            {
                case 0x48: doom_key = KEY_UPARROW; break;
                case 0x50: doom_key = KEY_DOWNARROW; break;
                case 0x4b: doom_key = KEY_LEFTARROW; break;
                case 0x4d: doom_key = KEY_RIGHTARROW; break;
                case 0x1c: doom_key = KEY_ENTER; break;
            }
        }
        else
        {
            switch (event.scan_code)
            {
                case 0x2a: case 0x36: doom_key = KEY_RSHIFT; break;
                case 0x0e: doom_key = KEY_BACKSPACE; break;
                case 0x1c: doom_key = KEY_ENTER; break;
                default:
                    if (event.scan_code >= 0x3b && event.scan_code <= 0x44)
                        doom_key = 0x80 + event.scan_code;
                    else if (event.scan_code == 0x57 || event.scan_code == 0x58)
                        doom_key = 0x80 + event.scan_code;
                    else
                        doom_key = event.ascii;
                    break;
            }
        }

        switch (doom_key)
        {
            case 'u': case 'e': case ' ': doom_key = KEY_USE; break;
            case 'w': doom_key = KEY_UPARROW; break;
            case 's': doom_key = KEY_DOWNARROW; break;
            case 'a': doom_key = KEY_LEFTARROW; break;
            case 'd': doom_key = KEY_RIGHTARROW; break;
            case 'f': case 'j': doom_key = KEY_FIRE; break;
        }

        if (doom_key != 0)
        {
            *pressed = event.pressed != 0;
            *key = doom_key;
            return 1;
        }
    }
}

void DG_SetWindowTitle(const char *title)
{
    // Bare-metal operating systems don't have desktop window borders.
    // Leave this completely blank.
}


// 64-bit integer division tracking hook injected by GCC for 32-bit architectures
long long __divdi3(long long num, long long den) {
    long long quot = 0, qbit = 1;
    int sign = 1;
    if (num < 0) { sign = -sign; num = -num; }
    if (den < 0) { sign = -sign; den = -den; }
    if (den == 0) return 0; // Avoid division by zero crash
    while (den < num && !(den & (1ULL << 63))) { den <<= 1; qbit <<= 1; }
    while (qbit) {
        if (num >= den) { num -= den; quot |= qbit; }
        den >>= 1; qbit >>= 1;
    }
    return sign < 0 ? -quot : quot;
}

int main(int argc, char **argv)
{
    int launched_from_shell = 0;
    for (int i = 1; i < argc; i++)
    {
        if (strcmp(argv[i], "--from-shell") == 0)
        {
            launched_from_shell = 1;
            for (int j = i; j < argc - 1; j++)
                argv[j] = argv[j + 1];
            argc--;
            argv[argc] = NULL;
            i--;
        }
    }

    if (close(STD_IN_FILE_NO) < 0)
        input_error("close stdin", errno);
    if (!launched_from_shell && close(STD_OUT_FILE_NO) < 0)
        input_error("close stdout", errno);

    doomgeneric_Create(argc, argv);

    while (1)
    {
        doomgeneric_Tick();
    }

    return 0;
}