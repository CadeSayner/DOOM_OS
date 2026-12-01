#include "errno.h"
#include "input.h"
#include "poll.h"
#include "stdio.h"
#include "syscalls.h"
#include "sysio.h"
#include "sysproc.h"
#include "syssocket.h"

static const char name[] = "poll-test";
static unsigned char data[4096];

static int fail(const char *what)
{
    printf("poll-test FAIL %s errno=%d\n", what, errno);
    return 1;
}

static int immediate_tests(void)
{
    struct pollfd fds[3] = {
        { -1, POLLIN, 123 }, { 123, 0, 123 }, { 1, POLLOUT, 123 }
    };
    int file;
    unsigned char byte;
    uint32_t start;

    if (poll(fds, 3, 0) != 2 || fds[0].revents != 0 ||
        fds[1].revents != POLLNVAL || fds[2].revents != POLLOUT)
        return fail("invalid and stdout");
    if (syscall(SYS_POLL, 1, 1, 0) != -EFAULT) return fail("bad array");
    if (poll(fds, 33, 0) != -1 || errno != EINVAL) return fail("count limit");
    start = sys_get_proc_uptime();
    if (poll(0, 0, 25) != 0 || sys_get_proc_uptime() - start < 25)
        return fail("empty timeout");

    file = open("poll-data", O_RDONLY);
    if (file < 0) return fail("open file");
    fds[0].fd = file;
    fds[0].events = POLLIN | POLLOUT;
    if (poll(fds, 1, 0) != 1 || fds[0].revents != (POLLIN | POLLOUT))
        return fail("file ready");
    if (read(file, &byte, 1) != 1 || read(file, &byte, 1) != 0)
        return fail("file EOF");
    if (poll(fds, 1, 0) != 1 || !(fds[0].revents & POLLIN))
        return fail("file EOF ready");
    if (close(file) != 0) return fail("file close");
    file = socket();
    if (file < 0) return fail("unconnected socket");
    fds[0] = (struct pollfd){ file, 0, 0 };
    if (poll(fds, 1, 0) != 1 || fds[0].revents != POLLERR)
        return fail("unconnected socket error");
    if (close(file) != 0) return fail("unconnected close");
    return 0;
}

static int server(int listener)
{
    struct pollfd fds[3];
    int conn, keyboard;
    unsigned char byte;
    key_event_t key;

    if (execve("poll-test.elf", 0, 0) < 0) return fail("spawn");
    fds[0] = (struct pollfd){ listener, POLLIN, 0 };
    if (poll(fds, 1, 3000) != 1 || !(fds[0].revents & POLLIN))
        return fail("listener wake");
    conn = accept(listener);
    if (conn < 0) return fail("accept");
    fds[0] = (struct pollfd){ listener, POLLIN, 0 };
    fds[1] = (struct pollfd){ conn, POLLIN, 0 };
    fds[2] = (struct pollfd){ conn, POLLIN, 0 };
    if (poll(fds, 3, 3000) != 2 || fds[0].revents != 0 ||
        fds[1].revents != POLLIN || fds[2].revents != POLLIN)
        return fail("multiple read wake");
    if (read_full(conn, &byte, 1) != 1 || byte != 'a') return fail("read byte");
    if (poll(fds, 3, 25) != 0 || fds[1].revents != 0 || fds[2].revents != 0)
        return fail("socket timeout");
    byte = 'f';
    if (write(conn, &byte, 1) != 1 || sys_sleep(80) < 0) return fail("full setup");
    if (read_full(conn, &byte, 1) != 1) return fail("free space");
    if (read_full(conn, data, sizeof(data)) != sizeof(data)) return fail("drain");
    byte = 'r';
    if (write(conn, &byte, 1) != 1) return fail("reply");
    fds[0] = (struct pollfd){ conn, 0, 0 };
    if (poll(fds, 1, 3000) != 1 || !(fds[0].revents & POLLHUP))
        return fail("hangup wake");
    fds[0].events = POLLIN;
    if (poll(fds, 1, 0) != 1 || (fds[0].revents & (POLLIN | POLLHUP)) != (POLLIN | POLLHUP) ||
        read(conn, &byte, 1) != 1 || byte != 'z') return fail("hangup buffered data");
    if (read(conn, &byte, 1) != 0) return fail("hangup EOF");
    if (close(conn) != 0 || close(listener) != 0) return fail("socket close");

    keyboard = open("/dev/input", O_RDONLY);
    if (keyboard < 0) return fail("keyboard open");
    if (read(keyboard, &key, 1) != -1 || errno != EFAULT) return fail("keyboard short read");
    fds[0] = (struct pollfd){ keyboard, POLLIN, 0 };
    printf("poll-test SEND KEY\n");
    if (poll(fds, 1, 5000) != 1 || !(fds[0].revents & POLLIN))
        return fail("keyboard wake");
    if (read(keyboard, &key, sizeof(key)) != sizeof(key) || key.ascii != 'a' || !key.pressed)
        return fail("keyboard read");
    if (close(keyboard) != 0) return fail("keyboard close");
    printf("poll-test server PASS\n");
    return 0;
}

static int client(void)
{
    struct pollfd fd;
    unsigned char byte;
    int conn;

    if (sys_sleep(30) < 0) return fail("client delay");
    conn = socket();
    if (conn < 0 || connect(conn, name, sizeof(name) - 1) < 0) return fail("connect");
    if (sys_sleep(30) < 0) return fail("data delay");
    byte = 'a';
    if (write(conn, &byte, 1) != 1) return fail("send byte");
    fd = (struct pollfd){ conn, POLLIN, 0 };
    if (poll(&fd, 1, 3000) != 1 || !(fd.revents & POLLIN) ||
        read_full(conn, &byte, 1) != 1 || byte != 'f') return fail("full ready");
    if (write(conn, data, sizeof(data)) != sizeof(data)) return fail("fill");
    fd.events = POLLOUT;
    if (poll(&fd, 1, 0) != 0) return fail("full not writable");
    if (poll(&fd, 1, 3000) != 1 || !(fd.revents & POLLOUT)) return fail("write wake");
    byte = 'x';
    if (write(conn, &byte, 1) != 1) return fail("write after wake");
    fd.events = POLLIN;
    if (poll(&fd, 1, 3000) != 1 || !(fd.revents & POLLIN) ||
        read_full(conn, &byte, 1) != 1 || byte != 'r') return fail("reply");
    byte = 'z';
    if (write(conn, &byte, 1) != 1) return fail("send before close");
    if (close(conn) != 0) return fail("client close");
    printf("poll-test client PASS\n");
    return 0;
}

int main(void)
{
    int listener;
    if (immediate_tests() != 0) return 1;
    listener = socket();
    if (listener < 0 || listen(listener) < 0) return fail("listener");
    if (bind(listener, name, sizeof(name) - 1) == 0) return server(listener);
    if (errno != EADDRINUSE || close(listener) != 0) return fail("client role");
    return client();
}
