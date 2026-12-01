//
// Created by cade on 6/16/26.
//

#ifndef C_OS_SYS_MEM_H
#define C_OS_SYS_MEM_H
#include "stddef.h"
#include "stdint.h"

void *map_linear_framebuffer();
struct framebuffer_info {
    uint32_t width, height, pitch_bytes;
    uint8_t bits_per_pixel, framebuffer_type;
    uint8_t red_position, red_mask_size;
    uint8_t green_position, green_mask_size;
    uint8_t blue_position, blue_mask_size;
};
int get_framebuffer_info(struct framebuffer_info *info);
void *map_buffer(void *buffer, size_t length, uint32_t target_pid);
int brk(void *addr);

#endif //C_OS_SYS_MEM_H
