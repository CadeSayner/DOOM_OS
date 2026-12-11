//
// Created by cade on 6/17/26.
//

#ifndef C_OS_SYS_PROC_H
#define C_OS_SYS_PROC_H
#include "stdint.h"

uint32_t sys_get_proc_uptime();
int getpid(void);
void sleep(uint32_t ms);
int sys_sleep(uint32_t ms);
int execve(const char *path, char *const argv[], char *const envp[]);
int spawn(const char *path, char *const argv[], char *const envp[]);
int waitpid(uint32_t pid);

#endif //C_OS_SYS_PROC_H
