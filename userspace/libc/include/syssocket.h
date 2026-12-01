#ifndef DOOM_OS_SYS_SOCKET_H
#define DOOM_OS_SYS_SOCKET_H

#include "stddef.h"

int socket(void);
int bind(int fd, const void *address, size_t length);
int listen(int fd);
int accept(int fd);
int connect(int fd, const void *address, size_t length);

#endif
