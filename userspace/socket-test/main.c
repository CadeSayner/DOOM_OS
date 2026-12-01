#include "errno.h"
#include "stdio.h"
#include "syscalls.h"
#include "sysio.h"
#include "syssocket.h"

static unsigned char data[8192];
static const char name[] = "socket-test";
static const char pending_name[] = "socket-pending";

static int fail(const char *step)
{
    printf("socket-test FAIL: %s errno=%d\n", step, errno);
    return 1;
}

static int send_all(int fd, const unsigned char *buf, size_t count)
{
    size_t sent = 0;
    while (sent < count) {
        ssize_t n = write(fd, buf + sent, count - sent);
        if (n <= 0) return -1;
        sent += (size_t)n;
    }
    return 0;
}

static int server(int listener)
{
    int conn, pending, other, fds[30], i;
    unsigned char ready;
    unsigned char reply[] = "hello";

    conn = accept(listener);
    if (conn < 0) return fail("accept");
    pending = socket();
    if (pending < 0 || listen(pending) < 0 ||
        bind(pending, pending_name, sizeof(pending_name) - 1) < 0)
        return fail("pending listener");
    ready = 'R';
    if (send_all(conn, &ready, 1) != 0 || read_full(conn, &ready, 1) != 1 || ready != 'P')
        return fail("pending handshake");
    if (close(pending) != 0) return fail("pending listener close");

    pending = socket();
    if (pending < 0 || listen(pending) < 0 ||
        bind(pending, pending_name, sizeof(pending_name) - 1) < 0)
        return fail("second pending listener");
    for (i = 0; i < 27; ++i) {
        fds[i] = socket();
        if (fds[i] < 0) return fail("fill accept descriptors");
    }
    ready = 'F';
    if (send_all(conn, &ready, 1) != 0 || read_full(conn, &ready, 1) != 1 || ready != 'Q')
        return fail("full accept handshake");
    if (accept(pending) != -1 || errno != EMFILE) return fail("full accept");
    for (i = 0; i < 27; ++i)
        if (close(fds[i]) != 0) return fail("close accept descriptors");
    if (close(pending) != 0) return fail("second pending close");

    pending = socket();
    if (pending < 0 || listen(pending) < 0 ||
        bind(pending, pending_name, sizeof(pending_name) - 1) < 0)
        return fail("blocked writer listener");
    ready = 'W';
    if (send_all(conn, &ready, 1) != 0 || read_full(conn, &ready, 1) != 1 || ready != 'T')
        return fail("blocked writer handshake");
    other = accept(pending);
    if (other < 0 || read_full(other, &ready, 1) != 1) return fail("blocked writer read");
    if (close(other) != 0 || close(pending) != 0) return fail("blocked writer close");

    if (read_full(conn, data, sizeof(data)) != sizeof(data)) return fail("server read");
    for (i = 0; i < (int)sizeof(data); ++i)
        if (data[i] != (unsigned char)i) return fail("server data");
    if (send_all(conn, reply, sizeof(reply) - 1) != 0) return fail("server write");
    if (close(conn) != 0 || close(listener) != 0) return fail("server close");

    other = socket();
    if (other < 0 || listen(other) < 0 || bind(other, name, sizeof(name) - 1) < 0)
        return fail("rebind after close");
    if (close(other) != 0) return fail("rebound close");

    for (i = 0; i < 30; ++i) {
        fds[i] = socket();
        if (fds[i] < 0) return fail("fill descriptors");
    }
    if (socket() != -1 || errno != EMFILE) return fail("descriptor limit");
    for (i = 0; i < 30; ++i)
        if (close(fds[i]) != 0) return fail("close unconnected");

    printf("socket-test server PASS\n");
    return 0;
}

static int client(void)
{
    int fd, pending, i;
    ssize_t written;
    unsigned char reply[8];

    fd = socket();
    if (fd < 0 || connect(fd, name, sizeof(name) - 1) < 0) return fail("connect");
    if (read_full(fd, reply, 1) != 1 || reply[0] != 'R') return fail("pending ready");
    pending = socket();
    if (pending < 0 || connect(pending, pending_name, sizeof(pending_name) - 1) < 0)
        return fail("pending connect");
    reply[0] = 'P';
    if (send_all(fd, reply, 1) != 0) return fail("pending handshake");
    if (read(pending, reply, 1) != 0) return fail("pending EOF");
    if (write(pending, reply, 1) != -1 || errno != EPIPE) return fail("pending broken pipe");
    if (close(pending) != 0) return fail("pending close");

    if (read_full(fd, reply, 1) != 1 || reply[0] != 'F') return fail("full accept ready");
    pending = socket();
    if (pending < 0 || connect(pending, pending_name, sizeof(pending_name) - 1) < 0)
        return fail("full accept connect");
    reply[0] = 'Q';
    if (send_all(fd, reply, 1) != 0) return fail("full accept handshake");
    if (read(pending, reply, 1) != 0) return fail("full accept EOF");
    if (write(pending, reply, 1) != -1 || errno != EPIPE) return fail("full accept broken pipe");
    if (close(pending) != 0) return fail("full accept close");

    if (read_full(fd, reply, 1) != 1 || reply[0] != 'W') return fail("blocked writer ready");
    pending = socket();
    if (pending < 0 || connect(pending, pending_name, sizeof(pending_name) - 1) < 0)
        return fail("blocked writer connect");
    reply[0] = 'T';
    if (send_all(fd, reply, 1) != 0) return fail("blocked writer handshake");
    written = write(pending, data, sizeof(data));
    if (written <= 0 || written >= (ssize_t)sizeof(data)) return fail("blocked writer partial");
    if (write(pending, data, 1) != -1 || errno != EPIPE) return fail("blocked writer EPIPE");
    if (close(pending) != 0) return fail("blocked writer client close");
    for (i = 0; i < (int)sizeof(data); ++i) data[i] = (unsigned char)i;
    if (send_all(fd, data, sizeof(data)) != 0) return fail("client write");
    if (read_full(fd, reply, sizeof(reply)) != 5) return fail("client EOF");
    if (reply[0] != 'h' || reply[1] != 'e' || reply[2] != 'l' ||
        reply[3] != 'l' || reply[4] != 'o') return fail("client data");
    if (write(fd, reply, 1) != -1 || errno != EPIPE) return fail("broken pipe");
    if (close(fd) != 0) return fail("client close");
    printf("socket-test client PASS\n");
    return 0;
}

int main(void)
{
    char mutable_name[] = "socket-test";
    int listener;
    if (syscall(SYS_WRITE, 1, 1, 1) != -EFAULT) return fail("stdout bad address");
    if (accept(123) != -1 || errno != EBADF) return fail("bad socket descriptor");
    listener = socket();
    if (listener < 0 || listen(listener) < 0) return fail("listener");
    if (bind(listener, mutable_name, sizeof(mutable_name) - 1) == 0) {
        mutable_name[0] = 'X';
        return server(listener);
    }
    if (errno != EADDRINUSE) return fail("duplicate address");
    if (close(listener) != 0) return fail("duplicate close");
    return client();
}
