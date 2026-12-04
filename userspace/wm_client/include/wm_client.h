#ifndef WM_CLIENT_H
#define WM_CLIENT_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    int32_t x;
    int32_t y;
} wm_point_t;

typedef struct {
    uint32_t width;
    uint32_t height;
} wm_size_t;

typedef struct {
    wm_point_t position;
    uint32_t pid;
    wm_size_t size;
} wm_create_window_t;

typedef struct {
    uint32_t window_id;
    wm_point_t point;
    wm_size_t size;
} wm_damage_t;

typedef struct {
    void* handle;
} wm_client_t;

typedef struct {
    uint16_t kind;
    uintptr_t buffer_addr;
    size_t buffer_len;
    uint32_t window_id;
} wm_event_t;

enum {
    WM_EVENT_RESIZE = 0,
    WM_EVENT_WINDOW_CREATED = 1,
};

wm_client_t createClient(const char* wm_addr);
void destroyClient(wm_client_t client);
int sendCreateWindowMessage(wm_client_t client, wm_create_window_t msg);
int sendDamageMessage(wm_client_t client, wm_damage_t msg);
int nextClientEvent(wm_client_t client, wm_event_t* event);

#endif