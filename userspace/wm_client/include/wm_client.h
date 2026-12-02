#ifndef WM_CLIENT_H
#define WM_CLIENT_H

#include <stdint.h>

typedef struct {
    uint32_t pid;
    uint32_t width;
    uint32_t height;
} wm_create_window_t;

typedef struct {
    void* handle;
} wm_client_t;

void wm_send_create_window_message(wm_client_t client, wm_create_window_t msg);

#endif