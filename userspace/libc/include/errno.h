//
// Created by cade on 6/15/26.
//

#ifndef C_OS_ERRNO_H
#define C_OS_ERRNO_H

extern int errno;

#define ENOENT  2
#define ESRCH   3
#define EBADF   9
#define ENOMEM 12
#define EFAULT 14
#define EISDIR 21
#define EINVAL 22
#define EMFILE 24
#define ESPIPE 29
#define EPIPE 32
#define ENOSYS 38
#define ENOTSOCK 88
#define EADDRINUSE 98
#define EADDRNOTAVAIL 99
#define ENETDOWN 100
#define ENETUNREACH 101
#define ECONNABORTED 103
#define ECONNRESET 104
#define ENOTCONN 107
#define ECONNREFUSED 111

#endif //C_OS_ERRNO_H
