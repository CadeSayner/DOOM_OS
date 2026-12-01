//
// Created by cade on 6/16/26.
//

#ifndef C_OS_SYS_MEM_H
#define C_OS_SYS_MEM_H
#include "stddef.h"
#include "stdint.h"

void *map_linear_framebuffer();
void *map_buffer(void *buffer, size_t length, uint32_t target_pid);
int brk(void *addr);

#endif //C_OS_SYS_MEM_H
